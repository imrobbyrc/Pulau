import Foundation
import Network
import XCTest
@testable import Pulau

@MainActor
final class PiBridgeTests: XCTestCase {
    func testJSONLineDecoderHandlesFragmentedAndAdjacentFrames() throws {
        var decoder = PiJSONLineDecoder()
        XCTAssertTrue(try decoder.append(Data("{\"one\":".utf8)).isEmpty)
        let frames = try decoder.append(Data("1}\n{\"two\":2}\n".utf8))
        XCTAssertEqual(frames.map { String(decoding: $0, as: UTF8.self) }, ["{\"one\":1}", "{\"two\":2}"])
        XCTAssertTrue(decoder.buffer.isEmpty)
    }

    func testJSONLineDecoderRejectsOversizedFrame() {
        var decoder = PiJSONLineDecoder(maximumFrameSize: 4)
        XCTAssertThrowsError(try decoder.append(Data("12345".utf8))) { error in
            XCTAssertEqual(error as? PiBridgeFrameError, .tooLarge)
        }
    }

    func testJSONLineDecoderRejectsTooManyAdjacentFrames() {
        var decoder = PiJSONLineDecoder(maximumFramesPerAppend: 2)
        XCTAssertThrowsError(try decoder.append(Data("1\n2\n3\n".utf8))) { error in
            XCTAssertEqual(error as? PiBridgeFrameError, .tooManyFrames)
        }
    }

    func testLoopbackBridgeAuthenticatesPiSessionAndProtectsDescriptor() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let server = PiBridgeServer(endpointDirectory: directory)
        let connected = expectation(description: "authenticated session connected")
        let welcomed = expectation(description: "welcome message received")
        let rejected = expectation(description: "invalid snapshot rejected")
        let session = PiSessionSnapshot(
            id: "pi-test-session",
            name: "Test Pi",
            workingDirectory: nil,
            rexSessionId: nil,
            rexWindowId: nil,
            rexBlockId: nil
        )
        server.onSessionConnected = { received in
            XCTAssertEqual(received, session)
            connected.fulfill()
        }
        server.start()

        let descriptorURL = directory.appendingPathComponent("pi-bridge.json")
        var endpoint: PiBridgeEndpoint?
        for _ in 0..<100 {
            if let data = try? Data(contentsOf: descriptorURL) {
                endpoint = try? JSONDecoder().decode(PiBridgeEndpoint.self, from: data)
                if endpoint != nil { break }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let endpointValue = try XCTUnwrap(endpoint)
        let attributes = try FileManager.default.attributesOfItem(atPath: descriptorURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: endpointValue.port))
        let client = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: port),
            using: .tcp
        )
        client.stateUpdateHandler = { state in
            guard case .ready = state else { return }
            let hello = PiBridgeMessage(
                type: "hello",
                protocolVersion: 1,
                token: endpointValue.token,
                session: session
            )
            guard var data = try? JSONEncoder().encode(hello) else { return }
            data.append(0x0A)
            client.send(content: data, completion: .contentProcessed { error in
                guard error == nil else { return }
                client.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { data, _, _, _ in
                    guard let data,
                          let message = try? JSONDecoder().decode(PiBridgeMessage.self, from: Data(data.dropLast()))
                    else { return }
                    Task { @MainActor in
                        XCTAssertEqual(message.type, "welcome")
                        welcomed.fulfill()
                    }
                    let invalidSnapshot = PiBridgeMessage(type: "snapshot", session: session, status: "invalid")
                    guard var invalidData = try? JSONEncoder().encode(invalidSnapshot) else { return }
                    invalidData.append(0x0A)
                    client.send(content: invalidData, completion: .contentProcessed { error in
                        guard error == nil else { return }
                        client.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { _, _, isComplete, error in
                            guard isComplete || error != nil else { return }
                            Task { @MainActor in rejected.fulfill() }
                        }
                    })
                }
            })
        }
        client.start(queue: .main)

        await fulfillment(of: [connected, welcomed, rejected], timeout: 3)
        client.cancel()
        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: descriptorURL.path))
        try? FileManager.default.removeItem(at: directory)
    }
}
