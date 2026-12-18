import XCTest
@testable import MoonBit365

final class AccountFlowTests: XCTestCase {
    func testEmailAndGitHubReturnToTheSamePKCEAccountStart() throws {
        let flow = AccountFlow(scheme: "com.example.seekmoon.test")
        let start = flow.startURL(port: 49152)
        for (method, path) in [(SignInMethod.email, "/v2/auth/login"), (.github, "/v2/auth/github")] {
            let url = flow.startURL(port: 49152, method: method)
            XCTAssertTrue(Console.owns(url))
            XCTAssertEqual(url.path, path)
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(query.first { $0.name == "prompt" }?.value, "select_account")
            let target = try XCTUnwrap(query.first { $0.name == "return_to" }?.value)
            XCTAssertEqual(URL(string: target, relativeTo: Console.origin)?.absoluteURL, start)
            XCTAssertFalse(url.absoluteString.contains(flow.verifier))
        }
    }

    func testDeclineAndUnrelatedCallbackNeverProduceAnAuthorizationCode() throws {
        let flow = AccountFlow(scheme: "com.example.seekmoon.test")
        let denied = try XCTUnwrap(flow.browserReturn(target: "/cb?state=\(flow.state)&error=access_denied"))
        XCTAssertThrowsError(try flow.code(from: denied)) { XCTAssertEqual($0 as? SignInError, .denied) }
        XCTAssertNil(flow.browserReturn(target: "/cb?state=\(flow.state)&code=a&code=b"))
        let wrongHost = try XCTUnwrap(URL(string: "\(flow.scheme)://other/complete?state=\(flow.state)&code=test"))
        XCTAssertThrowsError(try flow.code(from: wrongHost))
    }
}
