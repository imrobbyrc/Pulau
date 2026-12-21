import XCTest
@testable import Pulau

final class CodexUsageClientTests: XCTestCase {
    func testAccountHeaderUsesHyphenatedName() throws {
        let request = CodexUsageClient.urlRequest(accessToken: "token", accountID: "account-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"), "account-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
    }

    func testEmptyAccountIDIsOmitted() {
        let request = CodexUsageClient.urlRequest(accessToken: "token", accountID: "")
        XCTAssertNil(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"))
        XCTAssertNil(CodexUsageClient.urlRequest(accessToken: "token", accountID: nil).value(forHTTPHeaderField: "ChatGPT-Account-Id"))
    }
}
