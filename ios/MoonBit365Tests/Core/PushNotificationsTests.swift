import XCTest
@testable import MoonBit365

final class PushNotificationsTests: XCTestCase {
    private let first = PushOwner(account: "a", scope: "1")
    private let second = PushOwner(account: "b", scope: "2")
    private let path = "/cloud/session/c1"

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "push.tests." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testDeviceUsesTheSigningEnvironmentAndPreservesLeadingZeroes() {
        let data = Data([0, 0x0b, 0xff])
        XCTAssertEqual(PushDevice(token: data, entitlement: "development"), .ready(environment: "sandbox", token: "000bff"))
        XCTAssertEqual(PushDevice(token: data, entitlement: "production"), .ready(environment: "production", token: "000bff"))
        XCTAssertEqual(PushDevice(token: data, entitlement: nil), .failed)
        XCTAssertEqual(PushDevice(token: Data(), entitlement: "production"), .failed)
    }

    func testOnlyTheVisibleConversationSuppressesForegroundBanners() throws {
        let cloud = try XCTUnwrap(PushTarget(["kind": "cloud_finished", "url": path]))
        XCTAssertFalse(cloud.shouldPresent(over: URL(string: path, relativeTo: Console.origin)))
        XCTAssertTrue(cloud.shouldPresent(over: nil))
        let device = "/device/d%201/chat/session/c1"
        for kind in ["approval", "finished"] {
            let alert = try XCTUnwrap(PushTarget(["kind": kind, "url": device]))
            XCTAssertTrue(alert.shouldPresent(over: URL(string: path, relativeTo: Console.origin)))
            XCTAssertFalse(alert.shouldPresent(over: URL(string: device, relativeTo: Console.origin)))
        }
        let test = try XCTUnwrap(PushTarget(["kind": "test", "url": "/cloud"]))
        XCTAssertTrue(test.shouldPresent(over: Console.home))
    }

    func testRejectsUnrelatedLinksAndMismatchedKinds() {
        for link in ["https://moonbit365.com" + path, "//example.com", "/cloud/session/..", "/cloud/session/%2E",
                     "/cloud/session/a?next=b", "/cloud/session/a#b", "/cloud/draft/a", "/device/d/chat/session/c1"] {
            XCTAssertNil(PushTarget(["kind": "cloud_finished", "url": link]))
        }
        XCTAssertNil(PushTarget(["kind": "approval", "url": path]))
    }

    func testColdStartWaitsForTheSameAccountAndConsumesTheTapOnce() throws {
        let defaults = try isolatedDefaults()
        var app = PushSession(defaults: defaults)
        XCTAssertTrue(app.bind(first))
        app[first.account] = true
        let target = try XCTUnwrap(PushTarget(["kind": "cloud_finished", "url": path]))
        var launch = PushSession(defaults: defaults)
        launch.enqueue(target, deliveredAt: Date())
        XCTAssertNil(launch.takePending())
        XCTAssertFalse(launch.bind(first))
        XCTAssertEqual(launch.takePending()?.1, path)
        XCTAssertNil(launch.takePending())
        XCTAssertFalse(launch.bind(nil))
        launch.enqueue(target, deliveredAt: Date())
        XCTAssertTrue(launch.bind(second))
        XCTAssertNil(launch.takePending())
        XCTAssertNil(launch[second.account])
        launch[second.account] = true
        launch.enqueue(target, deliveredAt: .distantPast)
        XCTAssertNil(launch.takePending())
        launch.signedOut()
        XCTAssertFalse(launch.accepts(deliveredAt: Date()))
        XCTAssertEqual(launch[first.account], true)
    }

    func testChoicesArePerAccountAndInstallation() throws {
        let defaults = try isolatedDefaults()
        let app = PushSession(defaults: defaults)
        app[first.account] = false
        XCTAssertNil(app[second.account])
        app[second.account] = true
        XCTAssertEqual(PushSession(defaults: defaults)[first.account], false)
        XCTAssertNil(PushSession(defaults: try isolatedDefaults())[first.account])
    }
}
