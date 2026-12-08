import { Type } from "typebox";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { basename, join } from "node:path";
import { createConnection } from "node:net";

export default function pulauBridgeExtension(pi) {
const protocolVersion = 1;
const endpointPath = join(homedir(), "Library", "Application Support", "Pulau", "pi-bridge.json");
const maxFrameBytes = 64 * 1024;
const maxRequestBytes = 16 * 1024;
const maxFramesPerChunk = 64;
const maxPendingRequests = 3;
const maxRememberedIds = 8;
const pending = new Map();
const acknowledged = new Set();
const withdrawn = new Set();
const approvals = [];
const denied = new Set();
const consumedApprovals = new Set();
const invalidatedApprovals = new Set();
let socket;
let ready = false;
let receiveBuffer = Buffer.alloc(0);
let reconnectTimer;
let sessionSnapshot;
let currentContext;
let currentStatus = "idle";
let connectionWaiters = [];
let currentRun = 0;
let approvalRequestCount = 0;
let shuttingDown = false;

function jsonLine(value) {
  const data = Buffer.from(`${JSON.stringify(value)}\n`, "utf8");
  if (data.length > maxFrameBytes) throw new Error("Pulau bridge message exceeds limit");
  return data;
}

function write(value) {
  if (!ready || !socket || socket.destroyed) return false;
  try {
    socket.write(jsonLine(value));
    return true;
  } catch {
    return false;
  }
}

function remember(set, value) {
  set.delete(value);
  set.add(value);
  while (set.size > maxRememberedIds) set.delete(set.values().next().value);
}

function clearApprovalState() {
  approvals.length = 0;
  denied.clear();
  consumedApprovals.clear();
  invalidatedApprovals.clear();
  approvalRequestCount = 0;
}

function invalidateApprovalPermits() {
  for (const approval of approvals) remember(invalidatedApprovals, `${approval.toolName}\n${approval.toolInput}`);
  approvals.length = 0;
}

function stableJSON(value) {
  if (Array.isArray(value)) return `[${value.map(stableJSON).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${stableJSON(value[key])}`).join(",")}}`;
  }
  return JSON.stringify(value) ?? "null";
}

function rexIdentity() {
  try {
    const result = spawnSync("rex", ["whoami", "--json"], { encoding: "utf8", timeout: 1_000 });
    if (result.status !== 0 || !result.stdout) return {};
    const value = JSON.parse(result.stdout);
    const safeId = (id) => typeof id === "string" ? id.slice(0, 200) : undefined;
    return {
      rexSessionId: safeId(value.session_id),
      rexWindowId: safeId(value.window_id),
      rexBlockId: safeId(value.block_id),
    };
  } catch {
    return {};
  }
}

function sessionInfo(ctx) {
  const sessionId = ctx.sessionManager.getSessionId() || `pi-${process.pid}`;
  let sessionName;
  try { sessionName = ctx.sessionManager.getSessionName(); } catch {}
  return {
    id: String(sessionId),
    name: String(sessionName || basename(process.cwd()) || "Pi session").slice(0, 200),
    workingDirectory: process.cwd().slice(0, 1_024),
    ...rexIdentity(),
  };
}

function sendStatus(status) {
  currentStatus = status;
  if (sessionSnapshot) write({ type: "status", sessionId: sessionSnapshot.id, status });
}

function snapshot() {
  return {
    type: "snapshot",
    session: sessionSnapshot,
    status: currentStatus,
    requests: [...pending.values()].map((entry) => entry.payload),
    acknowledgedRequestIds: [...acknowledged],
    withdrawnRequestIds: [...withdrawn],
  };
}

function settleConnectionWaiters(error) {
  const waiters = connectionWaiters;
  connectionWaiters = [];
  for (const waiter of waiters) error ? waiter.reject(error) : waiter.resolve();
}

async function readEndpoint() {
  const data = await readFile(endpointPath, "utf8");
  const endpoint = JSON.parse(data);
  if (endpoint.host !== "127.0.0.1" || !Number.isInteger(endpoint.port) || endpoint.port < 1 || endpoint.port > 65535 || typeof endpoint.token !== "string" || endpoint.token.length < 32 || endpoint.token.length > 128) {
    throw new Error("Invalid Pulau bridge endpoint");
  }
  return endpoint;
}

function scheduleReconnect() {
  ready = false;
  if (shuttingDown) return;
  if (reconnectTimer) clearTimeout(reconnectTimer);
  reconnectTimer = setTimeout(connect, 1_000);
}

async function connect() {
  if (shuttingDown || !sessionSnapshot) return;
  if (socket && !socket.destroyed) return;
  let endpoint;
  try {
    endpoint = await readEndpoint();
  } catch {
    scheduleReconnect();
    return;
  }

  const connection = createConnection({ host: endpoint.host, port: endpoint.port });
  socket = connection;
  receiveBuffer = Buffer.alloc(0);
  let welcomed = false;

  connection.on("connect", () => {
    if (socket !== connection) {
      connection.destroy();
      return;
    }
    connection.write(jsonLine({
      type: "hello",
      protocolVersion,
      token: endpoint.token,
      session: sessionSnapshot,
    }));
  });

  connection.on("data", (chunk) => {
    if (socket !== connection) {
      connection.destroy();
      return;
    }
    receiveBuffer = Buffer.concat([receiveBuffer, chunk]);
    let processedFrames = 0;
    if (receiveBuffer.length > maxFrameBytes && !receiveBuffer.includes(0x0a)) {
      connection.destroy();
      return;
    }
    while (true) {
      const newline = receiveBuffer.indexOf(0x0a);
      if (newline < 0) break;
      if (newline > maxFrameBytes) {
        connection.destroy();
        return;
      }
      processedFrames += 1;
      if (processedFrames > maxFramesPerChunk) {
        connection.destroy();
        return;
      }
      const line = receiveBuffer.subarray(0, newline);
      receiveBuffer = receiveBuffer.subarray(newline + 1);
      try {
        const message = JSON.parse(line.toString("utf8"));
        if (message.type === "welcome" && message.protocolVersion === protocolVersion) {
          welcomed = true;
          ready = true;
          connection.write(jsonLine(snapshot()));
          settleConnectionWaiters();
        } else if (welcomed) {
          handleCommand(message);
        } else {
          connection.destroy();
          return;
        }
      } catch {
        connection.destroy();
        return;
      }
    }
    if (receiveBuffer.length > maxFrameBytes) connection.destroy();
  });

  connection.on("close", () => {
    if (socket !== connection) return;
    socket = undefined;
    ready = false;
    invalidateApprovalPermits();
    scheduleReconnect();
  });
  connection.on("error", () => connection.destroy());
}

function waitForBridge(signal) {
  if (!sessionSnapshot) return Promise.reject(new Error("Pi session information is unavailable."));
  if (signal?.aborted) return Promise.reject(new Error("Pi operation was cancelled."));
  if (ready) return Promise.resolve();
  connect();
  return new Promise((resolve, reject) => {
    let timer;
    let settled = false;
    const cleanup = () => {
      clearTimeout(timer);
      signal?.removeEventListener("abort", abort);
    };
    const finish = (error) => {
      if (settled) return;
      settled = true;
      cleanup();
      error ? reject(error) : resolve();
    };
    const onResolve = () => finish();
    const onReject = (error) => finish(error);
    const abort = () => {
      connectionWaiters = connectionWaiters.filter((waiter) => waiter.resolve !== onResolve);
      onReject(new Error("Pi operation was cancelled."));
    };
    timer = setTimeout(() => {
      connectionWaiters = connectionWaiters.filter((waiter) => waiter.resolve !== onResolve);
      onReject(new Error("Pulau is not connected. Keep Pulau open, then try again."));
    }, 10_000);
    connectionWaiters.push({ resolve: onResolve, reject: onReject });
    signal?.addEventListener("abort", abort, { once: true });
    if (signal?.aborted) abort();
  });
}

function sendRequest(payload, signal, ctx) {
  return new Promise((resolve, reject) => {
    if (pending.size >= maxPendingRequests) {
      reject(new Error("Pulau already has the maximum number of pending requests for this Pi session."));
      return;
    }
    if (jsonLine({ type: "request", request: payload }).length > maxRequestBytes) {
      reject(new Error("Request is too large for Pulau's bounded bridge."));
      return;
    }
    const entry = { payload, resolve, reject, signal, ctx };
    pending.set(payload.id, entry);
    sendStatus("blocked");
    if (!write({ type: "request", request: payload })) {
      pending.delete(payload.id);
      sendStatus(ctx.isIdle() ? "idle" : "working");
      reject(new Error("Pulau connection was lost before the request was delivered."));
      return;
    }

    const abort = () => {
      if (!pending.delete(payload.id)) return;
      remember(withdrawn, payload.id);
      write({ type: "withdraw", requestId: payload.id, reason: "Pi operation was cancelled" });
      sendStatus(ctx.isIdle() ? "idle" : "working");
      reject(new Error("Pi operation was cancelled."));
    };
    entry.abort = abort;
    if (signal.aborted) abort();
    else signal.addEventListener("abort", abort, { once: true });
  });
}

function handleCommand(message) {
  if (message.type === "requery" && message.sessionId === sessionSnapshot?.id) {
    write(snapshot());
    return;
  }

  if (message.type === "answer" || message.type === "approval") {
    const entry = pending.get(message.requestId);
    if (!entry) return;
    if (message.type === "answer" && entry.payload.kind === "question") {
      const answers = normalizeAnswers(entry.payload.questions, message.answers);
      if (!answers) return;
      pending.delete(message.requestId);
      entry.signal.removeEventListener("abort", entry.abort);
      remember(acknowledged, message.requestId);
      write({ type: "response_ack", requestId: message.requestId });
      sendStatus(entry.ctx.isIdle() ? "idle" : "working");
      entry.resolve({
        content: [{ type: "text", text: JSON.stringify({ answers }) }],
        details: { requestId: message.requestId },
      });
      return;
    }
    if (message.type === "approval" && entry.payload.kind === "approval" && typeof message.approved === "boolean") {
      pending.delete(message.requestId);
      entry.signal.removeEventListener("abort", entry.abort);
      const approvalKey = `${entry.payload.toolName}\n${entry.payload.toolInput}`;
      if (message.approved) {
        denied.delete(approvalKey);
        consumedApprovals.delete(approvalKey);
        invalidatedApprovals.delete(approvalKey);
        approvals.push({ toolName: entry.payload.toolName, toolInput: entry.payload.toolInput, run: currentRun, expiresAt: Date.now() + 5 * 60_000 });
      } else {
        remember(denied, approvalKey);
      }
      remember(acknowledged, message.requestId);
      write({ type: "response_ack", requestId: message.requestId });
      sendStatus(entry.ctx.isIdle() ? "idle" : "working");
      entry.resolve({
        content: [{ type: "text", text: JSON.stringify({ approved: message.approved }) }],
        details: { requestId: message.requestId },
      });
      return;
    }
  }

  if (message.type === "stop" && typeof message.commandId === "string" && typeof message.sessionId === "string") {
    const canStop = currentContext && !currentContext.isIdle() && sessionSnapshot?.id === message.sessionId;
    if (canStop) {
      try {
        currentContext.abort();
        sendStatus("working");
      } catch {}
    }
    write({
      type: "stop_ack",
      sessionId: message.sessionId,
      commandId: message.commandId,
      success: Boolean(canStop),
    });
  }
}

function normalizeAnswers(questions, answers) {
  if (!answers || typeof answers !== "object" || Array.isArray(answers)) return undefined;
  const questionIds = new Set(questions.map((question) => question.id));
  if (Object.keys(answers).some((id) => !questionIds.has(id))) return undefined;
  const normalized = Object.create(null);
  for (const question of questions) {
    const rawValues = answers[question.id];
    const values = rawValues === undefined && !question.required ? [] : rawValues;
    if (!Array.isArray(values) || values.some((value) => typeof value !== "string" || value.length > 2_000)) return undefined;
    if (new Set(values).size !== values.length) return undefined;
    if (question.required && values.length === 0) return undefined;
    if (question.kind === "choice" && (values.length > 1 || (values.length === 1 && !question.options.includes(values[0])))) return undefined;
    if (question.kind === "multiSelect" && values.some((value) => !question.options.includes(value))) return undefined;
    if (question.kind === "text" && (values.length > 1 || (question.required && !values[0]?.trim()))) return undefined;
    normalized[question.id] = question.kind === "multiSelect" ? values : (values[0] ?? "");
  }
  return normalized;
}

const questionSchema = Type.Object({
  id: Type.String({ minLength: 1, maxLength: 100 }),
  prompt: Type.String({ minLength: 1, maxLength: 1_000 }),
  kind: Type.Union([Type.Literal("choice"), Type.Literal("multiSelect"), Type.Literal("text")]),
  options: Type.Optional(Type.Array(Type.String({ maxLength: 200 }), { maxItems: 12 })),
  required: Type.Optional(Type.Boolean()),
});

pi.registerTool({
  name: "pulau_ask_user",
  label: "Ask user via Pulau",
  description: "Ask the user a structured question or form through Pulau's persistent Session Center. The agent pauses until the user responds.",
  parameters: Type.Object({
    title: Type.String({ minLength: 1, maxLength: 200 }),
    context: Type.Optional(Type.String({ maxLength: 2_000 })),
    questions: Type.Array(questionSchema, { minItems: 1, maxItems: 8 }),
  }),
  async execute(toolCallId, params, signal, onUpdate, ctx) {
    if (!sessionSnapshot) sessionSnapshot = sessionInfo(ctx);
    const requestSessionId = sessionSnapshot.id;
    await waitForBridge(signal);
    if (sessionSnapshot?.id !== requestSessionId) throw new Error("Pi session changed before Pulau connected.");
    if (!params.title.trim()) throw new Error("Question title cannot be empty.");
    const questions = params.questions.map((question) => ({
      id: question.id,
      prompt: question.prompt,
      kind: question.kind,
      options: question.options ?? [],
      required: question.required ?? true,
    }));
    if (new Set(questions.map((question) => question.id)).size !== questions.length) {
      throw new Error("Question IDs must be unique.");
    }
    for (const question of questions) {
      if (!question.prompt.trim()) throw new Error(`Question '${question.id}' cannot be empty.`);
      if ((question.kind === "choice" || question.kind === "multiSelect")
        && (question.options.length === 0 || question.options.some((option) => !option.trim())
          || new Set(question.options).size !== question.options.length)) {
        throw new Error(`Question '${question.id}' needs unique, non-empty options.`);
      }
      if (question.kind === "text" && question.options.length > 0) {
        throw new Error(`Text question '${question.id}' cannot have options.`);
      }
    }
    const payload = {
      id: randomUUID(),
      sessionId: requestSessionId,
      kind: "question",
      title: params.title,
      context: params.context,
      questions,
      toolName: undefined,
      toolInput: undefined,
      createdAt: Date.now(),
    };
    return sendRequest(payload, signal, ctx);
  },
});

pi.registerTool({
  name: "pulau_request_approval",
  label: "Request approval via Pulau",
  description: "Ask the user to approve one exact Pi tool call. Approval applies only once to the exact tool name and arguments shown.",
  parameters: Type.Object({
    title: Type.String({ minLength: 1, maxLength: 200 }),
    reason: Type.String({ minLength: 1, maxLength: 1_000 }),
    toolName: Type.String({ minLength: 1, maxLength: 100 }),
    toolArguments: Type.Record(Type.String(), Type.Unknown()),
  }),
  async execute(toolCallId, params, signal, onUpdate, ctx) {
    if (!sessionSnapshot) sessionSnapshot = sessionInfo(ctx);
    const requestSessionId = sessionSnapshot.id;
    await waitForBridge(signal);
    if (sessionSnapshot?.id !== requestSessionId) throw new Error("Pi session changed before Pulau connected.");
    if (!params.title.trim() || !params.reason.trim() || !params.toolName.trim()) {
      throw new Error("Approval title, reason, and tool name must not be empty.");
    }
    if (approvalRequestCount >= maxRememberedIds) {
      throw new Error("This Pi run reached Pulau's approval request limit.");
    }
    const toolInput = stableJSON(params.toolArguments);
    if (Buffer.byteLength(toolInput, "utf8") > 4_000) throw new Error("Approval details exceed Pulau's display limit.");
    approvalRequestCount += 1;
    const payload = {
      id: randomUUID(),
      sessionId: requestSessionId,
      kind: "approval",
      title: params.title,
      context: params.reason,
      questions: [],
      toolName: params.toolName,
      toolInput,
      createdAt: Date.now(),
    };
    return sendRequest(payload, signal, ctx);
  },
});

pi.on("session_start", (_event, ctx) => {
  const previous = sessionSnapshot;
  const next = sessionInfo(ctx);
  if (previous && previous.id !== next.id) {
    settleConnectionWaiters(new Error("Pi session changed."));
    for (const entry of [...pending.values()]) entry.abort?.();
    if (ready) write({ type: "session_end", sessionId: previous.id });
    const previousSocket = socket;
    socket = undefined;
    ready = false;
    previousSocket?.end();
  }
  clearApprovalState();
  sessionSnapshot = next;
  currentContext = undefined;
  currentStatus = "idle";
  shuttingDown = false;
  if (reconnectTimer) clearTimeout(reconnectTimer);
  if (ready) write(snapshot());
  else connect();
});

pi.on("agent_start", (_event, ctx) => {
  currentRun += 1;
  clearApprovalState();
  currentContext = ctx;
  sendStatus("working");
});

pi.on("agent_settled", () => {
  currentContext = undefined;
  clearApprovalState();
  sendStatus("idle");
});

pi.on("session_shutdown", () => {
  shuttingDown = true;
  settleConnectionWaiters(new Error("Pi session ended."));
  if (reconnectTimer) clearTimeout(reconnectTimer);
  for (const entry of [...pending.values()]) entry.abort?.();
  if (sessionSnapshot) write({ type: "session_end", sessionId: sessionSnapshot.id });
  clearApprovalState();
  ready = false;
  socket?.end();
});

pi.on("tool_call", (event) => {
  if (event.toolName === "pulau_ask_user" || event.toolName === "pulau_request_approval") return;
  const input = stableJSON(event.input);
  const key = `${event.toolName}\n${input}`;
  const now = Date.now();
  for (let index = approvals.length - 1; index >= 0; index -= 1) {
    const approval = approvals[index];
    if (approval.run !== currentRun || approval.expiresAt <= now) {
      if (approval.run === currentRun) remember(invalidatedApprovals, `${approval.toolName}\n${approval.toolInput}`);
      approvals.splice(index, 1);
    }
  }
  if (denied.has(key)) return { block: true, reason: "The user denied this exact tool call through Pulau." };
  if (consumedApprovals.has(key)) return { block: true, reason: "This exact Pulau approval was already used. Request approval again." };
  if (invalidatedApprovals.has(key)) return { block: true, reason: "This Pulau approval expired or disconnected. Request approval again." };

  const index = approvals.findIndex((approval) => approval.run === currentRun
    && approval.toolName === event.toolName && approval.toolInput === input);
  if (index >= 0) {
    approvals.splice(index, 1);
    remember(consumedApprovals, key);
    return;
  }
  if (approvals.some((approval) => approval.run === currentRun)) {
    return { block: true, reason: "A pending Pulau approval is valid only for the exact tool name and arguments shown. Request approval for this call." };
  }
});
}
