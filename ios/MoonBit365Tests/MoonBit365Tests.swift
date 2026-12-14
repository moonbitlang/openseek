import CryptoKit
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import XCTest
@testable import MoonBit365

// Page-side fixtures drive the same messages as the packaged renderer.
private let pageFixtureHTML = """
    <script>
    function reportPage(state, fields = {}) {
        window.webkit.messageHandlers.consolePageV1.postMessage({href: location.href, state, ...fields});
    }
    </script>
    """

let sidebarFixtureHTML = """
    \(pageFixtureHTML)
    <script>
    window.consoleSidebarV1 = {perform(account, action) {
        if (account !== 'fixture') return false;
        const dialog = document.getElementById(action + '-dialog');
        if (!dialog) return false;
        dialog.showModal();
        return true;
    }};
    addEventListener('load', () => {
        reportPage('chat');
        const tools = ['settings', 'skills'].filter(id => document.getElementById(id + '-dialog'))
            .map(id => ({id, title: id}));
        webkit.messageHandlers.consoleSidebarV1.postMessage({event: 'state', data: {
            account: 'fixture', identity: {login: 'Fixture', avatar: null}, tools,
            canCreate: true, canImport: true, canRetry: false, notice: null
        }});
    });
    </script>
    """

@MainActor final class MoonBit365Tests: XCTestCase {
    private lazy var pageDefaults: UserDefaults = {
        let name = "MoonBit365Tests.routes." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }()

    private func testConsole(_ store: WKWebsiteDataStore = .nonPersistent()) -> ConsoleController {
        ConsoleController(websiteDataStore: store, pageDefaults: pageDefaults)
    }

