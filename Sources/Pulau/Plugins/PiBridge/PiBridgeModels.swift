import Foundation

struct PiSessionSnapshot: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let workingDirectory: String?
    let rexSessionId: String?
    let rexWindowId: String?
    let rexBlockId: String?
}

struct PiQuestion: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case choice
        case multiSelect
        case text
    }

    let id: String
    let prompt: String
    let kind: Kind
    let options: [String]
    let required: Bool
}

struct PiRequestPayload: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case question
        case approval
        case credential
    }

    let id: String
    let sessionId: String
    let kind: Kind
    let title: String
    let context: String?
    let questions: [PiQuestion]
    let toolName: String?
    let toolInput: String?
    /// Credential requests only: what the agent is looking for and which
    /// field it wants. The user still picks the exact item and field.
    var credentialQuery: String? = nil
    var credentialField: String? = nil
    let createdAt: Date
}

struct PiBridgeMessage: Codable, Sendable {
    var type: String
    var protocolVersion: Int?
    var token: String?
    var session: PiSessionSnapshot?
    var requests: [PiRequestPayload]?
    var acknowledgedRequestIds: [String]?
    var withdrawnRequestIds: [String]?
    var request: PiRequestPayload?
    var requestId: String?
    var sessionId: String?
    var status: String?
    var answers: [String: [String]]?
    var approved: Bool?
    var commandId: String?
    var reason: String?
    var success: Bool?
    /// Credential answers only: the approved secret plus which item and field
    /// the user chose, so the agent knows exactly what it received.
    var value: String?
    var item: String?
    var itemID: String?
    var field: String?

    init(
        type: String,
        protocolVersion: Int? = nil,
        token: String? = nil,
        session: PiSessionSnapshot? = nil,
        requests: [PiRequestPayload]? = nil,
        acknowledgedRequestIds: [String]? = nil,
        withdrawnRequestIds: [String]? = nil,
        request: PiRequestPayload? = nil,
        requestId: String? = nil,
        sessionId: String? = nil,
        status: String? = nil,
        answers: [String: [String]]? = nil,
        approved: Bool? = nil,
        commandId: String? = nil,
        reason: String? = nil,
        success: Bool? = nil,
        value: String? = nil,
        item: String? = nil,
        itemID: String? = nil,
        field: String? = nil
    ) {
        self.type = type
        self.protocolVersion = protocolVersion
        self.token = token
        self.session = session
        self.requests = requests
        self.acknowledgedRequestIds = acknowledgedRequestIds
        self.withdrawnRequestIds = withdrawnRequestIds
        self.request = request
        self.requestId = requestId
        self.sessionId = sessionId
        self.status = status
        self.answers = answers
        self.approved = approved
        self.commandId = commandId
        self.reason = reason
        self.success = success
        self.value = value
        self.item = item
        self.itemID = itemID
        self.field = field
    }
}

struct PiSession: Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var workingDirectory: String?
    var rexSessionId: String?
    var rexWindowId: String?
    var rexBlockId: String?
    var status: String
    var connected: Bool
    var stopPending = false
    var stopError: String?
    var disconnectedAt: Date? = nil
}

struct PiAgentRequest: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case pending
        case sending
        case deliveryUnknown
        case answered
        case withdrawn(String?)
    }

    let id: String
    let sessionId: String
    let kind: PiRequestPayload.Kind
    let title: String
    let context: String?
    let questions: [PiQuestion]
    let toolName: String?
    let toolInput: String?
    let credentialQuery: String?
    let credentialField: String?
    let createdAt: Date
    var state: State = .pending
    var isDeferred = false
    var answers: [String: [String]] = [:]
    var approval: Bool?

    init(payload: PiRequestPayload) {
        id = payload.id
        sessionId = payload.sessionId
        kind = payload.kind
        title = payload.title
        context = payload.context
        questions = payload.questions
        toolName = payload.toolName
        toolInput = payload.toolInput
        credentialQuery = payload.credentialQuery
        credentialField = payload.credentialField
        createdAt = payload.createdAt
    }
}

struct PiBridgeEndpoint: Codable, Equatable, Sendable {
    let host: String
    let port: UInt16
    let token: String
}

struct PiJSONLineDecoder {
    private(set) var buffer = Data()
    let maximumFrameSize: Int
    let maximumFramesPerAppend: Int

    init(maximumFrameSize: Int = 64 * 1024, maximumFramesPerAppend: Int = 64) {
        self.maximumFrameSize = maximumFrameSize
        self.maximumFramesPerAppend = maximumFramesPerAppend
    }

    mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        var processedFrames = 0

        while let newline = buffer.firstIndex(of: 0x0A) {
            processedFrames += 1
            guard processedFrames <= maximumFramesPerAppend else { throw PiBridgeFrameError.tooManyFrames }
            let line = Data(buffer[..<newline])
            guard line.count <= maximumFrameSize else { throw PiBridgeFrameError.tooLarge }
            buffer.removeSubrange(...newline)
            if !line.isEmpty { lines.append(line) }
        }

        guard buffer.count <= maximumFrameSize else { throw PiBridgeFrameError.tooLarge }
        return lines
    }
}

enum PiBridgeFrameError: Error, Equatable {
    case tooLarge
    case tooManyFrames
}

enum PiBridgeState: Equatable {
    case starting
    case listening
    case connected
    case failed(String)
    case stopped
}
