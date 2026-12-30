import SwiftUI
import WebKit
import XCTest
@testable import MoonBit365

extension XCTestCase {
    @MainActor
    func recoveryForm(_ action: String, in controller: ConsoleController, after token: String? = nil) async throws -> ConsoleToolForm {
        func current() -> ConsoleToolForm? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleRecovery>)?.rootView.content }.first
        }
        try await waitUntil("enabled recovery action \(action)") {
            current()?.page.token != token && current()?.page.items.contains { $0.id == action && $0.enabled == true } == true
        }
        return try XCTUnwrap(current())
    }
}

@MainActor final class OfflineConversationTests: XCTestCase {
    private let session = "11111111-1111-4111-8111-111111111111"
    private let account = #"{"token":"ts_offline_fixture","user":{"user_id":"123","login":"Fixture","avatar_url":""}}"#

    func testRetryAndReopenCachedConversationWhileOffline() async throws {
        let name = "offline.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: try XCTUnwrap(Console.origin.host), .path: "/", .name: "test-session", .value: "fixture", .secure: "TRUE"
        ]))
        await store.httpCookieStore.setCookie(cookie)
        let route = Console.home.appending(path: "session/" + session)
        defaults.set(route, forKey: "console.lastPage")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer { window.rootViewController = nil; window.isHidden = true; previous?.makeKey() }

        func launch(offlineReopen: Bool) throws -> (ConsoleController, WKWebView) {
            let controller = ConsoleController(websiteDataStore: store, pageDefaults: defaults)
            controller.loadViewIfNeeded()
            let web = try XCTUnwrap(controller.composer.web)
            web.configuration.userContentController.addUserScript(networkFixture(offlineReopen: offlineReopen))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            return (controller, web)
        }

        let (controller, web) = try launch(offlineReopen: false)
        try await waitForFrontend(web, at: route)
        try await waitForPageCondition("window.network?.disconnect", in: web, named: "initial history request")
        _ = try await web.evaluateJavaScript("network.disconnect()")
        let recovery = try await recoveryForm("retry", in: controller)
        let menu = try await visibleMenu(in: controller, window: window)
        let failedActions = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleChatActionsButton }.first)
        XCTAssertNil(menu.menu)
        XCTAssertTrue(failedActions.isHidden, "A failed conversation should only offer navigation and retry")
        let duplicateActions = try await web.evaluateJavaScript("""
            [...document.querySelectorAll('main > .topbar button, .content > .right-panel-toggle')].some(button => {
                const rect = button.getBoundingClientRect();
                return !button.disabled && rect.width > 0 &&
                    button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
            })
            """)
        XCTAssertEqual(duplicateActions as? Bool, false, "Unavailable conversation actions should not receive taps")
        capture(window, named: "Offline conversation")
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        drawer.settle(open: false, animated: false)

        _ = try await web.evaluateJavaScript("network.online = true")
        recovery.perform("retry")
        let transcript = "document.querySelector('#transcript')?.innerText"
        let message = "这是一条已保存的消息 \(session)"
        let rendered = "\(transcript)?.includes('\(message)')"
        try await waitForPageCondition(rendered, in: web, named: "retried conversation")
        let requests = try await web.evaluateJavaScript("network.reads")
        XCTAssertEqual(requests as? [String], Array(repeating: route.lastPathComponent, count: 2))
        XCTAssertEqual(web.url, route)
        // Both recent rows have the same title. Select each from the native drawer
        // and check the conversation actually rendered by the packaged frontend.
        for selected in ["22222222-2222-4222-8222-222222222222", session] {
            menu.sendActions(for: .primaryActionTriggered)
            let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            try await waitUntil("both recent conversations") {
                host.rootView.model.cloudChats.count == 2
            }
            let rows = host.rootView.model.cloudChats
            XCTAssertEqual(Set(rows.map(\.title)), ["离线测试"])
            let row = try XCTUnwrap(rows.first { $0.id.session == selected })
            host.rootView.model.openCloudChat(row.id)
            try await waitUntil("navigation to \(selected)") {
                web.url?.lastPathComponent == selected && drawer.parent == nil
            }
            try await waitForPageCondition("\(transcript)?.includes('\(selected)')", in: web, named: "selected conversation \(selected)")
        }
        // Wait for the first controller to finish persisting the page before closing it.
        let cachedMessage = """
            (await window.webkit.messageHandlers.consoleHistoryCache.postMessage({
                token: 'ts_offline_fixture', action: 'read', session: '\(session)', view: 'minimal'
            })).page?.messages.some(message => message.data.content === '\(message)')
            """
        try await waitForPageCondition(cachedMessage, in: web, named: "persisted message for \(session)",
                                       timeout: WebKitTimeout.navigation)

        // All routes, including account exchange, are offline on the second launch.
        let (restored, reopened) = try launch(offlineReopen: true)
        try await waitForFrontend(reopened, at: route)
        try await waitForPageCondition("window.network?.disconnect", in: reopened, named: "history refresh after reopening")
        try await waitForPageCondition(cachedMessage, in: reopened, named: "cached message accessible after reopening",
                                       timeout: WebKitTimeout.navigation)
        try await waitForPageCondition(rendered, in: reopened, named: "restored cached message for \(session)")
        _ = try await reopened.evaluateJavaScript("network.disconnect()")
        try await waitForPageCondition("network.failed", in: reopened, named: "offline refresh failure")
        try await waitUntil("offline connection status") {
            !restored.composer.isHidden && restored.composer.controls?.items.contains { item in
                item.id == "connection" && item.title.contains("无法连接")
            } == true
        }
        let history = try await reopened.evaluateJavaScript("\(transcript)")
        XCTAssertTrue((history as? String)?.contains(message) == true)
        XCTAssertEqual(reopened.url, route)
        let offlineMenu = try await visibleMenu(in: restored, window: window)
        capture(window, named: "Cached conversation offline")

        // Leave the restored conversation, then reopen it from native history with the network offline.
        offlineMenu.sendActions(for: .primaryActionTriggered)
        func sidebar() throws -> (SidebarDrawer, ConsoleNavigator) {
            let drawer = try XCTUnwrap(restored.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            return (drawer, host.rootView)
        }
        let (firstDrawer, navigator) = try sidebar()
        navigator.perform(.newCloud)
        try await waitUntil("new Cloud draft") {
            reopened.url == Console.home && firstDrawer.parent == nil
        }
        offlineMenu.sendActions(for: .primaryActionTriggered)
        let (secondDrawer, recent) = try sidebar()
        let id = ConsoleCloudChat.ID(account: "123", session: session)
        let cachedChat = try XCTUnwrap(recent.model.cloudChats.first { $0.id == id })
        XCTAssertFalse(cachedChat.current)
        XCTAssertTrue(cachedChat.independent)
        let projectChat = try XCTUnwrap(recent.model.cloudChats.first { $0.id != id })
        XCTAssertFalse(projectChat.independent)
        XCTAssertEqual(projectChat.projectId, "core")
        XCTAssertEqual(projectChat.projectName, "Core")
        recent.model.openCloudChat(cachedChat.id)
        try await waitUntil("cached conversation selection") {
            reopened.url == route && secondDrawer.parent == nil && recent.model.cloudChats.contains { $0.id == id && $0.current }
        }
        try await waitForPageCondition(rendered, in: reopened, named: "cached message after sidebar navigation")

        let offlineActions = try XCTUnwrap(restored.conversationView.subviews.compactMap { $0 as? ConsoleChatActionsButton }.first)
        func menuActions() -> [UIAction] {
            offlineActions.menu?.children.compactMap { $0 as? UIAction } ?? []
        }
        try await waitUntil("conversation actions menu", timeout: 5) {
            !offlineActions.isHidden && menuActions().contains { $0.identifier.rawValue == "export" }
        }
        let firstAction = try XCTUnwrap(menuActions().first)
        XCTAssertEqual(firstAction.identifier.rawValue, "panel")
        XCTAssertEqual(firstAction.title, "项目文件")

        let action = try XCTUnwrap(menuActions().first { $0.identifier.rawValue == "export" })
        XCTAssertEqual(action.title, "导出")
        offlineActions.sendAction(action)
        try await waitUntil("download action") {
            restored.children.compactMap { ($0 as? UIHostingController<ConsoleToolScreen>)?.rootView.content }
                .first?.page.items.contains { $0.id == "download" && $0.enabled == true } == true
        }
    }

    private func visibleMenu(in controller: ConsoleController, window: UIWindow) async throws -> ConsoleMenuButton {
        let menu = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        try await waitUntil("reachable conversation menu", timeout: 5) {
            let center = menu.convert(CGPoint(x: menu.bounds.midX, y: menu.bounds.midY), to: window)
            return cover.isHidden && window.hitTest(center, with: nil) === menu
        }
        return menu
    }

    func testCacheSeparatesAccountsAndRemovesBothHistoryViews() async throws {
        let name = "offline.cache." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = ConsoleController(websiteDataStore: .nonPersistent(), pageDefaults: defaults)
        let storage = controller.accountWeb
        storage.loadHTMLString(ConsoleController.accountDocument, baseURL: Console.home)
        try await waitForPageCondition("document.documentElement.hasAttribute('data-seekmoon-account')",
                                       in: storage, named: "account storage document", timeout: WebKitTimeout.launch)
        try await ConsoleController.installAccount(account, in: storage)
        func cache(_ action: String, token: String = "ts_offline_fixture", view: String = "minimal") async throws -> [String: Any] {
            let reply = try await controller.historyCache(["action": action, "session": session, "token": token, "view": view,
                "page": ["etag": view], "titles": [session: "Saved chat"],
                "locations": [session: ["Project", "p", "Core"]]])
            return try XCTUnwrap(reply as? [String: Any])
        }
        _ = try await cache("write")
        _ = try await cache("write", view: "detail")
        _ = try await cache("save_titles")
        let catalog = try await cache("list")
        let entries = try XCTUnwrap(catalog["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?["session"] as? String, session)
        XCTAssertEqual(entries.first?["title"] as? String, "Saved chat")
        XCTAssertEqual(entries.first?["location"] as? [String], ["Project", "p", "Core"])
        for view in ["minimal", "detail"] {
            let read = try await cache("read", view: view)
            XCTAssertEqual((read["page"] as? [String: String])?["etag"], view)
        }

        let other = #"{"token":"ts_other","user":{"user_id":"456","login":"Other","avatar_url":""}}"#
        try await ConsoleController.installAccount(other, in: storage)
        let otherCatalog = try await cache("list", token: "ts_other")
        XCTAssertEqual(otherCatalog["entries"] as? [[String: String]], [])
        _ = try await cache("remove") // An outstanding request from the previous account.
        try await ConsoleController.installAccount(account, in: storage)
        let preserved = try await cache("list")
        XCTAssertEqual(preserved["entries"] as? [[String: String]], catalog["entries"] as? [[String: String]])
        _ = try await cache("remove")
        _ = try await cache("write", view: "detail") // A delayed network reply after deletion.
        for view in ["minimal", "detail"] {
            let read = try await cache("read", view: view)
            XCTAssertTrue(read["page"] is NSNull)
        }
        let empty = try await cache("list")
        XCTAssertEqual(empty["entries"] as? [[String: String]], [])
    }

    private func capture(_ window: UIWindow, named name: String) {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func networkFixture(offlineReopen: Bool) -> WKUserScript {
        WKUserScript(source: """
            localStorage.setItem('openseek.language', 'zh-Hans');
            const network = window.network = {online: false, reads: []};
            if (\(offlineReopen)) {
                // Hold the real cache reply until the network refresh starts, regardless of simulator speed.
                const refresh = new Promise(resolve => network.releaseHistory = resolve);
                const handlers = Object.getPrototypeOf(window.webkit.messageHandlers.consoleHistoryCache);
                const post = handlers.postMessage;
                handlers.postMessage = function(request) {
                    const reply = post.call(this, request);
                    if (request?.action !== 'read' || request.session !== '\(session)') return reply;
                    return Promise.all([reply, refresh]).then(([result]) => result);
                };
            }
            window.WebSocket = class extends EventTarget { close() {} };
            window.fetch = async (input, options) => {
                const path = new URL(new Request(input, options).url).pathname;
                const id = '\(session)';
                if (\(!offlineReopen)) {
                    if (path === '/v2/auth/me') return Response.json({user_id:'123', login:'Fixture', avatar_url:''});
                    if (path === '/v2/auth/session') return Response.json(\(account));
                }
                if (path.endsWith('/messages')) {
                    network.reads.push(path.split('/')[3]);
                    network.releaseHistory?.();
                    if (!network.online) {
                        await new Promise(resolve => network.disconnect = resolve);
                        network.failed = true;
                        throw new TypeError('Load failed');
                    }
                    const content = '这是一条已保存的消息 ' + path.split('/')[3];
                    return Response.json({generating:false, messages:[{task_id:id,kind:'assistant_message',data:{content},created_at:1000}],
                        session:{events:[{sequence:1,ts:1000,item:{kind:'assistant',payload:{content}}}]}});
                }
                if (\(!offlineReopen) && path === '/v1/projects') return Response.json({projects:[{id:'core',name:'Core'}]});
                if (\(!offlineReopen) && path === '/v1/sessions') return Response.json({sessions:[id, '22222222-2222-4222-8222-222222222222'].map(
                    (id, index) => ({id, title:'离线测试', project_id:index ? 'core' : undefined,
                        updated_at:1000, generating:false, archived:false}))});
                if (!network.online) throw new TypeError('Load failed');
                if (path.endsWith('/events')) return new Response(new ReadableStream(), {headers:{'Content-Type':'text/event-stream'}});
                return Response.json({}, {status:404});
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
