import WebKit
import XCTest

enum WebKitTimeout {
    // A cold WebContent process can take over 40 seconds to start on a CI simulator.
    static let launch: TimeInterval = 60
    static let navigation: TimeInterval = 25
}

@MainActor extension XCTestCase {
    func requireFulfillment(
        _ expectation: XCTestExpectation, timeout: TimeInterval,
        _ detail: @autoclosure () -> String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let result = await XCTWaiter.fulfillment(of: [expectation], timeout: timeout)
        // Record one failure at the caller and stop before using the missing state.
        _ = try XCTUnwrap(result == .completed ? expectation : nil,
            "Waiting for \(expectation.expectationDescription) failed after \(timeout)s. \(detail())",
            file: file, line: line)
    }

    func waitUntil(
        _ name: String = #function, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line,
        _ condition: @escaping () -> Bool
    ) async throws {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        ready.expectationDescription = name
        try await requireFulfillment(ready, timeout: timeout, file: file, line: line)
    }

    func waitForFrontend(
        _ web: WKWebView, at url: URL, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let firstLoad = web.url == nil || web.url?.absoluteString == "about:blank"
        try await waitForPageCondition(
            "!window.beforeReload && document.querySelector('#app')?.childElementCount > 0 && document.styleSheets.length > 0",
            in: web, at: url, named: "packaged frontend at \(url.path)",
            timeout: firstLoad ? WebKitTimeout.launch : WebKitTimeout.navigation, file: file, line: line)
    }

    func waitForPageCondition(
        _ expression: String, in web: WKWebView, at url: URL? = nil, named name: String? = nil,
        timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let ready = XCTestExpectation(description: name ?? expression)
        var lastError: String?
        let probe = Task {
            while !Task.isCancelled {
                if url == nil || (!web.isLoading && web.url == url) {
                    do {
                        let value = try await web.callAsyncJavaScript(
                            "return Boolean(\(expression))", arguments: [:], in: nil, contentWorld: .page)
                        if value as? Bool == true, !Task.isCancelled {
                            ready.fulfill()
                            return
                        }
                    } catch let error as NSError {
                        lastError = error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                    }
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { probe.cancel() }
        // A WebKit call can stop responding. Never issue another one to diagnose a timeout.
        try await requireFulfillment(ready, timeout: timeout,
            "Path: \(web.url?.path ?? "nil"), loading: \(web.isLoading), last JS error: \(lastError ?? "none")",
            file: file, line: line)
    }
}
