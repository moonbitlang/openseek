import Foundation
import WebKit
import XCTest
@testable import MoonBit365

@MainActor private final class MockLocationProvider: ConsoleLocationProviding {
    var requestedAccuracies: [ConsoleLocationAccuracy] = []
    var nextReply: ConsoleLocationReply = .ok(
        latitude: 31.230416,
        longitude: 121.473701,
        accuracyMeters: 24.0,
        capturedAt: Date(timeIntervalSince1970: 1_765_000_000),
        place: ConsoleLocationPlace.from(
            country: "中国",
            province: "上海市",
            city: "上海市",
            district: "黄浦区",
            street: "南京东路",
            neighborhood: "人民广场"
        )
    )

    func currentLocation(accuracy: ConsoleLocationAccuracy) async -> ConsoleLocationReply {
        requestedAccuracies.append(accuracy)
        return nextReply
    }
}

@MainActor final class ConsoleLocationTests: XCTestCase {
    private lazy var pageDefaults: UserDefaults = {
        let name = "ConsoleLocationTests." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }()

    func testPlaceFormattingDeduplicatesMunicipalityAndCombinesChineseAddress() {
        let place = ConsoleLocationPlace.from(
            country: "中国",
            province: "上海市",
            city: "上海市",
            district: "黄浦区",
            street: "西藏中路",
            neighborhood: "来福士广场"
        )
        XCTAssertEqual(place?.formattedAddress, "上海市黄浦区西藏中路来福士广场")

        let englishPlace = ConsoleLocationPlace.from(
            country: "China",
            province: "Shanghai",
            city: "Shanghai",
            district: "Huangpu",
            street: "East Nanjing Rd",
            neighborhood: nil
        )
        XCTAssertEqual(englishPlace?.formattedAddress, "Shanghai, Huangpu, East Nanjing Rd")
    }

    func testAccuracyParsingDefaultsToPreciseAndAcceptsApproximate() {
        XCTAssertEqual(ConsoleLocation.parseAccuracy(from: "{}"), .precise)
        XCTAssertEqual(ConsoleLocation.parseAccuracy(from: "{\"desired_accuracy\":\"approximate\"}"), .approximate)
        XCTAssertEqual(ConsoleLocation.parseAccuracy(from: "{\"desired_accuracy\":\"precise\"}"), .precise)
        XCTAssertEqual(ConsoleLocation.parseAccuracy(from: "{\"desired_accuracy\":\"invalid\"}"), .precise)
    }

    func testPageContentWorldBridgeDeliversCoordinatesAndPermissionDenialsOnTrustedConsoleOnly() async throws {
        let provider = MockLocationProvider()
        let controller = ConsoleController(
            websiteDataStore: .nonPersistent(),
            pageDefaults: pageDefaults,
            locationProvider: provider
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let accountSettled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controller.accountWeb.url != nil && !controller.accountWeb.isLoading
        }, object: nil)
        let accountOutcome = await XCTWaiter.fulfillment(of: [accountSettled], timeout: 30)
        XCTAssertEqual(accountOutcome, .completed)
        try await ConsoleController.installAccount("fixture", in: controller.accountWeb)

        let consoleURL = URL(string: "https://moonbit365.com/cloud/session/s-1")!
        controller.loadLocalHTML("<html><body><div id='app'></div></body></html>", at: consoleURL)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            web.url == consoleURL && !web.isLoading && !controller.awaitingDocumentCommit
        }, object: nil)
        let loadedOutcome = await XCTWaiter.fulfillment(of: [loaded], timeout: 15)
        XCTAssertEqual(loadedOutcome, .completed)

        let rawGranted = try await web.callAsyncJavaScript(
            "return await window.__openseekMobileLocation.getCurrent(JSON.stringify({ session: 's-1', desired_accuracy: 'approximate' }));",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        let grantedText = try XCTUnwrap(rawGranted as? String)
        let granted = try JSONDecoder().decode(ConsoleLocationReply.self, from: Data(grantedText.utf8))
        XCTAssertEqual(provider.requestedAccuracies, [.approximate])
        XCTAssertEqual(granted.status, "ok")
        XCTAssertEqual(granted.coordinateSystem, "WGS84")
        XCTAssertEqual(granted.place?.formattedAddress, "上海市黄浦区南京东路人民广场")

        provider.nextReply = .failure(
            status: "denied",
            canOpenSettings: true,
            message: "Location permission was denied."
        )
        let rawDenied = try await web.callAsyncJavaScript(
            "return await window.__openseekMobileLocation.getCurrent('{}');",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        let deniedText = try XCTUnwrap(rawDenied as? String)
        let denied = try JSONDecoder().decode(ConsoleLocationReply.self, from: Data(deniedText.utf8))
        XCTAssertEqual(provider.requestedAccuracies, [.approximate, .precise])
        XCTAssertEqual(denied.status, "denied")
        XCTAssertEqual(denied.canOpenSettings, true)
    }
}
