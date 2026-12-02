import Foundation
import XCTest
@testable import Pulau

@MainActor
final class RexSessionOpenerTests: XCTestCase {
    func testCommandTimeoutTerminatesProcess() async {
        do {
            _ = try await RexSessionOpener.run(
                URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 0.1
            )
            XCTFail("Expected Rex command to time out")
        } catch is RexCommandTimeout {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