    @discardableResult
    private func waitForWelcome(
        _ controller: ConsoleController, file: StaticString = #filePath, line: UInt = #line
    ) async throws -> URL {
        let account = controller.accountWeb
        let chat = controller.conversationView
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" },
                                  file: file, line: line)
        func hasWelcomeScreen() -> Bool {
            controller.children.contains { $0 is UIHostingController<WelcomeScreen> }
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            hasWelcomeScreen() && chat.accessibilityElementsHidden && cover.isHidden && account.url != nil && !account.isLoading
        }, object: nil)
        // A fresh WebKit process can take longer to launch than a normal UI interaction.
        let result = await XCTWaiter.fulfillment(of: [ready], timeout: 30)
        return try XCTUnwrap(result == .completed ? account.url : nil,
            "Timed out waiting for the welcome screen (attached: \(hasWelcomeScreen()), account URL present: \(account.url != nil), " +
            "account loading: \(account.isLoading), conversation hidden: \(chat.accessibilityElementsHidden), cover hidden: \(cover.isHidden))",
            file: file, line: line)
    }

    private func performDrawerAction(_ action: ConsoleCatalog.Action, in controller: ConsoleController) async throws {
        let button = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !button.isHidden }, object: nil)
        await fulfillment(of: [visible], timeout: 8)
        button.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        host.rootView.perform(action)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in drawer.parent == nil }, object: nil)
        await fulfillment(of: [settled], timeout: 8)
    }

    private func shellFixture() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: type(of: self)).url(forResource: "protocol", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    func testTypedCommandsMatchSharedWireExamples() throws {
        let samples = try XCTUnwrap(JSONSerialization.jsonObject(with: shellFixture()) as? [String: ConsoleMobileShell.Message])
        func check(_ key: String, _ command: MobileCommand) throws {
            let sample = try XCTUnwrap(samples[key])
            let (domain, action, data) = command.wire
            XCTAssertEqual(domain, sample["domain"] as? String, key)
            XCTAssertEqual(action, sample["action"] as? String, key)
            XCTAssertEqual(data as NSDictionary, sample["data"] as? NSDictionary, key)
        }
        func state<T: Decodable>(_ key: String, _ type: T.Type) throws -> T {
            let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(samples[key]?["data"]))
            return try JSONDecoder().decode(type, from: data)
        }
        let workspaces = try state("workspaces", ConsoleWorkspaces.self)
        let scope = try XCTUnwrap(workspaces.scope)
        let project = try XCTUnwrap(workspaces.projects.first)
        let chat = try XCTUnwrap(project.chats.first(where: \.offersOpen))
        try check("openWorkspace", .workspace(.openConversation(project.id, session: chat.session), scope: scope))
        try check("newWorkspace", .workspace(.newConversation(project.id), scope: scope))
        try check("moreWorkspace", .workspace(.showMore(project.id), scope: scope))
        try check("refreshWorkspace", .refreshDevices(account: XCTUnwrap(workspaces.account), scope: scope))
        let sidebar = try state("sidebar", ConsoleCatalog.self)
        let settings = try XCTUnwrap(sidebar.action("settings"))
        try check("openSettings", .sidebar(.init(id: settings.id), account: sidebar.account, scope: XCTUnwrap(sidebar.scope)))
        let skills = try state("skills", ConsoleSkillsBar.Page.self)
        let tab = try XCTUnwrap(skills.list?.tabs.first { !$0.selected })
        try check("selectTab", .control(.skills, token: skills.token, id: tab.id))
        let nav = try state("settingsNavigation", ConsoleSettingsNavigation.self)
        let remote = try XCTUnwrap(nav.sections.first { $0.id == "remote" })
        try check("openDevices", .control(.settingsNavigation, token: nav.token, id: remote.id))
        let devices = try state("settingsDevices", ConsoleSettingsDevices.self)
        let remove = try XCTUnwrap(devices.devices.first?.remove)
        try check("removeDevice", .control(.settingsDevices, token: devices.token, id: remove.id))
        let mcp = try state("settingsMCP", ConsoleSettingsMCP.self)
        let link = try XCTUnwrap(mcp.form.rows.first?.controls.first { $0.kind == .link })
        try check("authorize", .control(.settingsMCP, token: mcp.token, id: link.id))
        try check("export", .control(.chatHeader, token: "menu", id: "export"))
        try check("jumpToLatest", .jumpToLatest(token: "transcript"))
        let glass = try state("hostedSurfaces", ConsoleHostedGlass.Placement.self)
        let transfer = try XCTUnwrap(glass.transfer)
        try check("prepared", .prepared(token: transfer.token, available: true))
        try check("keyboard", .keyboard(token: transfer.token, moving: false, visible: true))
        let editor = try state("composer", ConsoleComposer.State.self)
        let draft = ComposerInput.Draft(text: editor.text, revision: editor.revision)
        let file = ComposerAttachment(name: "note.txt", type: "text/plain", base64: "SGk=")
        try check("edit", .composer(.edit(draft), token: editor.token))
        try check("key", .composer(.key(.enter, draft), token: editor.token))
        let send = try XCTUnwrap(editor.actions.first { $0.enabled && $0.id == "send" })
        try check("send", .composer(.activate(send, draft), token: editor.token))
        for (id, intent) in [("goal", "setGoal"), ("stop", "stop")] {
            let action = ConsoleComposer.Action(id: id, intent: intent, label: id, enabled: true)
            try check(id, .composer(.activate(action, draft), token: editor.token))
        }
        try check("paste", .composer(.paste(file), token: editor.token))
        try check("pickFile", .composer(.pickFile(file, batch: "b", last: true), token: editor.token))
        try check("discardFiles", .composer(.discardFiles(batch: "b"), token: editor.token))
    }

    func testInvalidCapabilitiesCannotClaimTheShellDocument() async throws {
        let messages = try XCTUnwrap(JSONSerialization.jsonObject(with: shellFixture()) as? [String: ConsoleMobileShell.Message])
        let hello = try XCTUnwrap(messages["hello"])
        let document = try XCTUnwrap(hello["documentId"] as? String)
        let web = WKWebView()
        web.loadHTMLString("<script>window.consoleMobileShellV2 = {documentId: '\(document)'}</script>", baseURL: Console.home)
        try await waitForPageCondition("window.consoleMobileShellV2", in: web)

        for (name, invalid) in try XCTUnwrap(messages["invalidHelloCapabilities"]) {
            let shell = ConsoleMobileShell(offering: ["page", "account", "cloudHistory", "sidebar"])
            let ready = expectation(description: name)
            var malformed = hello
            malformed["capabilities"] = invalid
            shell.receive(malformed, in: web, didNegotiate: { XCTFail(name); ready.fulfill() }, deliver: { _, _, _ in })
            shell.receive(hello, in: web, didNegotiate: { ready.fulfill() }, deliver: { _, _, _ in })
            await fulfillment(of: [ready], timeout: 5)
            XCTAssertEqual(shell.capabilities, ["page", "account", "cloudHistory"], name)
        }
    }

    func testOnlyTheMatchingTerminalResultSettlesAShellRequest() async throws {
        let messages = try XCTUnwrap(JSONSerialization.jsonObject(with: shellFixture()) as? [String: ConsoleMobileShell.Message])
        let hello = try XCTUnwrap(messages["hello"])
        let document = try XCTUnwrap(hello["documentId"] as? String)
        let web = WKWebView()
        web.loadHTMLString("""
            <script>
            window.commands = [];
            window.consoleMobileShellV2 = {documentId: '\(document)', dispatch(command) {
                commands.push(command);
                return true;
            }};
            </script>
            """, baseURL: Console.home)
        try await waitForPageCondition("window.consoleMobileShellV2", in: web)
        let shell = ConsoleMobileShell(offering: ["page", "account", "cloudHistory"])
        let ready = expectation(description: "negotiated document")
        func receive(_ message: ConsoleMobileShell.Message) {
            shell.receive(message, in: web, didNegotiate: { ready.fulfill() },
                          deliver: { _, _, _ in XCTFail("Unexpected state or event") })
        }
        receive(hello)
        await fulfillment(of: [ready], timeout: 5)
        // The partial hello does not grant the drawer, even in the live document.
        receive(try XCTUnwrap(messages["sidebar"]))
        receive(try XCTUnwrap(messages["openSidebar"]))
        let open = try XCTUnwrap(messages["open"])
        let chat = try JSONDecoder().decode(ConsoleCloudChat.ID.self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(open["data"])))
        var outcomes: [Bool] = []
        shell.send(.open(chat), web: web) { outcomes.append($0) }
        try await waitForPageCondition("commands.length === 1", in: web)
        let raw = try await web.evaluateJavaScript("commands[0]")
        let sent = try XCTUnwrap(raw as? ConsoleMobileShell.Message)
        let id = try XCTUnwrap(sent["requestId"] as? String)
        XCTAssertEqual(sent as NSDictionary, open.merging(["requestId": id]) { _, new in new } as NSDictionary)
        func reply(_ name: String, _ fields: ConsoleMobileShell.Message = [:]) throws {
            var result = try XCTUnwrap(messages[name])
            result["requestId"] = id
            receive(result.merging(fields) { _, new in new })
        }
        try reply("accepted")
        try reply("completed", ["domain": "page"])
        try reply("completed", ["documentId": "old"])
        try reply("completed", ["requestId": "other"])
        XCTAssertTrue(outcomes.isEmpty)
        try reply("failed")
        try reply("completed")
        XCTAssertEqual(outcomes, [false])

        shell.send(.open(chat), web: web) { outcomes.append($0) }
        shell.reset()
        XCTAssertEqual(outcomes, [false, false])

        // The dispatcher accepts the command, but no result reaches WebKit.
        let silent = ConsoleMobileShell(offering: shell.offered, resultTimeout: .zero)
        let connected = expectation(description: "reconnected")
        silent.receive(hello, in: web, didNegotiate: { connected.fulfill() }, deliver: { _, _, _ in })
        await fulfillment(of: [connected], timeout: 5)
        let expired = expectation(description: "lost result")
        silent.send(.open(chat), web: web) { outcomes.append($0); expired.fulfill() }
        await fulfillment(of: [expired], timeout: 5)
        try await waitForPageCondition("commands.length === 3", in: web)
        var late = try XCTUnwrap(messages["completed"])
        late["requestId"] = try await web.evaluateJavaScript("commands[2].requestId")
        silent.receive(late, in: web, didNegotiate: { XCTFail() }, deliver: { _, _, _ in })
        XCTAssertEqual(outcomes, [false, false, false])
    }

    func testMobileShellRoutesNativeHistoryByIDAndRetiresThePreviousDocument() async throws {
        let fixture = String(decoding: try shellFixture(), as: UTF8.self)
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForWelcome(controller)
        let web = try XCTUnwrap(controller.composer.web)
        let menu = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        let html = """
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <button id="native-sidebar-toggle">Open</button>
            <script>
            const f = \(fixture);
            const post = m => webkit.messageHandlers.consoleMobileShellV2.postMessage(m);
            const catalog = account => webkit.messageHandlers.consoleSidebarV1.postMessage({event:'state',data:{
                account,identity:{login:account},tools:[],canCreate:true,canImport:true,canRetry:false}});
            window.opened = [];
            window.consoleMobileShellV2 = {documentId: f.hello.documentId, dispatch(command) {
                if (command.type !== 'command' || command.version !== 2 || command.documentId !== this.documentId ||
                    command.domain !== f.open.domain || command.action !== f.open.action ||
                    command.data.account !== f.open.data.account || !command.requestId) return false;
                post({...f.accepted,requestId:command.requestId});
                opened.push(command.data.session);
                post({...f.completed,requestId:command.requestId});
                return true;
            }};
            addEventListener('load', () => {
                post(f.hello);
                post(f.page);
                post(f.history);
                catalog(f.account.data.id);
                post(f.account);
                post({...f.page,data:{href:location.href,state:'chat'}});
            });
            </script>
            """
        controller.loadLocalHTML(html, at: Console.home)
        func until(_ check: @escaping () -> Bool, line: UInt = #line) async throws {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in check() }, object: nil)
            let outcome = await XCTWaiter.fulfillment(of: [expectation], timeout: 10)
            XCTAssertEqual(outcome, .completed, line: line)
            if outcome != .completed { throw CocoaError(.coderValueNotFound) }
        }
        func openDrawer() throws -> (SidebarDrawer, NavigationModel) {
            menu.sendActions(for: .primaryActionTriggered)
            let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            return (drawer, host.rootView.model)
        }
        try await until { !menu.isHidden && cover.isHidden }
        var ids: [String] = []
        for index in [1, 0] {
            let (drawer, model) = try openDrawer()
            XCTAssertEqual(model.cloudChats.map(\.title), ["Review", "Review"])
            let id = try XCTUnwrap(model.cloudChats.indices.contains(index) ? model.cloudChats[index].id : nil)
            ids.append(id.session)
            model.openCloudChat(id)
            try await until { drawer.parent == nil }
        }
        let opened = try await web.evaluateJavaScript("opened")
        XCTAssertEqual(opened as? [String], ids)
        XCTAssertNotEqual(ids.first, ids.last)
        let (drawerA, modelA) = try openDrawer()
        let oldChat = try XCTUnwrap(modelA.cloudChats.first)
        _ = try await web.evaluateJavaScript("""
            catalog('account-b');
            post({...f.account,data:{id:'account-b'}});
            post(f.history);
            webkit.messageHandlers.consoleCloudHistoryV1.postMessage(f.history.data.chats);
            true;
            """)
        try await until { drawerA.parent == nil }
        let (drawerB, modelB) = try openDrawer()
        XCTAssertEqual(modelB.catalog.account, "account-b")
        XCTAssertTrue(modelB.cloudChats.isEmpty)
        modelA.openCloudChat(oldChat.id)
        _ = try await web.evaluateJavaScript("post(f.crashed); post(f.account); post(f.history); catalog('account-a'); true")
        try await until { drawerB.parent == nil && menu.isHidden }
        let afterCrash = try await web.evaluateJavaScript("opened")
        XCTAssertEqual(afterCrash as? [String], ids)

        // A late hello can have exactly the same URL after reloading.
        controller.loadLocalHTML("""
            <script>
            window.consoleMobileShellV2 = {documentId:'replacement'};
            const f = \(fixture);
            const post = m => webkit.messageHandlers.consoleMobileShellV2.postMessage(m);
            addEventListener('load', () => {
                post(f.hello); post({...f.page,data:{state:'signIn',href:location.href}});
                post({...f.hello,documentId:'replacement'});
                post({...f.page,documentId:'replacement',data:{state:'ready',href:location.href}});
            });
            </script>
            """, at: Console.home)
        try await until { !web.isLoading && cover.isHidden }
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        XCTAssertTrue(menu.isHidden)
    }

    func testSignedOutStartupUsesLocalWelcomeAndCoversAnEmptyConsoleUntilItRenders() async throws {
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        let status = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIStackView }.first)
        let rabbit = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? LaunchRabbitView }.first)
        window.layoutIfNeeded()
        XCTAssertEqual(status.arrangedSubviews.filter { !$0.isHidden }, [rabbit])
        XCTAssertEqual(rabbit.bounds.height, 60, accuracy: 0.5)
        XCTAssertEqual(rabbit.convert(rabbit.bounds, to: cover).midY, cover.bounds.midY, accuracy: 0.5)
        XCTAssertEqual(rabbit.image?.renderingMode, .alwaysTemplate)
        let reduced = UIAccessibility.isReduceMotionEnabled
        try XCTContext.runActivity(named: reduced ? "Static launch mark with Reduce Motion" : "Animated launch mark") { _ in
            if reduced {
                XCTAssertNil(rabbit.layer.animation(forKey: "launch.hop"))
            } else {
                let hop = try XCTUnwrap(rabbit.layer.animation(forKey: "launch.hop") as? CAKeyframeAnimation)
                XCTAssertEqual(hop.duration, 1.9)
            }
        }
        let url = try await waitForWelcome(controller)
        XCTAssertNil(rabbit.layer.animation(forKey: "launch.hop"))
        let local = try await controller.accountWeb.evaluateJavaScript("document.documentElement.hasAttribute('data-seekmoon-account') && performance.getEntriesByType('resource').length === 0")
        XCTAssertEqual(local as? Bool, true)
        try await ConsoleController.installAccount("fixture", in: controller.accountWeb)

        controller.loadLocalHTML("<html style='background:#191919'><body>\(pageFixtureHTML)<div id='app'></div></body></html>", at: url)
        XCTAssertNotNil(cover.subviews.first { $0.accessibilityIdentifier == "console.previousScreen" })
        let waiting = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !web.isLoading && !controller.conversationView.accessibilityElementsHidden && !cover.isHidden
        }, object: nil)
        await fulfillment(of: [waiting], timeout: 10)
        XCTAssertTrue(rabbit.isHidden, "A later page load must not replay the launch mark")
        let stored = try await web.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')")
        XCTAssertEqual(stored as? String, "fixture")
        let loadingHeader = try await web.callAsyncJavaScript("""
            document.querySelector('#app').innerHTML = '<div class="app" data-native-page="loading"><div class="content"><main><div class="topbar">New chat</div><section id="transcript">Conversation</section></main></div></div>';
            reportPage('loading', {inline: false});
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
            return getComputedStyle(document.querySelector('.topbar')).visibility;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(loadingHeader as? String, "hidden")
        XCTAssertFalse(cover.isHidden, "The presence of transcript markup must not release the native cover")
        _ = try await web.evaluateJavaScript("document.querySelector('.app').removeAttribute('data-native-page'); reportPage('chat')")
        let rendered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cover.isHidden }, object: nil)
        await fulfillment(of: [rendered], timeout: 10)
        XCTAssertNil(cover.subviews.first { $0.accessibilityIdentifier == "console.previousScreen" })
        _ = try await web.evaluateJavaScript("reportPage('loading', {inline: false})")
        let switching = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !cover.isHidden }, object: nil)
        await fulfillment(of: [switching], timeout: 5)
        _ = try await web.evaluateJavaScript("reportPage('ready')")
        let recoverable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cover.isHidden }, object: nil)
        await fulfillment(of: [recoverable], timeout: 5)
        var white: CGFloat = 0
        XCTAssertTrue(web.underPageBackgroundColor.resolvedColor(with: web.traitCollection).getWhite(&white, alpha: nil))
        XCTAssertEqual(white, 25.0 / 255.0, accuracy: 0.005, "The status and home indicator areas should match the page canvas")
    }

    func testRendererCrashRevealsRecoveryUntilReloadRebindsTheComposer() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        func openChat() async throws {
            try await performDrawerAction(.newCloud, in: controller)
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !controller.composer.isHidden && cover.isHidden
            }, object: nil)], timeout: 8)
        }
        try await waitForFrontend(web, at: Console.home)
        try await openChat()
        let url = try XCTUnwrap(web.url)
        let reload = try await web.evaluateJavaScript("""
            window.dispatchEvent(new ErrorEvent('error', {error: new Error('Fixture render failure')}));
            window.webkit.messageHandlers.consolePageV1.postMessage({href: location.href, state: 'signIn'});
            document.getElementById('frontend-crash-reload')?.textContent;
            """)
        XCTAssertEqual(reload as? String, "Reload")
        let recovered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controller.composer.isHidden && cover.isHidden && !controller.conversationView.accessibilityElementsHidden
        }, object: nil)
        await fulfillment(of: [recovered], timeout: 8)
        _ = try await web.evaluateJavaScript("document.getElementById('frontend-crash-reload').click()")
        try await waitForFrontend(web, at: url)
        try await openChat()
    }

    @available(iOS 26.0, *)
    func testChatMenuReplacesWebControlAndYieldsToModal() async throws {
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        let previousKey = scene.keyWindow
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            previousKey?.makeKey()
        }
        let conversation = controller.conversationView
        let web = try XCTUnwrap(conversation.subviews.compactMap { $0 as? WKWebView }.first)
        let button = try XCTUnwrap(conversation.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let edge = try XCTUnwrap(controller.view.gestureRecognizers?.compactMap { $0 as? UIScreenEdgePanGestureRecognizer }.first)
        let url = try await waitForWelcome(controller)
        controller.loadLocalHTML("""
            <html data-theme="dark"><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>[data-theme=dark]{color-scheme:dark} [data-theme=light]{color-scheme:light}
            .sidebar-toggle { position:fixed; left:15px; top:8px; width:36px; height:36px }
            .composer-inner {position:absolute;bottom:10px;height:50px;width:90%}</style></head>
            <body><div id="app" class="app sidebar-collapsed"><button class="sidebar-toggle" id="native-sidebar-toggle">Menu</button>
            \(sidebarFixtureHTML)
            <div class="content" data-native-chat-header data-native-chat-layout><button class="right-panel-toggle" title="Files">Files</button>
            <main><div class="topbar"><h1>New chat</h1><span>Ready</span>
            <button title="Export">Export</button>
            <button title="Busy" disabled>Busy</button></div><div class="transcript"></div>
            <div class="composer"><div class="composer-inner"><textarea id="task"></textarea></div></div></main></div></div>
            <dialog id="session-import-dialog"><div class="session-import-actions"><input placeholder="Share link"></div></dialog></body></html>
            """, at: url)
        func waitForButton(visible: Bool) async {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.isHidden != visible }, object: nil)
            await fulfillment(of: [state], timeout: 5)
        }
        await waitForButton(visible: true)
        _ = try await web.evaluateJavaScript("""
            const cover = document.createElement('div');
            cover.id = 'navigation-cover';
            cover.style.cssText = 'position:fixed;inset:0;z-index:9000';
            document.body.append(cover);
            """)
        await waitForButton(visible: false)
        XCTAssertFalse(edge.isEnabled)
        _ = try await web.evaluateJavaScript("document.getElementById('navigation-cover').style.pointerEvents = 'none'")
        await waitForButton(visible: true)
        XCTAssertTrue(edge.isEnabled)
        let replaced = try await web.evaluateJavaScript("""
            const anchor = document.querySelector('.sidebar-toggle');
            getComputedStyle(anchor).opacity === '0' && anchor.getAttribute('aria-hidden') === 'true' && anchor.tabIndex === -1
            """)
        XCTAssertEqual(replaced as? Bool, true)
        XCTAssertEqual(button.frame.size, CGSize(width: 36, height: 36))
        XCTAssertEqual(button.frame.minY, web.frame.minY + web.scrollView.adjustedContentInset.top + 8, accuracy: 1)
        XCTAssertEqual(button.overrideUserInterfaceStyle, .dark)
        XCTAssertTrue(conversation.hitTest(CGPoint(x: button.frame.minX - 3, y: button.frame.midY), with: nil) === button)
        let hidden = try await web.evaluateJavaScript("""
            ['.topbar h1', '.topbar span', '.topbar button', '.right-panel-toggle']
                .every(selector => getComputedStyle(document.querySelector(selector)).visibility === 'hidden')
            """)
        XCTAssertEqual(hidden as? Bool, true)
        _ = try await web.evaluateJavaScript("document.getElementById('session-import-dialog').showModal()")
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !button.isUserInteractionEnabled }, object: nil)
        await fulfillment(of: [covered], timeout: 5)
        XCTAssertFalse(button.isHidden)
        XCTAssertFalse(edge.isEnabled)
        XCTAssertFalse(button.isAccessibilityElement)
        XCTAssertLessThan(try XCTUnwrap(conversation.subviews.firstIndex(of: button)), try XCTUnwrap(conversation.subviews.firstIndex(of: web)))
        let preserved = try await web.evaluateJavaScript("""
            document.documentElement.hasAttribute('data-ios-covered-menu') &&
            getComputedStyle(document.querySelector('.topbar')).visibility === 'hidden' &&
            getComputedStyle(document.querySelector('.right-panel-toggle')).visibility === 'hidden' &&
            getComputedStyle(document.querySelector('.content'), '::before').color === 'rgb(0, 0, 0)'
            """)
        XCTAssertEqual(preserved as? Bool, true)
        _ = try await web.evaluateJavaScript("document.documentElement.dataset.theme = 'light'")
        let light = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.overrideUserInterfaceStyle == .light }, object: nil)
        await fulfillment(of: [light], timeout: 5)
        var white: CGFloat = 0, opacity: CGFloat = 0
        XCTAssertTrue(try XCTUnwrap(conversation.backgroundColor).getWhite(&white, alpha: &opacity))
        XCTAssertEqual(white * opacity, 0.5, accuracy: 0.01)
        _ = try await web.evaluateJavaScript("document.querySelector('dialog').close()")
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.isUserInteractionEnabled }, object: nil)
        await fulfillment(of: [restored], timeout: 5)
        XCTAssertTrue(button.isAccessibilityElement)
        XCTAssertTrue(edge.isEnabled)
        XCTAssertTrue(try XCTUnwrap(conversation.backgroundColor).getWhite(&white, alpha: &opacity))
        XCTAssertEqual(white * opacity, 1, accuracy: 0.01)
        XCTAssertEqual(button.overrideUserInterfaceStyle, .light)
    }

    @available(iOS 26.0, *)
    func testComposerAndHostedDeviceSettingsShareTheLivePage() async throws {
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        let previousKey = scene.keyWindow
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            previousKey?.makeKey()
        }
        let shell = controller.conversationView
        let web = try XCTUnwrap(shell.subviews.compactMap { $0 as? WKWebView }.first)
        let composer = controller.composer
        let editor = composer.editor
        func waitUntil(_ condition: @escaping () -> Bool) async {
            let check = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
            await fulfillment(of: [check], timeout: 8)
        }
        try await waitForWelcome(controller)
        controller.loadLocalHTML("""
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>:root{color-scheme:dark;--color-bg-canvas:#191919}</style>
            <div id="app" class="app sidebar-collapsed"><button class="sidebar-toggle" id="native-sidebar-toggle">Menu</button>
            \(sidebarFixtureHTML)
            <div class="content"><main><div class="topbar"></div><div id="transcript">Conversation</div>
            <section class="composer" data-native-draft></section></main></div></div>
            <dialog id="settings-dialog"><button data-slot="dialog-close" onclick="this.parentNode.close()">Done</button>
            <section id="settings-panel-general" hidden><section class="form-section">
            <div class="form-row"><span class="form-row-label">Account</span><div class="form-row-controls"><span>Test user</span></div></div>
            </section></section>
            <section id="settings-panel-remote"><section class="form-section"><div class="form-row">
            <div class="form-row-label">Test Mac</div><div class="form-row-controls"><span>Online</span>
            <button class="danger" onclick="confirmDevice.showModal()">Remove</button></div></div></section></section>
            <section id="settings-panel-engine" hidden><input type="password" value="local-test-value"></section></dialog>
            <dialog id="confirmDevice"><button onclick="confirmDevice.close()">Cancel</button></dialog>
            <script>
            const draft = {text:'', placeholder:'Message', disabled:false, sending:false, goal:false,
                completion:false, history:false, prediction:false, attachments:{accept:'.pdf',maxBytes:20971520},
                actions:[{id:'attach',intent:'attach',label:'Attach',enabled:true},{id:'send',intent:'send',label:'Send',enabled:true}]};
            const draw = () => consoleComposerV1.present('device:fixture', JSON.stringify(draft), {
                edit(text, rendered) { draft.text = text; draw(); rendered(); },
                activate(intent) { window.sent = draft.text; return intent === 'send'; }
            });
            window.fixtureDraft = draft;
            window.addEventListener('load', draw, {once:true});
            const settings = document.getElementById('settings-dialog');
            const sections = [{id:'remote', label:'Devices'}, {id:'engine', label:'Engine'}, {id:'general', label:'General'}];
            let token;
            function show(page) {
                settings.dataset.nativeSettingsPage = page;
                for (const section of sections) {
                    document.getElementById('settings-panel-' + section.id).hidden = section.id !== page;
                }
                token = crypto.randomUUID();
                webkit.messageHandlers.consoleSettingsNavigationV1.postMessage(
                    settings.open && !confirmDevice.open ? {token, page, sections} : null);
            }
            show('remote');
            settings.addEventListener('toggle', () => show(settings.open ? settings.dataset.nativeSettingsPage : 'overview'));
            confirmDevice.addEventListener('toggle', () => show(settings.dataset.nativeSettingsPage));
            window.consoleSettingsNavigationV1 = {perform(owner, id) {
                if (token !== owner || !settings.open || confirmDevice.open) return false;
                if (id === 'close') settings.close();
                else show(id === 'back' ? 'overview' : id);
                return true;
            }};
            </script>
            """, at: try XCTUnwrap(controller.accountWeb.url))
        await waitUntil { !composer.isHidden }
        let center = CGPoint(x: editor.bounds.midX, y: editor.bounds.midY)
        XCTAssertTrue(shell.hitTest(editor.convert(center, to: shell), with: nil)?.isDescendant(of: editor) == true)
        XCTAssertTrue(editor.becomeFirstResponder())
        editor.insertText("草稿 🌓")
        editor.insertText("\nSecond line\nThird line")
        editor.selectedRange = NSRange(location: 0, length: 2)
        let add = try XCTUnwrap(composer.buttons["attach"])
        add.sendActions(for: .primaryActionTriggered)
        await waitUntil { controller.presentedViewController is UIDocumentPickerViewController }
        let documents = try XCTUnwrap(controller.presentedViewController as? UIDocumentPickerViewController)
        documents.delegate?.documentPickerWasCancelled?(documents)
        await waitUntil { controller.presentedViewController == nil }
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 2))
        let send = try XCTUnwrap(composer.buttons["send"])
        send.sendActions(for: .primaryActionTriggered)
        let sent = try await web.evaluateJavaScript("window.sent")
        XCTAssertEqual(sent as? String, "草稿 🌓\nSecond line\nThird line")
        func settings() -> UIHostingController<ConsoleSettingsScreen>? {
            controller.children.compactMap { $0 as? UIHostingController<ConsoleSettingsScreen> }.first
        }
        _ = try await web.evaluateJavaScript("document.querySelector('#settings-dialog').showModal()")
        await waitUntil { settings() != nil && composer.isHidden }
        XCTAssertFalse(editor.isFirstResponder)
        let screen = try XCTUnwrap(settings()?.rootView)
        // A hosted device form stays usable beneath the native navigation bar.
        XCTAssertTrue(screen.page.showsWebContent)
        _ = try await web.evaluateJavaScript("document.querySelector('#settings-panel-remote .form-row button').click()")
        await waitUntil { settings() == nil }
        let confirming = try await web.evaluateJavaScript("confirmDevice.open")
        XCTAssertEqual(confirming as? Bool, true)
        _ = try await web.evaluateJavaScript("confirmDevice.querySelector('button').click()")
        await waitUntil { settings() != nil }
        try XCTUnwrap(settings()?.rootView).navigate("engine")
        await waitUntil { settings()?.rootView.page.section == "engine" && !shell.accessibilityElementsHidden }
        let settingsView = try XCTUnwrap(settings()?.view)
        XCTAssertEqual(settingsView.bounds.height, controller.view.bounds.height, accuracy: 1)
        let editorPoint = CGPoint(x: web.bounds.midX, y: web.bounds.midY)
        XCTAssertTrue(controller.view.hitTest(web.convert(editorPoint, to: controller.view), with: nil)?.isDescendant(of: web) == true)
        XCTAssertNil(settings()?.rootView.mcp)
        let value = try await web.evaluateJavaScript("document.querySelector('#settings-panel-engine input').value")
        XCTAssertEqual(value as? String, "local-test-value")
        try XCTUnwrap(settings()?.rootView).navigate("back")
        await waitUntil { settings()?.rootView.page.overview == true && shell.accessibilityElementsHidden }
        let home = try XCTUnwrap(settings()?.rootView)
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "general" }).id)
        await waitUntil { settings()?.rootView.page.section == "general" &&
            settings()?.rootView.page.showsWebContent == true && !shell.accessibilityElementsHidden }
        let profile = try await web.evaluateJavaScript("document.querySelector('#settings-panel-general').innerText")
        XCTAssertTrue((profile as? String)?.contains("Test user") == true)
        try XCTUnwrap(settings()?.rootView).navigate("close")
        await waitUntil { settings() == nil && !composer.isHidden }
        let draft = try await web.evaluateJavaScript("window.fixtureDraft.text")
        XCTAssertEqual(draft as? String, "草稿 🌓\nSecond line\nThird line")
        XCTAssertEqual(editor.text, draft as? String)

        let menu = try XCTUnwrap(shell.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        let sidebar = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        sidebar.rootView.perform(.tool("settings"))
        await waitUntil { settings()?.rootView.page.overview == true && drawer.parent == nil }
        let reopened = try XCTUnwrap(settings()?.rootView)
        reopened.navigate("close")
        await waitUntil { settings() == nil && !menu.isHidden }
    }

    func testCameraAndPhotoLibraryProduceSupportedImageAttachments() async throws {
        let policy = ComposerAttachmentPolicy(accept: "image/png,image/jpeg", maxBytes: 1024 * 1024)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let captured = try await ComposerPickedFile.camera(image).payload(for: policy)
        XCTAssertEqual(captured.type, "image/jpeg")
        XCTAssertNotNil(UIImage(data: try XCTUnwrap(Data(base64Encoded: captured.base64))))

        let png = try XCTUnwrap(image.pngData())
        for type in [UTType.png, .tiff] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(try XCTUnwrap(type.preferredFilenameExtension))
            defer { try? FileManager.default.removeItem(at: url) }
            if type == .png {
                try png.write(to: url)
            } else {
                let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), nil)
                XCTAssertTrue(CGImageDestinationFinalize(destination))
            }
            let provider = NSItemProvider()
            provider.suggestedName = "Library"
            provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { callback in
                callback(url, false, nil)
                return nil
            }
            let picked = try await ComposerPickedFile.photo(provider).payload(for: policy)
            let bytes = try XCTUnwrap(Data(base64Encoded: picked.base64))
            if type == .png {
                XCTAssertEqual(picked.name, "Library.png")
                XCTAssertEqual(bytes, png)
            } else {
                XCTAssertEqual(picked.type, "image/jpeg")
                XCTAssertEqual(picked.name, "Library.jpg")
                XCTAssertNotNil(UIImage(data: bytes))
            }
        }
    }

    func testPackagedComposerEditsMarkedTextAndOpensTheAttachmentPicker() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        SettingsCloudFixture.removeLegacyScripts(from: web)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        let composer = controller.composer
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.newCloud, in: controller)
        await waitUntil { !composer.isHidden && composer.buttons["attach"]?.isHidden == false }
        let attach = try XCTUnwrap(composer.buttons["attach"])
        func select(_ title: String) throws {
            let actions = attach.menu?.children.compactMap { $0 as? UIAction }
            attach.sendAction(try XCTUnwrap(actions?.first { $0.title == title }))
        }
        func openMenu() async {
            attach.performPrimaryAction()
            await waitUntil { attach.isHeld }
            attach.contextMenuInteraction?.dismissMenu()
            await waitUntil { !attach.isHeld }
        }
        await openMenu()
        try select(String(localized: "Photo Library"))
        await waitUntil { controller.presentedViewController is PHPickerViewController }
        let photos = try XCTUnwrap(controller.presentedViewController as? PHPickerViewController)
        photos.delegate?.picker(photos, didFinishPicking: [])
        await waitUntil { controller.presentedViewController == nil }
        try select(String(localized: "Choose Files"))
        await waitUntil { controller.presentedViewController is UIDocumentPickerViewController }
        let picker = try XCTUnwrap(controller.presentedViewController as? UIDocumentPickerViewController)
        XCTAssertTrue(picker.allowsMultipleSelection)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }
        let urls = (0..<2).map { _ in FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png") }
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        for url in urls { try png.write(to: url) }
        func attachedImages(_ count: Int) async throws -> [[String: String]] {
            let until = ContinuousClock.now + .seconds(8)
            while ContinuousClock.now < until {
                let value = try await web.evaluateJavaScript("""
                    Array.from(document.querySelectorAll('.composer-image img'), img => ({name: img.alt, src: img.src}))
                    """)
                if let images = value as? [[String: String]], images.count == count { return images }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw CocoaError(.coderValueNotFound)
        }
        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: urls)
        let selected = try await attachedImages(2)
        XCTAssertEqual(selected, urls.map { ["name": $0.lastPathComponent, "src": "data:image/png;base64," + png.base64EncodedString()] })
        await waitUntil { controller.presentedViewController == nil }

        let editor = composer.editor
        func canTapAboveKeyboard(_ control: UIView) -> Bool {
            let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: controller.view)
            let keyboard = controller.view.keyboardLayoutGuide.layoutFrame
            return keyboard.height > 0 && !keyboard.contains(point)
                && controller.view.hitTest(point, with: nil)?.isDescendant(of: control) == true
        }
        let dismiss = try XCTUnwrap(composer.buttons["dismissKeyboard"])
        let send = try XCTUnwrap(composer.buttons["send"])
        XCTAssertTrue(editor.becomeFirstResponder())
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        await waitUntil { editor.markedTextRange != nil && composer.buttons["send"]?.isHidden == false }
        XCTAssertTrue(editor.isFirstResponder)
        editor.insertText("你")
        editor.unmarkText()
        editor.insertText("好 🌙\n这是第二行。")
        await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }
        let draft = "你好 🌙\n这是第二行。"
        XCTAssertEqual(editor.text, draft)
        dismiss.sendActions(for: .primaryActionTriggered)
        await waitUntil { !editor.isFirstResponder }
        let original = UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue)
        defer { scene.requestGeometryUpdate(.iOS(interfaceOrientations: original)) }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        await waitUntil { window.bounds.width > window.bounds.height }
        XCTAssertTrue(editor.becomeFirstResponder())
        await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }
        await waitUntil { composer.state?.text == draft }
        XCTAssertEqual(editor.text, draft)
        await openMenu()
        composer.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        editor.insertText(String(repeating: "\n长草稿", count: 20))
        await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }

        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }
        let other = NSMutableData()
        let tiff = try XCTUnwrap(CGImageDestinationCreateWithData(other, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(tiff, try XCTUnwrap(UIImage(data: image)?.cgImage), nil)
        XCTAssertTrue(CGImageDestinationFinalize(tiff))
        let provider = NSItemProvider()
        for (type, bytes) in [(UTType.tiff, other as Data), (.png, image)] {
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { reply in
                reply(bytes, nil)
                return nil
            }
        }
        provider.suggestedName = "sample.tiff"
        editor.paste(itemProviders: [provider])
        let pasted = try await attachedImages(3)
        XCTAssertEqual(pasted.last, ["name": "sample.png", "src": "data:image/png;base64," + image.base64EncodedString()])
        dismiss.sendActions(for: .primaryActionTriggered)
        await waitUntil { !editor.isFirstResponder }
    }

    func testPackagedAppearanceUpdatesNativeKeyboardWithoutLegacyNavigation() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        SettingsCloudFixture.removeLegacyScripts(from: web)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.tool("settings"), in: controller)
        let host = try XCTUnwrap(controller.children.compactMap { $0 as? UIHostingController<ConsoleSettingsScreen> }.first)
        let navigation = host.rootView
        navigation.navigate(try XCTUnwrap(navigation.navigation.sections.first { $0.id == "appearance" }).id)
        try await waitForPageCondition("document.querySelector('[role=group][aria-label=Theme] button')", in: web)
        for (label, style) in [("Dark", UIKeyboardAppearance.dark), ("Light", .light), ("System", .default)] {
            _ = try await web.callAsyncJavaScript("""
                const choices = document.querySelectorAll('[role=group][aria-label=Theme] button');
                Array.from(choices).find(b => b.textContent.trim() === label).click();
                """, arguments: ["label": label], in: nil, contentWorld: .page)
            let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                controller.composer.editor.keyboardAppearance == style
            }, object: nil)
            await fulfillment(of: [updated], timeout: 5)
        }
    }

    func testNativeDeviceActionsUseTheVisibleFormInThePackagedConsole() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        func screen() -> ConsoleSettingsScreen? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first
        }
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.tool("settings"), in: controller)
        await waitUntil { screen() != nil }
        // A hosted form can unmount directly, without dispatching a dialog close event.
        _ = try await web.evaluateJavaScript("""
            const overlay = document.createElement('dialog');
            document.body.append(overlay); overlay.showModal();
            """)
        await waitUntil { screen() == nil }
        _ = try await web.evaluateJavaScript("overlay.remove()")
        await waitUntil { screen()?.navigation.page == "overview" }
        let home = try XCTUnwrap(screen())
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "remote" }).id)
        await waitUntil { screen()?.devices?.rows.first?.title == "Office Mac" }
        let first = try XCTUnwrap(screen())
        let form = try XCTUnwrap(first.devices)
        first.performControl(try XCTUnwrap(form.add).id)
        first.navigate("back")
        first.performControl(try XCTUnwrap(form.rows.first?.controls.first).id)
        await waitUntil { screen() == nil }
        let adding = try await web.evaluateJavaScript("document.getElementById('add-device-dialog').open")
        XCTAssertEqual(adding as? Bool, true)
        _ = try await web.evaluateJavaScript("document.getElementById('add-device-dialog').close()")
        await waitUntil { screen()?.devices.map { $0.token != form.token } == true }
        let devices = try XCTUnwrap(screen())
        let row = try XCTUnwrap(devices.devices?.rows.first)
        let remove = try XCTUnwrap(row.controls.first)
        XCTAssertTrue(remove.danger)
        devices.performControl(remove.id)
        await waitUntil { screen() == nil }
        let confirming = try await web.evaluateJavaScript("""
            const dialog = document.getElementById('remove-device-dialog');
            dialog.open && dialog.textContent.includes('Office Mac')
            """)
        XCTAssertEqual(confirming as? Bool, true)
    }

    func testNativeMCPAndArchivedChatsUseThePackagedConsole() async throws {
        var opened: [URL] = []
        let controller = ConsoleController(websiteDataStore: .nonPersistent(), pageDefaults: pageDefaults,
                                           openExternalURL: { opened.append($0) })
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        let chat = controller.conversationView
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        func settings() -> ConsoleSettingsScreen? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first
        }
        try await waitForFrontend(web, at: Console.home)
        let menu = try XCTUnwrap(chat.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let sidebar = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first?.children
            .compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        sidebar.rootView.perform(.tool("settings"))
        await waitUntil { settings()?.page.overview == true }
        let home = try XCTUnwrap(settings())
        XCTAssertEqual(home.identity?.login, "Lin")
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "connectors" }).id)
        await waitUntil { settings()?.mcp?.form.rows.first?.title == "项目笔记" }
        let mcp = try XCTUnwrap(settings())
        XCTAssertFalse(mcp.page.showsWebContent)
        mcp.performControl(try XCTUnwrap(mcp.mcp?.form.rows.first?.controls.first).id)
        await waitUntil { settings()?.mcp?.form.rows.contains { $0.statuses.contains { $0.kind == .code } } == true }
        let active = try XCTUnwrap(settings())
        let waiting = try XCTUnwrap(active.mcp?.form.rows.first { $0.statuses.first?.kind == .code })
        XCTAssertEqual(waiting.statuses.first?.text, "SAMPLE-42")
        XCTAssertEqual(waiting.controls.map(\.kind), [.link, .button])
        XCTAssertTrue(chat.accessibilityElementsHidden)
        active.performControl(try XCTUnwrap(waiting.controls.first).id)
        await waitUntil { !opened.isEmpty }
        XCTAssertEqual(opened.map(\.absoluteString), ["https://provider.invalid/activate"])
        active.performControl(try XCTUnwrap(waiting.controls.last).id)
        await waitUntil { settings()?.mcp?.form.refresh.enabled == true }

        try XCTUnwrap(settings()).navigate("back")
        await waitUntil { settings()?.page.overview == true }
        let overview = try XCTUnwrap(settings())
        overview.navigate(try XCTUnwrap(overview.navigation.sections.first { $0.id == "data" }).id)
        await waitUntil { settings()?.page.section == "data" &&
            settings()?.page.showsWebContent == true && !chat.accessibilityElementsHidden }

        func expectWeb<T: Equatable>(_ expression: String, _ expected: T, line: UInt = #line) async throws {
            let deadline = ContinuousClock.now + .seconds(8)
            var actual: T?
            repeat {
                actual = try await web.evaluateJavaScript(expression) as? T
                if actual == expected { return }
                try await Task.sleep(for: .milliseconds(50))
            } while ContinuousClock.now < deadline
            XCTAssertEqual(actual, expected, expression, line: line)
        }
        func filter(_ query: String) async throws {
            _ = try await web.callAsyncJavaScript("""
                const input = document.querySelector('#archived-chats-filter');
                input.value = query;
                input.dispatchEvent(new Event('input', {bubbles: true}));
                """, arguments: ["query": query], in: nil, contentWorld: .page)
        }
        func click(_ label: String, in scope: String, line: UInt = #line) async throws {
            let clicked = try await web.callAsyncJavaScript("""
                const buttons = document.querySelectorAll(scope + ' button:enabled');
                const button = Array.from(buttons).find(b => b.textContent.trim() === label && b.getClientRects().length);
                if (!button) return false;
                button.click();
                return true;
                """, arguments: ["scope": scope, "label": label], in: nil, contentWorld: .page)
            XCTAssertEqual(clicked as? Bool, true, "Missing \(label) in \(scope)", line: line)
        }

        let sharing = "document.querySelector('[role=switch][aria-label=\"Help improve MoonBit 365\"]')"
        try await expectWeb("\(sharing)?.getAttribute('aria-checked')", "false")
        _ = try await web.evaluateJavaScript("\(sharing).click()")
        try await expectWeb("\(sharing)?.getAttribute('aria-checked') === 'true' && !\(sharing).disabled", true)
        let savedPreference = try await web.callAsyncJavaScript("""
            const response = await fetch('/v1/me/preferences');
            return (await response.json()).allow_content_improvement;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(savedPreference as? Bool, true)

        let titles = "Array.from(document.querySelectorAll('.archived-chat-title'), node => node.textContent.trim())"
        let actions = ".archived-chat-actions"
        let confirmation = "#delete-chat-dialog:modal"
        try await expectWeb("\(titles).sort()", ["SwiftUI 设置页", "周会记录", "周会记录"])
        try await filter("周会")
        try await expectWeb(titles, ["周会记录", "周会记录"])
        try await click("Restore", in: actions)
        try await expectWeb(titles, ["周会记录"])
        try await click("Delete", in: actions)
        try await expectWeb("document.querySelector('\(confirmation)')?.innerText.includes('周会记录')", true)
        try await click("Cancel", in: confirmation)
        try await expectWeb("!!document.querySelector('\(confirmation)')", false)
        try await expectWeb(titles, ["周会记录"])
        try await click("Delete", in: actions)
        try await expectWeb("!!document.querySelector('\(confirmation)')", true)
        try await click("Delete permanently", in: confirmation)
        try await expectWeb(titles, [String]())
        let remainingMeetings = try await web.callAsyncJavaScript("""
            const response = await fetch('/v1/sessions');
            const {sessions} = await response.json();
            return sessions.filter(chat => chat.title === '周会记录').map(chat => chat.archived);
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(remainingMeetings as? [Bool], [false], "One meeting was restored and the other was deleted")
        try await filter("")
        try await expectWeb(titles, ["SwiftUI 设置页"])
        _ = try await web.evaluateJavaScript("document.querySelector('button.archived-chat-open').click()")
        await waitUntil { settings() == nil && !chat.accessibilityElementsHidden }
        XCTAssertEqual(web.url?.lastPathComponent, "00000000-0000-4000-8000-000000000000")
    }

    func testSkillsToolbarHandsOffBetweenTheListDetailAndChat() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        let chat = controller.conversationView
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        try await waitForFrontend(web, at: Console.home)
        let menu = try XCTUnwrap(chat.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        let sidebar = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        sidebar.rootView.perform(.tool("skills"))
        func toolbar() -> UIHostingController<ConsoleSkillsBar>? {
            controller.children.compactMap { $0 as? UIHostingController<ConsoleSkillsBar> }.first
        }
        await waitUntil { toolbar()?.rootView.page.title == "Skills" && drawer.parent == nil }
        let bar = try XCTUnwrap(toolbar())
        bar.rootView.perform("installed")
        await waitUntil { bar.rootView.page.list?.tabs.contains { $0.id == "installed" && $0.selected && $0.count == 1 } == true }
        _ = try await web.evaluateJavaScript("document.querySelector('#skills-results button[aria-label=typst]').click()")
        await waitUntil { toolbar() != nil && toolbar()?.rootView.page.list == nil }
        try XCTUnwrap(toolbar()).rootView.perform("back")
        await waitUntil { toolbar()?.rootView.page.list != nil }
        try XCTUnwrap(toolbar()).rootView.perform("close")
        await waitUntil { toolbar() == nil && !menu.isHidden && !chat.accessibilityElementsHidden }
    }

    func testPackagedSignInSurvivesHandoffAndSignOutSurvivesRelaunch() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let controller = testConsole(store)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let url = try await waitForWelcome(controller)
        let session = #"{"token":"ts_test","user":{"user_id":"123","login":"Lin","avatar_url":""}}"#
        web.configuration.userContentController.addUserScript(SettingsCloudFixture.network())
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            const fetchFixture = window.fetch;
            window.fetch = async (input, options) => {
                if (new URL(new Request(input, options).url).pathname === '/v2/auth/logout') {
                    await new Promise(done => window.confirmLogout = done);
                }
                return fetchFixture(input, options);
            };
            const insert = new MutationObserver(() => {
                if (document.querySelector('script[src$="/assets/frontend.js"]')) {
                    window.accountAtStartup = localStorage.getItem('seekmoon.account.v1'); insert.disconnect();
                }
            });
            insert.observe(document, {childList:true, subtree:true});
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        try await controller.acceptSignIn(session)
        try await waitForFrontend(web, at: url)
        let stored = try await web.evaluateJavaScript("window.accountAtStartup")
        XCTAssertEqual(stored as? String, session)
        let page: [String: Any] = ["token": "ts_test", "session": "cached", "view": "minimal"]
        var write = page
        write["action"] = "write"
        write["page"] = ["etag": "before-logout"]
        let saved = try await controller.historyCache(write) as? [String: Any]
        XCTAssertEqual(saved?["kind"] as? String, "done")

        // A sign-in affordance elsewhere on the page must not retire this account.
        _ = try await web.evaluateJavaScript("""
            document.body.insertAdjacentHTML('afterbegin', '<div class="cloud-home"><div class="empty"><button data-console-action="sign-in">Sign in</button></div></div>');
            """)
        try await performDrawerAction(.tool("settings"), in: controller)
        let settings = try XCTUnwrap(controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first)
        settings.navigate(try XCTUnwrap(settings.navigation.sections.first { $0.id == "general" }).id)
        try await waitForPageCondition("[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Sign out' && b.offsetWidth)", in: web)
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        let clicked = try await web.evaluateJavaScript("""
            const signOut = [...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'Sign out' && b.offsetWidth);
            signOut?.click(); !!signOut
            """)
        XCTAssertEqual(clicked as? Bool, true)
        try await waitForPageCondition("typeof confirmLogout === 'function'", in: web)
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        let retained = try await controller.accountWeb.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')")
        XCTAssertEqual(retained as? String, session)
        _ = try await web.evaluateJavaScript("confirmLogout()")
        let signedOut = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controller.children.contains { $0 is UIHostingController<WelcomeScreen> }
        }, object: nil)
        await fulfillment(of: [signedOut], timeout: 10)
        try await waitForPageCondition("localStorage.getItem('seekmoon.account.v1') === null", in: controller.accountWeb)
        let reopened = testConsole(store)
        reopened.loadViewIfNeeded()
        try await waitForWelcome(reopened)
        try await reopened.acceptSignIn(session)
        var read = page
        read["action"] = "read"
        let cleared = try await reopened.historyCache(read) as? [String: Any]
        XCTAssertTrue(cleared?["page"] is NSNull)
    }

    func testPackagedAccountCheckRetriesAndOpensNativeDrawerWithoutLegacyNavigation() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: try XCTUnwrap(Console.origin.host), .path: "/", .name: "test-session", .value: "fixture", .secure: "TRUE"
        ]))
        await store.httpCookieStore.setCookie(cookie)
        let controller = testConsole(store)
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.composer.web)
        SettingsCloudFixture.removeLegacyScripts(from: web)
        web.configuration.userContentController.addUserScript(SettingsCloudFixture.network())
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            const network = window.fetch;
            window.reconnect = false;
            window.fetch = async (input, options) => {
                const path = new URL(new Request(input, options).url).pathname;
                if (path === '/v2/auth/me' && !reconnect) return new Response(null, {status:503});
                if (path === '/v2/auth/session') return Response.json({token:'ts_settings_fixture',user:{user_id:'123',login:'Lin',avatar_url:''}});
                return network(input, options);
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForFrontend(web, at: Console.home)
        let retry = "[...document.querySelectorAll('button')].find(b => b.textContent.trim().toLowerCase() === 'try again')"
        try await waitForPageCondition(retry, in: web)
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        _ = try await web.evaluateJavaScript("window.reconnect = true; (\(retry)).click()")
        try await performDrawerAction(.newCloud, in: controller)
        let chat = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !controller.composer.isHidden }, object: nil)
        await fulfillment(of: [chat], timeout: 8)
    }

    func testPackagedConsoleRestoresAndReloadsDeviceRoutes() async throws {
        try await assertRouteRestored("/device/d/chat/session/a%2Fb")
    }

    func testPackagedConsoleRestoresAndReloadsCloudRoutes() async throws {
        try await assertRouteRestored("/cloud/session/a%2Fb")
    }

    func testRetryLoadsSlowConversationSelectedInPage() async throws {
        try await assertNativeRetryLoadsConversation { controller, web, destination in
            _ = try await web.callAsyncJavaScript("""
                history.pushState(null, '', url);
                reportPage('loading', {inline: true});
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                """, arguments: ["url": destination.absoluteString], in: nil, contentWorld: .page)
            let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
            XCTAssertTrue(cover.isHidden)
        }
    }

    func testRetryLoadsFailedDestinationBeforeNavigationCommits() async throws {
        try await assertNativeRetryLoadsConversation { controller, web, destination in
            let error = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: destination])
            controller.webView(web, didFailProvisionalNavigation: nil, withError: error)
            XCTAssertEqual(web.url, Console.home)
        }
    }

    func testLatestLocalDocumentWinsWhenNavigationRequestsOverlap() async throws {
        let controller = testConsole()
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let missing = Console.home.appending(path: "session/deleted")
        controller.loadLocalHTML("<p>First document</p>", at: missing)
        controller.loadLocalHTML("<div id='app'><main>Latest document</main></div>", at: Console.home)

        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            web.url == Console.home && !web.isLoading
        }, object: nil)
        guard await XCTWaiter.fulfillment(of: [finished], timeout: 10) == .completed else {
            return XCTFail("The second local document did not finish navigating")
        }
        let text = try await web.evaluateJavaScript("document.querySelector('#app > main')?.textContent")
        XCTAssertEqual(text as? String, "Latest document")
    }

    func testUnavailableRestoredChatReturnsHomeAndExplicitMissingChatOffersRecovery() async throws {
        let dead = Console.home.appending(path: "session/deleted")
        pageDefaults.set(dead, forKey: "console.lastPage")
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        try await waitForWelcome(controller)
        func notice(unavailable: Bool) -> String {
            """
            \(pageFixtureHTML)
            <div class="app" \(unavailable ? "data-native-page='unavailable'" : "")><header class="topbar">Chat</header></div>
            <script>addEventListener('load', () => reportPage('\(unavailable ? "unavailable" : "ready")', {reason: 'Unavailable'}))</script>
            """
        }
        controller.loadLocalHTML(notice(unavailable: false), at: dead)
        let transient = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            web.url == dead && !web.isLoading && !controller.conversationView.accessibilityElementsHidden && cover.isHidden
        }, object: nil)
        await fulfillment(of: [transient], timeout: 10)
        XCTAssertEqual(pageDefaults.url(forKey: "console.lastPage"), dead)
        _ = try await web.evaluateJavaScript("reportPage('unavailable', {reason: 'Unavailable'})")
        try await waitForFrontend(web, at: Console.home)
        XCTAssertEqual(pageDefaults.url(forKey: "console.lastPage"), Console.home)

        controller.loadLocalHTML(notice(unavailable: true), at: dead)
        let status = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIStackView }.first)
        let recovery = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? UIStackView }.first)
        let reason = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? UILabel }.first)
        let offered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            web.url == dead && !web.isLoading && !cover.isHidden && !recovery.isHidden &&
                reason.text?.contains("Unavailable") == true
        }, object: nil)
        guard await XCTWaiter.fulfillment(of: [offered], timeout: 25) == .completed else {
            return XCTFail("The deleted conversation did not finish loading with its recovery actions")
        }

        // The homepage can still have a loading message in transit when WebKit commits the missing chat.
        _ = try await web.callAsyncJavaScript("""
            reportPage('loading', {href: previous, inline: false});
            """, arguments: ["previous": Console.home.absoluteString], in: nil, contentWorld: .page)
        let hiddenHeader = try await web.evaluateJavaScript("getComputedStyle(document.querySelector('.topbar')).visibility")
        XCTAssertEqual(hiddenHeader as? String, "hidden")
        XCTAssertEqual(pageDefaults.url(forKey: "console.lastPage"), Console.home)
        guard !cover.isHidden && !recovery.isHidden else {
            return XCTFail("A loading message from the previous page hid the recovery actions")
        }
        let home = try XCTUnwrap(recovery.arrangedSubviews.compactMap { $0 as? UIButton }.first {
            $0.title(for: .normal) == String(localized: "Open Cloud")
        })
        home.sendActions(for: .touchUpInside)
        try await waitForFrontend(web, at: Console.home)
    }

    private func assertNativeRetryLoadsConversation(
        _ begin: (ConsoleController, WKWebView, URL) async throws -> Void
    ) async throws {
        pageDefaults.set(Console.home, forKey: "console.lastPage")

        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        try await waitForWelcome(controller)
        controller.loadLocalHTML("""
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <div class="app sidebar-collapsed"><button class="sidebar-toggle" id="native-sidebar-toggle">Menu</button>
            \(sidebarFixtureHTML)
            <div class="content"><main><header class="topbar"></header><section id="transcript">Ready</section>
            <div class="composer" data-native-draft></div></main></div></div>
            """, at: Console.home)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            web.url == Console.home && !web.isLoading && !controller.conversationView.accessibilityElementsHidden && cover.isHidden
        }, object: nil)
        await fulfillment(of: [ready], timeout: 10)

        let destination = try XCTUnwrap(URL(string: "/cloud/session/a%2Fb", relativeTo: Console.origin)?.absoluteURL)
        try await begin(controller, web, destination)
        let status = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIStackView }.first)
        let recovery = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? UIStackView }.first)
        let offered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !cover.isHidden && !recovery.isHidden
        }, object: nil)
        await fulfillment(of: [offered], timeout: 20)
        let buttons = recovery.arrangedSubviews.compactMap { $0 as? UIButton }
        let retry = try XCTUnwrap(buttons.first { $0.title(for: .normal) == String(localized: "Retry") })
        retry.sendActions(for: .touchUpInside)
        try await waitForFrontend(web, at: destination)
    }

    private func assertRouteRestored(_ path: String) async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: try XCTUnwrap(Console.origin.host), .path: "/", .name: "route-test", .value: "1"
        ]))
        await store.httpCookieStore.setCookie(cookie)
        let defaults = pageDefaults
        let key = "console.lastPage"
        let start = Console.origin.appending(path: "cloud")
        defaults.set(start, forKey: key)

        let controller = testConsole(store)
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        try await waitForFrontend(web, at: start)
        let route = try XCTUnwrap(URL(string: path, relativeTo: Console.origin)?.absoluteURL)
        _ = try await web.callAsyncJavaScript("location.assign(path); return true", arguments: ["path": path], in: nil, contentWorld: .page)
        try await waitForFrontend(web, at: route)
        XCTAssertEqual(defaults.url(forKey: key), route)
        _ = try await web.evaluateJavaScript("window.beforeReload = true")
        web.reload()
        try await waitForFrontend(web, at: route)
        XCTAssertEqual(web.backForwardList.backItem?.url, start)
        web.goBack()
        try await waitForFrontend(web, at: start)
        web.goForward()
        try await waitForFrontend(web, at: route)

        let restored = testConsole(store)
        restored.loadViewIfNeeded()
        let reopened = try XCTUnwrap(restored.conversationView.subviews.compactMap { $0 as? WKWebView }.first)
        try await waitForFrontend(reopened, at: route)
        withExtendedLifetime((controller, restored)) {}
    }

    func testBrowserArchiveRendersAndLoadsLazyAssetsAtAnUnreachableOrigin() async throws {
        // Rebase only the archive's URL keys. The unmodified HTML, JavaScript and styles
        // cannot fall back to the hosted console if a packaged subresource is missing.
        let file = try XCTUnwrap(Bundle.main.url(forResource: "Console", withExtension: "webarchive"))
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        var archive = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        var resources = try XCTUnwrap(archive["WebSubresources"] as? [[String: Any]])
        let offline = URL(string: "https://seekmoon.invalid")!
        for index in resources.indices {
            let original = try XCTUnwrap(resources[index]["WebResourceURL"] as? String)
            XCTAssertTrue(original.hasPrefix(Console.origin.absoluteString + "/"))
            resources[index]["WebResourceURL"] = offline.absoluteString + original.dropFirst(Console.origin.absoluteString.count)
        }
        archive["WebSubresources"] = resources
        let data = try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        let url = offline.appending(path: "cloud")
        let entry = DocumentLoaded()
        web.navigationDelegate = entry
        web.load(data, mimeType: "application/x-webarchive", characterEncodingName: "utf-8", baseURL: url)
        await fulfillment(of: [entry.loaded], timeout: 30)
        try await ConsoleController.startFrontend(in: web, account: nil)
        try await waitForFrontend(web, at: url)
        let assetsLoaded = try await web.callAsyncJavaScript("""
            const viewer = await fetch('/assets/viz/index.html');
            const mermaid = await import('/assets/mermaid/mermaid.esm.min.mjs');
            return (await viewer.text()).includes('OpenSeek session viewer') && typeof mermaid.default.render === 'function';
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(assetsLoaded as? Bool, true)
    }

    private func waitForFrontend(_ web: WKWebView, at url: URL) async throws {
        let deadline = ContinuousClock.now + .seconds(25)
        while ContinuousClock.now < deadline {
            if !web.isLoading, web.url == url,
               (try? await web.evaluateJavaScript("!window.beforeReload && document.querySelector('#app')?.childElementCount > 0 && document.styleSheets.length > 0")) as? Bool == true {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let state = try? await web.evaluateJavaScript("[location.href, document.readyState, document.body?.innerText?.slice(0, 150), window.beforeReload ?? false]")
        XCTFail("Packaged frontend did not render at \(url): \(String(describing: state))")
    }

    func testAttachmentCameraPurposeIsInAppBundle() throws {
        let purpose = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String)
        XCTAssertFalse(purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testDistributionMetadataAndPrivacyManifestAreInAppBundle() throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.moonbit.moonbit365")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "MoonBit 365")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool, false)
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertFalse(version.contains("$("))
        XCTAssertFalse(build.contains("$("))
        let manifestURL = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: manifestData, format: nil) as? [String: Any])
        let collected = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let collectedTypes = Set(collected.compactMap { $0["NSPrivacyCollectedDataType"] as? String })
        XCTAssertTrue(collectedTypes.contains("NSPrivacyCollectedDataTypeEmailAddress"))
        XCTAssertTrue(collectedTypes.contains("NSPrivacyCollectedDataTypeUserID"))
        XCTAssertTrue(collectedTypes.contains("NSPrivacyCollectedDataTypeOtherUserContent"))
        XCTAssertTrue(collectedTypes.contains("NSPrivacyCollectedDataTypePhotosorVideos"))
        let accessed = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertTrue(accessed.contains { ($0["NSPrivacyAccessedAPIType"] as? String) == "NSPrivacyAccessedAPICategoryUserDefaults" })
    }

    func testConsoleBlobDownloadsSaveTheirBytesWithoutOverwritingAnEarlierExport() async throws {
        for key in ["UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace"] {
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: key) as? Bool, true)
        }
        let web = WKWebView()
        let loaded = DocumentLoaded()
        web.navigationDelegate = loaded
        web.loadHTMLString("<title>Console</title>", baseURL: Console.home)
        await fulfillment(of: [loaded.loaded], timeout: 10)

        let controller = ConsoleController()
        web.navigationDelegate = controller
        let name = UUID().uuidString
        let documents = URL.documentsDirectory
        let html = documents.appending(component: name + ".html")
        let binary = documents.appending(component: name + ".bin")
        let copy = documents.appending(component: name + " (2).html")
        let longPrefix = name.padding(toLength: 245, withPad: "x", startingAt: 0)
        let longFile = documents.appending(component: longPrefix + "文件.bin")
        let longCopy = documents.appending(component: longPrefix + " (2).bin")
        defer {
            for url in [html, binary, copy, longFile, longCopy] { try? FileManager.default.removeItem(at: url) }
        }
        let original = Data("previous export".utf8)
        try original.write(to: html)
        XCTAssertEqual(longFile.lastPathComponent.utf8.count, 255)
        try original.write(to: longFile)
        for (filename, type, bytes, destination) in [
            (html.lastPathComponent, "text/html;charset=utf-8", Data("<p>conversation</p>".utf8), copy),
            (binary.lastPathComponent, "application/octet-stream", Data([0, 255, 128]), binary),
            (longFile.lastPathComponent, "application/octet-stream", Data([1, 2, 3]), longCopy)
        ] {
            _ = try await web.callAsyncJavaScript("""
                const link = document.createElement('a');
                link.href = URL.createObjectURL(new Blob([new Uint8Array(bytes)], {type}));
                link.download = filename;
                link.click();
                setTimeout(() => URL.revokeObjectURL(link.href), 1000);
                """, arguments: ["filename": filename, "type": type, "bytes": Array(bytes)], in: nil, contentWorld: .page)
            let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                FileManager.default.fileExists(atPath: destination.path)
            }, object: nil)
            await fulfillment(of: [saved], timeout: 8)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
        XCTAssertEqual(try Data(contentsOf: html), original)
        XCTAssertEqual(try Data(contentsOf: longFile), original)
        XCTAssertEqual(web.url, Console.home)
        withExtendedLifetime(controller) {}
    }

    func testLoginReturnsThroughOneTimeLoopbackAndUsesTheSameVerifierForExchange() async throws {
        let flow = AccountFlow(scheme: "com.example.seekmoon.test")
        let listener = try CallbackListener(flow: flow)
        defer { listener.stop() }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.start(ready: { continuation.resume(returning: $0) }, failed: { continuation.resume(throwing: $0) })
        }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func get(_ path: String) async throws -> HTTPURLResponse {
            let (_, response) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            return try XCTUnwrap(response as? HTTPURLResponse)
        }
        let stray = try await get("/cb?state=other&code=unused")
        XCTAssertEqual(stray.statusCode, 404)
        let target = "/cb?state=\(flow.state)&code=test%2Bvalue%3D"
        let accepted = try await get(target)
        XCTAssertEqual(accepted.statusCode, 302)
        let url = try XCTUnwrap(accepted.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:)))
        let request = try flow.exchangeRequest(code: flow.code(from: url))
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body["code"], "test+value=")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://moonbit365.com/v2/auth/account/exchange")
        let verifier = try XCTUnwrap(body["code_verifier"])
        let start = flow.startURL(port: port)
        let query = try XCTUnwrap(URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "port" }?.value, String(port))
        let sent = try XCTUnwrap(query.first { $0.name == "code_challenge" }?.value)
        let standard = sent.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        XCTAssertEqual(Data(base64Encoded: standard), Data(SHA256.hash(data: Data(verifier.utf8))))
        XCTAssertFalse(start.absoluteString.contains(verifier))
        let repeated = try await get(target)
        XCTAssertEqual(repeated.statusCode, 404)
    }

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

    func testRemoteWorkspaceFiltersCanDistinguishComputersWithTheSameName() {
        let east = ConsoleWorkspaces.Device(id: "remote.a", name: "Mac", hostname: "east.local", online: true, projectNotice: nil)
        let west = ConsoleWorkspaces.Device(id: "remote.b", name: "Mac", hostname: "west.local", online: true, projectNotice: nil)
        let offline = ConsoleWorkspaces.Device(id: "remote.c", name: "Office", hostname: nil, online: false, projectNotice: nil)
        let remote = ConsoleWorkspaces(account: "123", devices: [east, west, offline], projects: [], loading: false, inWorkspace: false, error: nil)
        XCTAssertEqual(remote.displayName(for: east), "Mac · east.local")
        XCTAssertEqual(remote.displayName(for: west), "Mac · west.local")
        XCTAssertEqual(remote.displayName(for: offline), "Office")
    }

    private struct Snapshot<T: Decodable>: Decodable { let data: T }

    func testDrawerAndPanelActionsDecodeTheSharedFixture() throws {
        struct Fixture: Decodable {
            let sidebar: Snapshot<ConsoleCatalog>
            let skills: Snapshot<ConsoleSkillsBar.Page>
            let settingsNavigation: Snapshot<ConsoleSettingsNavigation>
            let settingsDevices: Snapshot<ConsoleSettingsDevices>
            let settingsMCP: Snapshot<ConsoleSettingsMCP>
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: shellFixture())
        let catalog = fixture.sidebar.data
        XCTAssertEqual(catalog.scope, "7")
        XCTAssertNotNil(catalog.action("settings"))
        XCTAssertNotNil(catalog.action("skills"))
        let tabs = try XCTUnwrap(fixture.skills.data.list).tabs
        XCTAssertEqual(tabs.first(where: \.selected)?.id, "discover")
        XCTAssertEqual(tabs.first { $0.id == "installed" }?.count, 1)
        XCTAssertTrue(Set(fixture.settingsNavigation.data.sections.map(\.id)).isSuperset(of: ["remote", "connectors"]))
        let device = try XCTUnwrap(fixture.settingsDevices.data.devices.first)
        XCTAssertEqual(device.remove?.id, "remove:" + device.id)
        let form = fixture.settingsMCP.data.form
        XCTAssertTrue(form.refresh.disabled)
        let row = try XCTUnwrap(form.rows.first)
        XCTAssertEqual(row.statuses.first?.kind, .code)
        XCTAssertEqual(row.controls.first { $0.id == "authorize" }?.kind, .link)
    }

    func testAppearanceComposerAndRegisteredFormDecodeTheSharedFixture() throws {
        struct Fixture: Decodable {
            let appearance: Snapshot<ConsoleNavigation.Appearance>
            let composer: Snapshot<ConsoleComposer.State>
            let hostedSurfaces: Snapshot<ConsoleHostedGlass.Placement>
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: shellFixture())
        XCTAssertEqual(fixture.appearance.data.mode, .dark)
        XCTAssertEqual(fixture.appearance.data.rgb, [25, 25, 25])
        XCTAssertEqual(fixture.composer.data.text, "你好")
        XCTAssertEqual(fixture.composer.data.actions.first { $0.id == "send" }?.intent, "send")
        let policy = try XCTUnwrap(fixture.composer.data.attachments)
        XCTAssertTrue(policy.types.contains(.pdf))
        XCTAssertGreaterThan(policy.maxBytes, 0)
        XCTAssertEqual(fixture.hostedSurfaces.data.transfer?.token, "transfer-1")
    }

    func testWorkspaceActionsFromSharedShellFixture() throws {
        struct Fixture: Decodable {
            let workspaces: Snapshot<ConsoleWorkspaces>
        }
        let remote = try JSONDecoder().decode(Fixture.self, from: shellFixture()).workspaces.data
        let project = try XCTUnwrap(remote.projects.first)
        XCTAssertEqual(remote.devices.first?.id, project.id.channel)
        XCTAssertEqual(remote.account, project.id.account)
        XCTAssertTrue(remote.offersRefresh && project.offersNewChat && project.offersMore)
        XCTAssertEqual(Set(project.chats.map(\.session)).count, project.chats.count)
        XCTAssertTrue(project.chats.allSatisfy(\.offersOpen))
    }

    func testEmptyWorkspacesCanPullToRefresh() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            window.fixtureDevices = [];
            const original = window.fetch;
            window.fetch = (input, options) => new URL(new Request(input).url).pathname === '/v2/devices'
                ? Promise.resolve(Response.json({devices: window.fixtureDevices})) : original(input, options);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        try await waitForFrontend(web, at: Console.home)
        let menu = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        drawer.showWorkspaces()
        let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<RemoteWorkspaces> }.first)
        let model = host.rootView.model
        await waitUntil { model.workspaces.account == "123" && !model.workspaces.loading }
        XCTAssertTrue(model.workspaces.devices.isEmpty)
        XCTAssertNil(model.workspaces.error)
        _ = try await web.evaluateJavaScript("""
            window.fixtureDevices = [{id: 'lab', name: 'Mac', hostname: 'east.local', online: false}]; void 0
            """)
        func refreshableScroll(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
            return view.subviews.lazy.compactMap { refreshableScroll(in: $0) }.first
        }
        let mounted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            refreshableScroll(in: host.view) != nil
        }, object: nil)
        await fulfillment(of: [mounted], timeout: 5)
        let scroll = try XCTUnwrap(refreshableScroll(in: host.view))
        XCTAssertTrue(scroll.alwaysBounceVertical)
        XCTAssertLessThan(scroll.contentSize.height, scroll.bounds.height)
        let control = try XCTUnwrap(scroll.refreshControl)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        await waitUntil { model.workspaces.devices.first?.hostname == "east.local" && !model.workspaces.loading }
        XCTAssertEqual(model.workspaces.devices.first?.id, "remote.lab")
    }

    func testNativeSidebarOpensEachAdvertisedImport() async throws {
        final class LegacyNavigation: NSObject, WKScriptMessageHandler {
            var events: [String] = []

            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                if let event = (message.body as? [String: Any])?["event"] as? String { events.append(event) }
            }
        }
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scripts = web.configuration.userContentController
        let legacy = LegacyNavigation()
        scripts.removeScriptMessageHandler(forName: "consoleNavigation", contentWorld: .defaultClient)
        scripts.add(legacy, contentWorld: .defaultClient, name: "consoleNavigation")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForFrontend(web, at: Console.home)
        let button = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        legacy.events.removeAll()
        for (action, dialog) in [("importGithub", "github-import-dialog"), ("importCloud", "session-import-dialog")] {
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !button.isHidden }, object: nil)
            await fulfillment(of: [available], timeout: 8)
            button.sendActions(for: .primaryActionTriggered)
            let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            let item = try XCTUnwrap(host.rootView.model.catalog.action(action))
            host.rootView.perform(.init(id: item.id))
            try await waitForPageCondition("document.getElementById('\(dialog)')?.open", in: web)
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in drawer.parent == nil }, object: nil)
            await fulfillment(of: [closed], timeout: 5)
            if action == "importCloud" {
                let close = "document.querySelector('dialog:modal button[aria-label=Close]')"
                try await waitForPageCondition("""
                    (() => {
                        const button = \(close);
                        if (!button) return false;
                        const r = button.getBoundingClientRect();
                        return button.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
                    })()
                    """, in: web)
                _ = try await web.evaluateJavaScript("\(close).click()")
                try await waitForPageCondition("!document.querySelector('dialog:modal')", in: web)
                continue
            }
            _ = try await web.evaluateJavaScript("document.getElementById('\(dialog)').close()")
        }
        XCTAssertEqual(legacy.events, [], "The negotiated shell must be the only presenter during imports")
    }

    func testZoomedNativeChatMenuAndJumpRespectTheTopPresentation() async throws {
        let url = try XCTUnwrap(Bundle(for: type(of: self)).url(forResource: "protocol", withExtension: "json"))
        let fixture = try String(contentsOf: url, encoding: .utf8)
        let controller = testConsole()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForWelcome(controller)
        let web = try XCTUnwrap(controller.composer.web)
        controller.loadLocalHTML("""
            <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=4">
            <section id="messages" style="height:180px;overflow:auto"><p style="height:2000px">History</p></section>
            <dialog id="exportDialog">Export conversation</dialog>
            <script>
            const f = \(fixture), id = f.conversation.documentId, names = ['page','chatHeader','transcript','presentation'];
            const post = m => webkit.messageHandlers.consoleMobileShellV2.postMessage({version:2,documentId:id,...m});
            const state = (domain,data) => post({type:'state',domain,data});
            let jumps = 0;
            window.consoleMobileShellV2 = {documentId:id, dispatch(command) {
                const {domain,action,data,requestId} = command;
                if (exportDialog.open || command.documentId !== id) return false;
                if (domain === 'chatHeader' && action === 'export' && data.token === 'menu') {
                    exportDialog.showModal(); state('presentation',{kind:'web',presentationId:'export-dialog'});
                } else if (domain === 'transcript' && action === 'jumpToLatest' && data.token === 'transcript') {
                    messages.scrollTop = messages.scrollHeight; jumps++;
                } else return false;
                post({type:'result',domain,requestId,status:'completed'});
                return true;
            }};
            function showConversation(presentationId) {
                state('presentation',{...f.conversation.data,presentationId});
                state('chatHeader',{...f.chatHeader.data,presentationId});
                state('transcript',{...f.jump.data,presentationId});
            }
            addEventListener('load', () => {
                document.documentElement.dataset.seekmoonMobileShell = names.join(' ');
                post({type:'hello',href:location.href,capabilities:names});
                state('page',{state:'chat',href:location.href});
                showConversation(f.conversation.data.presentationId);
            });
            </script>
            """, at: Console.home)
        let menu = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let jump = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "conversation.jumpLatest" })
        func reachable(_ button: UIButton) -> Bool {
            let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
            return window.hitTest(point, with: nil) === button
        }
        func until(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        await until { reachable(menu) && reachable(jump) }
        web.scrollView.setZoomScale(2, animated: false)
        XCTAssertGreaterThan(web.scrollView.zoomScale, 1)
        XCTAssertTrue(reachable(menu))
        let export = try XCTUnwrap(menu.menu?.children.compactMap { $0 as? UIAction }.first { $0.identifier.rawValue == "export" })
        menu.sendAction(export)
        try await waitForPageCondition("exportDialog.open", in: web)
        await until { !reachable(jump) && !reachable(menu) }
        jump.sendActions(for: .primaryActionTriggered)
        _ = try await web.evaluateJavaScript("exportDialog.close(); showConversation('restored-conversation'); true")
        await until { reachable(jump) && reachable(menu) }
        jump.sendActions(for: .primaryActionTriggered)
        try await waitForPageCondition("jumps === 1 && messages.scrollTop >= messages.scrollHeight - messages.clientHeight - 1", in: web)
    }

    func testSidebarTracksTheDragCapsItsWidthAfterRotationAndKeepsTheDraft() async throws {
        let web = WKWebView()
        let loaded = DocumentLoaded()
        web.navigationDelegate = loaded
        web.loadHTMLString("<textarea id='task'></textarea>", baseURL: Console.home)
        await fulfillment(of: [loaded.loaded], timeout: 10)
        _ = try await web.evaluateJavaScript("document.querySelector('#task').value = 'Unsent draft'")

        let remote = ConsoleWorkspaces(account: "123", devices: [], projects: [], loading: false, inWorkspace: false, error: nil)
        let catalog = ConsoleCatalog(tools: [], canCreate: true, canImport: true,
                                     canRetry: false, notice: nil, account: "123", identity: .init(login: "", avatar: nil))
        let closed = expectation(description: "Sidebar closed")
        let model = NavigationModel(catalog, cloudChats: [], workspaces: remote, workspaceAction: { _ in }, openCloudChat: { _ in }, refreshDevices: { _ in })
        let drawer = SidebarDrawer(model: model, conversation: web, perform: { _ in }) { closed.fulfill() }
        drawer.view.frame = CGRect(x: 0, y: 0, width: 400, height: 874)
        drawer.view.layoutIfNeeded()
        let surface = try XCTUnwrap(drawer.view.subviews.first { $0.accessibilityIdentifier == "navigation.surface" })
        let closeButton = try XCTUnwrap(drawer.view.subviews.first { $0.accessibilityIdentifier == "navigation.close" })
        drawer.track(openingDistance: 60)
        XCTAssertEqual(surface.frame.maxX, 60, accuracy: 0.01)
        if #available(iOS 26.0, *) {
            XCTAssertTrue((surface as? UIVisualEffectView)?.effect is UIGlassEffect)
        }
        XCTAssertEqual(web.transform.tx, 60, accuracy: 0.01)
        drawer.settle(open: true, animated: false)
        XCTAssertEqual(surface.frame.maxX, 308, accuracy: 0.01)
        XCTAssertEqual(closeButton.frame.minX, surface.frame.maxX, accuracy: 0.01)
        XCTAssertEqual(closeButton.frame.maxX, drawer.view.bounds.maxX, accuracy: 0.01)
        drawer.showWorkspaces()
        let browser = try XCTUnwrap(drawer.children.last as? UIHostingController<RemoteWorkspaces>)
        XCTAssertEqual(browser.view.frame, drawer.view.bounds)
        XCTAssertTrue(surface.isHidden)
        XCTAssertTrue(closeButton.isHidden)
        drawer.view.frame.size = CGSize(width: 874, height: 400)
        drawer.view.setNeedsLayout()
        drawer.view.layoutIfNeeded()
        XCTAssertEqual(surface.frame.maxX, 360, accuracy: 0.01)
        XCTAssertEqual(browser.view.frame, drawer.view.bounds)
        browser.rootView.showSidebar()
        XCTAssertNil(browser.parent)
        XCTAssertFalse(surface.isHidden)
        XCTAssertFalse(closeButton.isHidden)
        drawer.settle(open: false, animated: false)
        await fulfillment(of: [closed], timeout: 2)
        XCTAssertEqual(web.transform, .identity)
        let draft = try await web.evaluateJavaScript("document.querySelector('#task').value")
        XCTAssertEqual(draft as? String, "Unsent draft")
    }

    func testOfflineDeviceOffersCloudWithoutTreatingRetryAsSignIn() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller, deviceOnline: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForFrontend(web, at: Console.home)
        let device = Console.origin.appending(path: "device/settings-mac/chat")
        _ = try await web.evaluateJavaScript("location.assign('\(device.absoluteString)')")
        try await waitForFrontend(web, at: device)
        try await waitForPageCondition("document.body.innerText.includes('Office Mac is offline')", in: web)
        _ = try await web.evaluateJavaScript("[...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'Refresh').click()")
        try await waitForPageCondition("document.body.innerText.includes('Office Mac is offline')", in: web)
        XCTAssertFalse(controller.conversationView.accessibilityElementsHidden)
        _ = try await web.evaluateJavaScript("document.querySelector('a[href=\"/cloud\"]').click()")
        try await waitForFrontend(web, at: Console.home)
    }

    private func waitForPageCondition(_ expression: String, in web: WKWebView, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if (try? await web.evaluateJavaScript("Boolean(\(expression))")) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out waiting for \(expression)", line: line)
    }

    func testSlowCloudSendShowsOneBubbleAndRestoresDraftOnRejection() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        SettingsCloudFixture.removeLegacyScripts(from: web)
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            const fixtureFetch = window.fetch;
            window.creations = 0;
            window.fetch = async (url, options) => {
                const request = new Request(url, options);
                if (new URL(request.url).pathname === '/v1/sessions' && request.method === 'POST') {
                    ++window.creations;
                    await new Promise(resolve => window.rejectCreation = resolve);
                    return Response.json({}, {status: 503});
                }
                return fixtureFetch(url, options);
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.newCloud, in: controller)
        let composer = controller.composer
        let send = try XCTUnwrap(composer.buttons["send"])
        func waitUntil(_ condition: @escaping () -> Bool) async {
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)], timeout: 8)
        }
        await waitUntil { !composer.isHidden && composer.editor.isEditable }
        XCTAssertTrue(composer.editor.becomeFirstResponder())
        let editor = composer.editor
        editor.insertText("你好，")
        editor.setMarkedText("shijie", selectedRange: NSRange(location: 6, length: 0))
        await waitUntil { composer.state?.text == "你好，shijie" && !send.isHidden && send.isEnabled }
        // Deliver the tap before UITextView's final change notification.
        editor.delegate = nil
        editor.insertText("世界")
        editor.unmarkText()
        editor.delegate = composer
        send.sendActions(for: .primaryActionTriggered)
        send.sendActions(for: .primaryActionTriggered)
        await waitUntil { !send.isEnabled && !composer.editor.isFirstResponder }
        func bubbleCount() async throws -> Int {
            try await web.evaluateJavaScript("Array.from(document.querySelectorAll('#transcript .msg.user')).filter(row => row.textContent.includes('你好，世界')).length") as? Int ?? -1
        }
        let pending = try await bubbleCount()
        XCTAssertEqual(pending, 1)
        let attempts = try await web.evaluateJavaScript("window.creations")
        XCTAssertEqual(attempts as? Int, 1)
        _ = try await web.evaluateJavaScript("window.rejectCreation()")
        await waitUntil { !send.isHidden && send.isEnabled && composer.editor.text == "你好，世界" }
        let rejected = try await bubbleCount()
        XCTAssertEqual(rejected, 0)
    }

    func testIPhoneHidesClientInstallPromotionsAndPreservesFileDownloads() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        let controller = testConsole()
        let navigation = ConsoleNavigation()
        navigation.attach(to: controller, web: web)
        let document = DocumentLoaded()
        web.navigationDelegate = document
        web.loadHTMLString("""
            <aside><div class="sidebar-footer"><button id="sidebar-menu-download">下载客户端</button></div></aside>
            <section class="cloud-home-downloads">Download apps</section>
            <a download="chat.html" href="blob:fixture">Export chat</a>
            """, baseURL: Console.home)
        await fulfillment(of: [document.loaded], timeout: 10)
        let visible = try await web.evaluateJavaScript("""
            ['#sidebar-menu-download', '.cloud-home-downloads', 'a[download]'].map(s =>
                getComputedStyle(document.querySelector(s)).display !== 'none')
            """)
        XCTAssertEqual(visible as? [Bool], [false, false, true])
        withExtendedLifetime(controller) {}
    }

    func testOnlyAConsolePageReceivesTheAccountInWebKit() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        let payload = #"{"token":"ts_fixture","user":{"user_id":"42","login":"O'Brien","avatar_url":""}}"#
        let account = try Account.serialized(from: Data(payload.utf8))
        for (url, allowed) in [(Console.home, true), (Console.origin.appending(path: "other"), false), (URL(string: "https://example.invalid/cloud")!, false)] {
            let document = DocumentLoaded(); web.navigationDelegate = document
            _ = web.loadHTMLString("<title>Fixture</title>", baseURL: url)
            await fulfillment(of: [document.loaded], timeout: 10)
            _ = try await web.evaluateJavaScript("localStorage.clear()")
            if allowed {
                try await ConsoleController.installAccount(account, in: web)
                let stored = try await web.evaluateJavaScript("JSON.parse(localStorage.getItem('seekmoon.account.v1')).user.login")
                XCTAssertEqual(stored as? String, "O'Brien")
            } else {
                do { try await ConsoleController.installAccount(account, in: web); XCTFail("Account written outside console") } catch {}
                let empty = try await web.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1') === null")
                XCTAssertEqual(empty as? Bool, true)
            }
        }
        XCTAssertThrowsError(try Account.serialized(from: Data(payload.replacingOccurrences(of: "ts_fixture", with: "invalid").utf8)))
    }
}

private final class DocumentLoaded: NSObject, WKNavigationDelegate {
    let loaded = XCTestExpectation(description: "WebKit finished loading the test page")
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded.fulfill() }
}
