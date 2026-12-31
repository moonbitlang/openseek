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
    const documentId = crypto.randomUUID();
    window.consoleMobileShellV2 = {documentId};
    const post = message => webkit.messageHandlers.consoleMobileShellV2.postMessage({version: 2, documentId, ...message});
    post({type: 'hello', href: location.href, capabilities: ['page']});
    function reportPage(state, fields = {}) {
        post({type: 'state', domain: 'page', data: {href: location.href, state, ...fields}});
    }
    </script>
    """

@MainActor final class MoonBit365Tests: XCTestCase {
    private lazy var pageDefaults: UserDefaults = {
        let name = "MoonBit365Tests.routes." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }()

    private func testConsole(_ store: WKWebsiteDataStore? = nil) -> ConsoleController {
        ConsoleController(websiteDataStore: store ?? .nonPersistent(), pageDefaults: pageDefaults)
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
        let result = await XCTWaiter.fulfillment(of: [ready], timeout: WebKitTimeout.launch)
        return try XCTUnwrap(result == .completed ? account.url : nil,
            "Timed out waiting for the welcome screen (attached: \(hasWelcomeScreen()), account URL present: \(account.url != nil), " +
            "account loading: \(account.isLoading), conversation hidden: \(chat.accessibilityElementsHidden), cover hidden: \(cover.isHidden))",
            file: file, line: line)
    }

    private func performDrawerAction(_ action: ConsoleCatalog.Action, in controller: ConsoleController) async throws {
        let button = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        try await waitUntil { !button.isHidden }
        button.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        host.rootView.perform(action)
        try await waitUntil { drawer.parent == nil }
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
        try check("openSettings", .sidebar(.init(id: settings.id), account: sidebar.account, scope: sidebar.scope))
        let skills = try state("skills", ConsoleSkillsBar.Page.self)
        let tab = try XCTUnwrap(skills.list?.tabs.first { !$0.selected })
        try check("selectTab", .control(.skills, token: skills.token, id: tab.id))
        let content = try state("skillsContent", ConsoleToolPage.self)
        try check("searchSkills", .edit(.skillsContent, token: content.token, id: XCTUnwrap(content.items.first?.id), value: "typst"))
        for domain in ["schedules", "settingsGeneral", "settingsData", "settingsEngine", "recovery", "transfers", "apiSetup", "deviceDialogs", "projectPicker"] {
            XCTAssertFalse(try state(domain, ConsoleToolPage.self).items.isEmpty)
        }
        let nav = try state("settingsNavigation", ConsoleSettingsNavigation.self)
        let remote = try XCTUnwrap(nav.sections.first { $0.id == "remote" })
        try check("openDevices", .control(.settingsNavigation, token: nav.token, id: remote.id))
        let appearance = try state("settingsAppearance", ConsoleSettingsAppearance.self)
        let dark = try XCTUnwrap(appearance.groups.first?.rows.first?.options.first { !$0.selected })
        try check("chooseDark", .control(.settingsAppearance, token: appearance.token, id: dark.id))
        let devices = try state("settingsDevices", ConsoleSettingsDevices.self)
        let remove = try XCTUnwrap(devices.devices.first?.remove)
        try check("removeDevice", .control(.settingsDevices, token: devices.token, id: remove.id))
        let mcp = try state("settingsMCP", ConsoleSettingsMCP.self)
        let link = try XCTUnwrap(mcp.form.rows.first?.controls.first { $0.kind == .link })
        try check("authorize", .control(.settingsMCP, token: mcp.token, id: link.id))
        let questions = try state("questions", ConsoleQuestions.self)
        try check("answer", .edit(.questions, token: questions.token, id: "answer", value: "Hello"))
        let notifications = try state("notifications", ConsoleNotifications.Panel.self)
        try check("dismissToast", .control(.notifications, token: notifications.token, id: XCTUnwrap(notifications.items.first?.dismiss?.id)))
        let menu = try state("contextMenu", ConsoleContextMenu.self)
        try check("openLink", .control(.contextMenu, token: menu.token, id: XCTUnwrap(menu.items.first?.id)))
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
        let panel = try state("composerControls", ComposerControls.self)
        XCTAssertEqual(panel.editorToken, editor.token)
        let option = try XCTUnwrap(panel.items.first?.options?.first)
        try check("control", .composer(.control(option.id, snapshot: panel.token, draft), token: editor.token))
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
        try await waitForPageCondition("window.consoleMobileShellV2", in: web, timeout: WebKitTimeout.launch)

        for (name, invalid) in try XCTUnwrap(messages["invalidHelloCapabilities"]) {
            let shell = ConsoleMobileShell(offering: ["page", "account", "cloudHistory", "sidebar"])
            let ready = expectation(description: name)
            var malformed = hello
            malformed["capabilities"] = invalid
            shell.receive(malformed, in: web, didNegotiate: { XCTFail(name); ready.fulfill() }, deliver: { _, _, _ in })
            shell.receive(hello, in: web, didNegotiate: { ready.fulfill() }, deliver: { _, _, _ in })
            try await requireFulfillment(ready, timeout: 5)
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
        try await waitForPageCondition("window.consoleMobileShellV2", in: web, timeout: WebKitTimeout.launch)
        let shell = ConsoleMobileShell(offering: ["page", "account", "cloudHistory"])
        let ready = expectation(description: "negotiated document")
        func receive(_ message: ConsoleMobileShell.Message) {
            shell.receive(message, in: web, didNegotiate: { ready.fulfill() },
                          deliver: { _, _, _ in XCTFail("Unexpected state or event") })
        }
        receive(hello)
        try await requireFulfillment(ready, timeout: 5)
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
        try await requireFulfillment(connected, timeout: 5)
        let expired = expectation(description: "lost result")
        silent.send(.open(chat), web: web) { outcomes.append($0); expired.fulfill() }
        try await requireFulfillment(expired, timeout: 5)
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
            <script>
            const f = \(fixture);
            const post = m => webkit.messageHandlers.consoleMobileShellV2.postMessage(m);
            const catalog = account => post({...f.sidebar, data:{...f.sidebar.data, account}});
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
                post({...f.hello, capabilities:[...f.hello.capabilities, 'sidebar', 'workspaces', 'presentation']});
                post(f.page);
                post(f.conversation);
                post(f.history);
                catalog(f.account.data.id);
                post(f.account);
                post({...f.page,data:{href:location.href,state:'chat'}});
            });
            </script>
            """
        controller.loadLocalHTML(html, at: Console.home)
        func openDrawer() throws -> (SidebarDrawer, NavigationModel) {
            menu.sendActions(for: .primaryActionTriggered)
            let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            return (drawer, host.rootView.model)
        }
        try await waitUntil(timeout: WebKitTimeout.launch) { !menu.isHidden && cover.isHidden }
        var ids: [String] = []
        for index in [1, 0] {
            let (drawer, model) = try openDrawer()
            XCTAssertEqual(model.cloudChats.map(\.title), ["Review", "Review"])
            XCTAssertEqual(model.cloudChats.map(\.independent), [true, false])
            XCTAssertEqual(model.cloudChats.last?.projectId, "p")
            XCTAssertEqual(model.cloudChats.last?.projectName, "Core")
            let id = try XCTUnwrap(model.cloudChats.indices.contains(index) ? model.cloudChats[index].id : nil)
            ids.append(id.session)
            model.openCloudChat(id)
            try await waitUntil(timeout: 10) { drawer.parent == nil }
        }
        let opened = try await web.evaluateJavaScript("opened")
        XCTAssertEqual(opened as? [String], ids)
        XCTAssertNotEqual(ids.first, ids.last)
        let (drawerA, modelA) = try openDrawer()
        let oldChat = try XCTUnwrap(modelA.cloudChats.first)
        _ = try await web.evaluateJavaScript("""
            catalog('account-b');
            post({...f.account,data:{...f.account.data,id:'account-b'}});
            post(f.history);
            true;
            """)
        try await waitUntil(timeout: 10) { drawerA.parent == nil }
        let (drawerB, modelB) = try openDrawer()
        XCTAssertEqual(modelB.catalog.account, "account-b")
        XCTAssertTrue(modelB.cloudChats.isEmpty)
        modelA.openCloudChat(oldChat.id)
        _ = try await web.evaluateJavaScript("post(f.crashed); post(f.account); post(f.history); catalog('account-a'); true")
        try await waitUntil(timeout: 10) { drawerB.parent == nil && menu.isHidden }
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
        try await waitUntil(timeout: 10) { !web.isLoading && cover.isHidden }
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
        try await waitUntil(timeout: WebKitTimeout.launch) {
            !web.isLoading && !controller.conversationView.accessibilityElementsHidden && !cover.isHidden
        }
        XCTAssertTrue(rabbit.isHidden, "A later page load must not replay the launch mark")
        let stored = try await web.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')")
        XCTAssertEqual(stored as? String, "fixture")
        _ = try await web.evaluateJavaScript("""
            document.querySelector('#app').innerHTML = '<section id="transcript">Conversation</section>';
            reportPage('loading', {inline: false});
            """)
        XCTAssertFalse(cover.isHidden, "The presence of transcript markup must not release the native cover")
        _ = try await web.evaluateJavaScript("reportPage('chat')")
        try await waitUntil(timeout: 10) { cover.isHidden }
        XCTAssertNil(cover.subviews.first { $0.accessibilityIdentifier == "console.previousScreen" })
        _ = try await web.evaluateJavaScript("reportPage('loading', {inline: false})")
        try await waitUntil(timeout: 5) { !cover.isHidden }
        _ = try await web.evaluateJavaScript("reportPage('ready')")
        try await waitUntil(timeout: 5) { cover.isHidden }
    }

    func testPackagedChatReleasesCoverAfterTwoFailedStatePosts() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            (() => {
                const handler = Object.getPrototypeOf(window.webkit.messageHandlers.consoleMobileShellV2);
                const post = handler.postMessage;
                window.lostPageStates = 0;
                handler.postMessage = function(message) {
                    if (message?.domain === 'page' && message.data?.state === 'chat' && lostPageStates < 2) {
                        lostPageStates++;
                        throw Error('lost chat state');
                    }
                    return post.call(this, message);
                };
            })()
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        try await waitForFrontend(web, at: Console.home)
        try await waitUntil {
            cover.isHidden
        }
        let lost = try await web.evaluateJavaScript("lostPageStates") as? Int
        XCTAssertEqual(lost, 2)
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
            try await waitUntil {
                !controller.composer.isHidden && cover.isHidden
            }
        }
        try await waitForFrontend(web, at: Console.home)
        try await openChat()
        let url = try XCTUnwrap(web.url)
        _ = try await web.evaluateJavaScript("""
            window.dispatchEvent(new ErrorEvent('error', {error: new Error('Fixture render failure')}));
            """)
        let status = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIStackView }.first)
        let recovery = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? UIStackView }.first)
        try await waitUntil {
            controller.composer.isHidden && !cover.isHidden && !recovery.isHidden
        }
        let retry = try XCTUnwrap(recovery.arrangedSubviews.compactMap { $0 as? UIButton }.first {
            $0.title(for: .normal) == String(localized: "Retry")
        })
        retry.sendActions(for: .touchUpInside)
        try await waitForFrontend(web, at: url)
        try await openChat()
    }

    private func toolForm(in controller: ConsoleController) -> ConsoleToolForm? {
        controller.children.compactMap { ($0 as? UIHostingController<ConsoleToolScreen>)?.rootView.content }.first
    }

    func testPackagedShellRetriesHelloAndRevealsWebOnlyAfterNegotiationFails() async throws {
        for failures in [1, 2] {
            let controller = testConsole()
            let web = try SettingsCloudFixture.install(in: controller)
            web.configuration.userContentController.addUserScript(WKUserScript(source: """
                (() => {
                    const handler = Object.getPrototypeOf(window.webkit.messageHandlers.consoleMobileShellV2);
                    const post = handler.postMessage;
                    window.hellos = [];
                    handler.postMessage = function(message) {
                        if (message?.type === 'hello' && hellos.push(message.documentId) <= \(failures)) {
                            throw Error('lost hello');
                        }
                        return post.call(this, message);
                    };
                })()
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = controller
            window.isHidden = false
            defer { window.isHidden = true }
            let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
            try await waitForFrontend(web, at: Console.home)
            try await waitUntil(timeout: 16) {
                cover.isHidden
            }
            let ids = try await web.evaluateJavaScript("hellos") as? [String]
            XCTAssertEqual(ids?.count, 2)
            XCTAssertEqual(ids?.first, ids?.last)
            let active = try await web.evaluateJavaScript("!!window.consoleMobileShellV2") as? Bool
            XCTAssertEqual(active, failures == 1)
        }
    }

    func testPackagedComposerAndNativeImport() async throws {
        try await checkPackagedEditing(partial: false)
    }

    func testPackagedComposerAndImportWithoutPageOrHostedGlass() async throws {
        try await checkPackagedEditing(partial: true)
    }

    private func checkPackagedEditing(partial: Bool) async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        if partial {
            web.configuration.userContentController.addUserScript(WKUserScript(source: """
                const host = window.seekMoonMobileShellHost;
                host.capabilities = host.capabilities.filter(name => !['page', 'hostedSurfaces', 'transfers'].includes(name));
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        try await waitForFrontend(web, at: Console.home)
        let capabilities = try await web.evaluateJavaScript("consoleMobileShellV2.capabilities") as? [String]
        XCTAssertEqual(capabilities?.contains("page"), !partial)
        XCTAssertEqual(capabilities?.contains("hostedSurfaces"), !partial)
        let cover = try XCTUnwrap(controller.view.subviews.first { $0.accessibilityIdentifier == "console.loading" })
        let composer = controller.composer
        try await waitUntil { cover.isHidden }
        try await performDrawerAction(.newCloud, in: controller)
        try await waitUntil { !composer.isHidden && composer.editor.isEditable }
        let draft = "你好 🌙"
        XCTAssertTrue(composer.editor.becomeFirstResponder())
        composer.editor.insertText(draft)
        try await waitUntil { composer.state?.text == draft }
        composer.editor.resignFirstResponder()
        try await performDrawerAction(.importCloud, in: controller)
        try await waitUntil { composer.isHidden }
        if partial {
            try await waitForPageCondition("document.querySelector('#session-import-dialog:modal')", in: web)
            _ = try await web.evaluateJavaScript("""
                const link = document.querySelector('dialog:modal input:not([type=file]), dialog:modal textarea');
                link.focus();
                link.value = 'https://moonbit365.com/share/test';
                link.dispatchEvent(new Event('input', {bubbles: true}));
                """)
            try await waitForPageCondition("document.activeElement === link && link.value.endsWith('/share/test')", in: web)
            _ = try await web.evaluateJavaScript("document.querySelector('dialog:modal button[aria-label=Close]').click()")
        } else {
            try await waitUntil { self.toolForm(in: controller) != nil }
            let form = try XCTUnwrap(toolForm(in: controller))
            let field = try XCTUnwrap(form.page.items.first { $0.kind == .field }?.id)
            form.edit(field, "https://moonbit365.com/share/test")
            try await waitUntil {
                self.toolForm(in: controller)?.page.items.contains { $0.id == "import" && $0.enabled == true } == true
            }
            try XCTUnwrap(toolForm(in: controller)).perform("close")
        }
        try await waitUntil { !composer.isHidden && composer.editor.text == draft }
        XCTAssertTrue(composer.editor.becomeFirstResponder())
        composer.editor.insertText("!")
        try await waitUntil { composer.state?.text == draft + "!" }
    }

    func testPasteAndDocumentAcceptTheByteLimitAndRejectOneByteOver() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data("Hi".utf8)
        try data.write(to: url)
        for source in [ComposerPickedFile.paste(data, name: "note", type: .plainText), .document(url)] {
            let file = try await source.payload(for: .init(accept: "text/plain", maxBytes: data.count))
            XCTAssertEqual(file.base64, "SGk=")
            do {
                _ = try await source.payload(for: .init(accept: "text/plain", maxBytes: data.count - 1))
                XCTFail("Oversized attachment accepted")
            } catch let error as CocoaError {
                XCTAssertEqual(error.code, .fileReadTooLarge)
            }
        }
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
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        let composer = controller.composer
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.newCloud, in: controller)
        try await waitUntil { !composer.isHidden && composer.buttons["attach"]?.isHidden == false }
        let attach = try XCTUnwrap(composer.buttons["attach"])
        func select(_ title: String) throws {
            let actions = attach.menu?.children.compactMap { $0 as? UIAction }
            attach.sendAction(try XCTUnwrap(actions?.first { $0.title == title }))
        }
        func openMenu() async throws {
            attach.performPrimaryAction()
            try await waitUntil { attach.isHeld }
            attach.contextMenuInteraction?.dismissMenu()
            try await waitUntil { !attach.isHeld }
        }
        try await openMenu()
        try select(String(localized: "Photo Library"))
        try await waitUntil { controller.presentedViewController is PHPickerViewController }
        let photos = try XCTUnwrap(controller.presentedViewController as? PHPickerViewController)
        photos.delegate?.picker(photos, didFinishPicking: [])
        try await waitUntil { controller.presentedViewController == nil }
        try select(String(localized: "Choose Files"))
        try await waitUntil { controller.presentedViewController is UIDocumentPickerViewController }
        let picker = try XCTUnwrap(controller.presentedViewController as? UIDocumentPickerViewController)
        XCTAssertTrue(picker.allowsMultipleSelection)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }
        let urls = (0..<2).map { _ in FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png") }
        defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
        for url in urls { try png.write(to: url) }
        func attachments(_ count: Int, line: UInt = #line) async throws -> [ComposerControls.Item] {
            func current() -> [ComposerControls.Item]? {
                let items = composer.controls?.items.filter { $0.id.hasPrefix("attachment:") }
                return items?.count == count ? items : nil
            }
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in current() != nil }, object: nil)
            _ = await XCTWaiter.fulfillment(of: [ready], timeout: 8)
            return try XCTUnwrap(current(), "Expected \(count) attachments", line: line)
        }
        picker.delegate?.documentPicker?(picker, didPickDocumentsAt: urls)
        let selected = try await attachments(2)
        XCTAssertEqual(selected.map(\.title), urls.map(\.lastPathComponent))
        try await waitUntil { controller.presentedViewController == nil }

        // Send stays disabled until every file is confirmed. Each confirmation replaces the panel token.
        for file in selected {
            let panel = try XCTUnwrap(composer.controls)
            let item = try XCTUnwrap(panel.items.first { $0.id == file.id })
            let confirm = try XCTUnwrap(item.actions?.first { $0.id == file.id + ":upload" && $0.enabled })
            composer.activateControl(confirm.id, snapshot: panel.token)
            try await waitUntil { composer.controls?.items.contains { $0.id == file.id && $0.kind == .chip } == true }
        }

        let editor = composer.editor
        func canTapAboveKeyboard(_ control: UIView) -> Bool {
            let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: controller.view)
            let keyboard = controller.view.keyboardLayoutGuide.layoutFrame
            return keyboard.height > 0 && !keyboard.contains(point)
                && controller.view.hitTest(point, with: nil)?.isDescendant(of: control) == true
        }
        let dismiss = try XCTUnwrap(composer.buttons["dismissKeyboard"])
        let send = try XCTUnwrap(composer.buttons["send"])
        func dismissKeyboard() async -> Bool {
            dismiss.sendActions(for: .primaryActionTriggered)
            // Resigning is usually synchronous. Don't depend on another predicate
            // callback while the simulator is busy tearing down the input view.
            if editor.isFirstResponder {
                let resigned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    !editor.isFirstResponder
                }, object: nil)
                _ = await XCTWaiter.fulfillment(of: [resigned], timeout: 30)
            }
            return !editor.isFirstResponder
        }
        XCTAssertTrue(editor.becomeFirstResponder())
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        try await waitUntil { editor.markedTextRange != nil && composer.buttons["send"]?.isHidden == false }
        XCTAssertTrue(editor.isFirstResponder)
        editor.insertText("你")
        editor.unmarkText()
        editor.insertText("好 🌙\n这是第二行。")
        try await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }
        let draft = "你好 🌙\n这是第二行。"
        XCTAssertEqual(editor.text, draft)
        guard await dismissKeyboard() else { return XCTFail("Keyboard dismissal left the editor focused after text input") }
        let original = UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue)
        defer { scene.requestGeometryUpdate(.iOS(interfaceOrientations: original)) }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        try await waitUntil { window.bounds.width > window.bounds.height }
        XCTAssertTrue(editor.becomeFirstResponder())
        try await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }
        try await waitUntil { composer.state?.text == draft }
        XCTAssertEqual(editor.text, draft)
        try await openMenu()
        composer.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        editor.insertText(String(repeating: "\n长草稿", count: 20))
        try await waitUntil { canTapAboveKeyboard(dismiss) && canTapAboveKeyboard(send) }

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
        let pasted = try await attachments(3)
        XCTAssertEqual(pasted.last?.title, "sample.png")
        let panel = try XCTUnwrap(composer.controls)
        let cancel = try XCTUnwrap(pasted.last?.actions?.first { $0.id.hasSuffix(":cancel") && $0.enabled })
        let currentText = editor.text
        composer.activateControl(cancel.id, snapshot: panel.token)
        let remaining = try await attachments(2)
        XCTAssertEqual(remaining.map(\.title), selected.map(\.title))
        XCTAssertEqual(editor.text, currentText)
        guard await dismissKeyboard() else { return XCTFail("Keyboard dismissal left the editor focused after attachment removal") }
    }

    func testPackagedAppearanceUpdatesNativeKeyboard() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previous = scene.keyWindow
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.tool("settings"), in: controller)
        func screen() -> ConsoleSettingsScreen? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first
        }
        func choices() -> [ConsoleSettingsAppearance.Option] {
            guard case .appearance(let form) = screen()?.nativeForm else { return [] }
            return form.groups.flatMap(\.rows).first { $0.id == "theme" }?.options ?? []
        }
        let home = try XCTUnwrap(screen())
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "appearance" }).id)
        try await waitUntil { !choices().isEmpty }
        XCTAssertFalse(try XCTUnwrap(screen()).showsWebContent)
        for (label, style) in [("Dark", UIKeyboardAppearance.dark), ("Light", .light), ("System", .default)] {
            let option = try XCTUnwrap(choices().first { $0.label == label })
            try XCTUnwrap(screen()).performControl(option.id)
            try await waitUntil(timeout: 5) {
                controller.composer.editor.keyboardAppearance == style &&
                    choices().first(where: \.selected)?.id == option.id
            }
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
        try await waitForFrontend(web, at: Console.home)
        try await performDrawerAction(.tool("settings"), in: controller)
        try await waitUntil { screen() != nil }
        // A hosted form can unmount directly, without dispatching a dialog close event.
        _ = try await web.evaluateJavaScript("""
            const overlay = document.createElement('dialog');
            document.body.append(overlay); overlay.showModal();
            """)
        try await waitUntil { screen() == nil }
        _ = try await web.evaluateJavaScript("overlay.remove()")
        try await waitUntil { screen()?.navigation.page == "overview" }
        let home = try XCTUnwrap(screen())
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "remote" }).id)
        try await waitUntil { screen()?.devices?.rows.first?.title == "Office Mac" }
        let first = try XCTUnwrap(screen())
        let form = try XCTUnwrap(first.devices)
        first.performControl(try XCTUnwrap(form.add).id)
        first.navigate("back")
        first.performControl(try XCTUnwrap(form.rows.first?.controls.first).id)
        try await waitUntil { screen() == nil }
        try await waitUntil { self.toolForm(in: controller)?.page.items.first?.close != nil }
        let adding = try XCTUnwrap(toolForm(in: controller))
        XCTAssertFalse(adding.page.items.contains { $0.danger == true })
        adding.perform("close")
        try await waitUntil { screen()?.devices.map { $0.token != form.token } == true }
        let devices = try XCTUnwrap(screen())
        let row = try XCTUnwrap(devices.devices?.rows.first)
        let remove = try XCTUnwrap(row.controls.first)
        XCTAssertTrue(remove.danger)
        devices.performControl(remove.id)
        try await waitUntil { screen() == nil }
        try await waitUntil { self.toolForm(in: controller)?.page.items.contains { $0.title == "Office Mac" } == true }
        let removing = try XCTUnwrap(toolForm(in: controller))
        XCTAssertTrue(removing.page.items.contains { $0.id == "remove" && $0.danger == true })
        removing.perform("close")
        try await waitUntil { screen()?.devices?.rows.first?.title == "Office Mac" }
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
        func settings() -> ConsoleSettingsScreen? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first
        }
        try await waitForFrontend(web, at: Console.home)
        let menu = try XCTUnwrap(chat.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        try await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let sidebar = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first?.children
            .compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        sidebar.rootView.perform(.tool("settings"))
        try await waitUntil { settings()?.navigation.page == "overview" }
        let home = try XCTUnwrap(settings())
        XCTAssertEqual(home.identity?.login, "Lin")
        home.navigate(try XCTUnwrap(home.navigation.sections.first { $0.id == "connectors" }).id)
        try await waitUntil { settings()?.mcp?.form.rows.first?.title == "项目笔记" }
        let mcp = try XCTUnwrap(settings())
        XCTAssertFalse(mcp.showsWebContent)
        mcp.performControl(try XCTUnwrap(mcp.mcp?.form.rows.first?.controls.first).id)
        try await waitUntil { settings()?.mcp?.form.rows.contains { $0.statuses.contains { $0.kind == .code } } == true }
        let active = try XCTUnwrap(settings())
        let waiting = try XCTUnwrap(active.mcp?.form.rows.first { $0.statuses.first?.kind == .code })
        XCTAssertEqual(waiting.statuses.first?.text, "SAMPLE-42")
        XCTAssertEqual(waiting.controls.map(\.kind), [.link, .button])
        XCTAssertTrue(chat.accessibilityElementsHidden)
        active.performControl(try XCTUnwrap(waiting.controls.first).id)
        try await waitUntil { !opened.isEmpty }
        XCTAssertEqual(opened.map(\.absoluteString), ["https://provider.invalid/activate"])
        active.performControl(try XCTUnwrap(waiting.controls.last).id)
        try await waitUntil { settings()?.mcp?.form.refresh.enabled == true }

        try XCTUnwrap(settings()).navigate("back")
        try await waitUntil { settings()?.navigation.page == "overview" }
        let overview = try XCTUnwrap(settings())
        overview.navigate(try XCTUnwrap(overview.navigation.sections.first { $0.id == "data" }).id)
        func dataForm() -> ConsoleToolForm? {
            guard case .tool(.settingsData, let form) = settings()?.nativeForm else { return nil }
            return form
        }
        func archive() -> ConsoleSettings.Archive? { dataForm()?.page.items.last?.archive }
        func rows() -> [ConsoleSettings.Archive.Group.Chat] { archive()?.groups.flatMap(\.rows) ?? [] }
        func sharing() -> ConsoleToolPage.Item? { dataForm()?.page.items.first { $0.id == "sharing" } }
        try await waitUntil { archive() != nil && chat.accessibilityElementsHidden && sharing()?.on == false }
        try XCTUnwrap(dataForm()).perform("sharing")
        try await waitUntil { sharing()?.on == true && sharing()?.enabled == true }
        let savedPreference = try await web.callAsyncJavaScript("""
            const response = await fetch('/v1/me/preferences');
            return (await response.json()).allow_content_improvement;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(savedPreference as? Bool, true)

        try await waitUntil { rows().map(\.title).sorted() == ["SwiftUI 设置页", "周会记录", "周会记录"] }
        let filter = try XCTUnwrap(archive()?.filter?.id)
        let search = try XCTUnwrap(dataForm())
        search.edit(filter, "周")
        search.edit(filter, "周会记录")
        search.edit(filter, "周会")
        try await waitUntil { archive()?.filter?.value == "周会" && rows().map(\.title) == ["周会记录", "周会记录"] }
        func act(_ title: String) throws {
            try XCTUnwrap(dataForm()).perform(XCTUnwrap(rows().first?.actions.first { $0.label == title }).id)
        }
        try act("Restore")
        try await waitUntil { rows().count == 1 && rows().first?.title == "周会记录" }
        try act("Delete")
        try await waitUntil { archive()?.confirmation?.message.contains("周会记录") == true }
        let stale = try XCTUnwrap(dataForm())
        let confirm = try XCTUnwrap(archive()?.confirmation?.confirm.id)
        stale.perform(try XCTUnwrap(archive()?.confirmation?.cancel.id))
        try await waitUntil { archive()?.confirmation == nil && rows().count == 1 }
        stale.perform(confirm)
        try act("Delete")
        try await waitUntil { archive()?.confirmation?.confirm.enabled == true }
        try XCTUnwrap(dataForm()).perform(confirm)
        try await waitUntil { archive()?.confirmation == nil && archive()?.empty != nil && rows().isEmpty }
        let remainingMeetings = try await web.callAsyncJavaScript("""
            const response = await fetch('/v1/sessions');
            const {sessions} = await response.json();
            return sessions.filter(chat => chat.title === '周会记录').map(chat => chat.archived);
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(remainingMeetings as? [Bool], [false], "One meeting was restored and the other was deleted")
        try XCTUnwrap(dataForm()).edit(filter, "")
        try await waitUntil { rows().map(\.title) == ["SwiftUI 设置页"] }
        try XCTUnwrap(dataForm()).perform(XCTUnwrap(rows().first?.open?.id))
        try await waitUntil { settings() == nil && !chat.accessibilityElementsHidden }
        XCTAssertEqual(web.url?.lastPathComponent, "00000000-0000-4000-8000-000000000000")
    }

    func testSkillDocumentKeepsCodeLiteralAndOnlyOpensWebLinks() throws {
        let document = ConsoleSkillDocument(markdown: """
        [Guide](https://example.org/guide) [Local](file:///tmp/example) [App](custom://launch)

        ```
        [Example](https://example.org)
        ```
        """)
        let links = document.blocks.flatMap { $0.text.runs.compactMap(\.link) }
        XCTAssertEqual(links.map(\.absoluteString), ["https://example.org/guide"])
        let code = try XCTUnwrap(document.blocks.last)
        XCTAssertTrue(String(code.text.characters).contains("[Example](https://example.org)"))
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
        try await waitForFrontend(web, at: Console.home)
        let menu = try XCTUnwrap(chat.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        try await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        let sidebar = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
        sidebar.rootView.perform(.tool("skills"))
        func toolbar() -> UIHostingController<ConsoleSkillsBar>? {
            controller.children.compactMap { $0 as? UIHostingController<ConsoleSkillsBar> }.first
        }
        try await waitUntil { toolbar()?.rootView.page.title == "Skills" && drawer.parent == nil }
        let bar = try XCTUnwrap(toolbar())
        bar.rootView.perform("installed")
        try await waitUntil { bar.rootView.page.list?.tabs.contains { $0.id == "installed" && $0.selected && $0.count == 1 } == true }
        func installed() -> ConsoleToolPage.Item? {
            toolbar()?.rootView.content?.page.items.first { $0.kind == .button && $0.title == "typst" }
        }
        try await waitUntil { installed() != nil && chat.accessibilityElementsHidden }
        let list = try XCTUnwrap(toolbar()?.rootView.content)
        list.edit("query", "nothing-in-library")
        try await waitUntil { installed() == nil }
        try XCTUnwrap(toolbar()?.rootView.content).edit("query", "typ")
        try await waitUntil { installed() != nil }
        try XCTUnwrap(toolbar()?.rootView.content).perform(XCTUnwrap(installed()?.id))
        try await waitUntil { toolbar() != nil && toolbar()?.rootView.page.list == nil }
        try XCTUnwrap(toolbar()).rootView.perform("back")
        try await waitUntil { toolbar()?.rootView.page.list != nil }
        try XCTUnwrap(toolbar()).rootView.perform("close")
        try await waitUntil { toolbar() == nil && !menu.isHidden && !chat.accessibilityElementsHidden }
    }

    func testPackagedSignInSurvivesHandoffAndSignOutSurvivesRelaunch() async throws {
        try await checkPackagedSignOut(nativePage: true)
    }

    func testPackagedSignOutWithoutNativePageClearsSavedAccountAndHistory() async throws {
        try await checkPackagedSignOut(nativePage: false)
    }

    func testPackagedSignOutSurvivesLostAccountEvents() async throws {
        try await checkPackagedSignOut(nativePage: true, dropSignOut: true)
    }

    func testPackagedSignOutSurvivesLostAccountEventsWithoutNativePage() async throws {
        try await checkPackagedSignOut(nativePage: false, dropSignOut: true)
    }

    private func checkPackagedSignOut(nativePage: Bool, dropSignOut: Bool = false) async throws {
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
        if !nativePage {
            web.configuration.userContentController.addUserScript(WKUserScript(source: """
                const host = window.seekMoonMobileShellHost;
                host.capabilities = host.capabilities.filter(name => name !== 'page');
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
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
        func general() -> ConsoleToolForm? {
            let screen = controller.children.compactMap { ($0 as? UIHostingController<ConsoleSettingsScreen>)?.rootView }.first
            guard case .tool(.settingsGeneral, let form) = screen?.nativeForm else { return nil }
            return form
        }
        try await waitUntil {
            general()?.page.items.contains { $0.id == "signOut" && $0.enabled == true } == true
        }
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        try XCTUnwrap(general()).perform("signOut")
        try await waitForPageCondition("typeof confirmLogout === 'function'", in: web)
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        let retained = try await controller.accountWeb.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')")
        XCTAssertEqual(retained as? String, session)
        if dropSignOut {
            _ = try await web.evaluateJavaScript("""
                const handler = Object.getPrototypeOf(window.webkit.messageHandlers.consoleMobileShellV2);
                const post = handler.postMessage;
                handler.postMessage = function(message) {
                    if (message?.domain === 'account' && message.data?.event === 'signedOut') {
                        window.droppedSignOut = true;
                        throw new Error('Sign-out delivery failed');
                    }
                    return post.call(this, message);
                };
                true
                """)
        }
        _ = try await web.evaluateJavaScript("confirmLogout()")
        try await waitForPageCondition("localStorage.getItem('seekmoon.account.v1') === null", in: web)
        if dropSignOut {
            let dropped = try await web.evaluateJavaScript("window.droppedSignOut")
            XCTAssertEqual(dropped as? Bool, true)
        }
        try await waitForPageCondition("localStorage.getItem('seekmoon.account.v1') === null", in: controller.accountWeb)
        if nativePage {
            try await waitForWelcome(controller)
        } else {
            XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        }
        _ = try await web.evaluateJavaScript("window.beforeReload = true")
        web.reload()
        try await waitForFrontend(web, at: url)
        let empty = try await web.evaluateJavaScript("window.accountAtStartup === null")
        XCTAssertEqual(empty as? Bool, true)
        let reopened = testConsole(store)
        reopened.loadViewIfNeeded()
        try await waitForWelcome(reopened)
        try await reopened.acceptSignIn(session)
        var read = page
        read["action"] = "read"
        let cleared = try await reopened.historyCache(read) as? [String: Any]
        XCTAssertTrue(cleared?["page"] is NSNull)
    }

    func testPackagedAccountCheckRetriesAndOpensNativeDrawer() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: try XCTUnwrap(Console.origin.host), .path: "/", .name: "test-session", .value: "fixture", .secure: "TRUE"
        ]))
        await store.httpCookieStore.setCookie(cookie)
        let controller = testConsole(store)
        controller.loadViewIfNeeded()
        let web = try XCTUnwrap(controller.composer.web)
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
        let retry = try await recoveryForm("retry", in: controller)
        XCTAssertFalse(controller.children.contains { $0 is UIHostingController<WelcomeScreen> })
        _ = try await web.evaluateJavaScript("window.reconnect = true")
        retry.perform("retry")
        try await performDrawerAction(.newCloud, in: controller)
        try await waitUntil { !controller.composer.isHidden }
    }

    func testPackagedConsoleRestoresAndReloadsDeviceRoutes() async throws {
        try await assertRouteRestored("/device/d/chat/session/a%2Fb")
    }

    func testPackagedConsoleRestoresAndReloadsCloudRoutes() async throws {
        try await assertRouteRestored("/cloud/session/a%2Fb")
    }

    func testRetryLoadsSlowConversationSelectedInPage() async throws {
        // A pending JavaScript dialog stalls the renderer without blocking UIKit.
        final class PausedScript: NSObject, WKUIDelegate {
            var resume: (() -> Void)?
            func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                         initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
                resume = completionHandler
            }
        }
        let script = PausedScript()
        try await assertNativeRetryLoadsConversation(afterRetry: {
            XCTAssertNotNil(script.resume)
            script.resume?()
        }) { controller, web, destination in
            web.uiDelegate = script
            _ = try await web.callAsyncJavaScript("""
                history.pushState(null, '', url);
                reportPage('loading', {inline: true});
                await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                setTimeout(() => alert('pause'), 0);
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

    func testOverlappingConsoleLinksOnlyCommitTheLatestRoute() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        try await waitForFrontend(web, at: Console.home)
        let first = Console.home.appending(path: "session/00000000-0000-4000-8000-000000000000")
        let second = Console.home.appending(path: "session/00000000-0000-4000-8000-000000000001")
        controller.openConsoleLink(first)
        controller.openConsoleLink(second)
        try await waitForFrontend(web, at: second)
        XCTAssertEqual(web.backForwardList.backItem?.url, Console.home)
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
        guard await XCTWaiter.fulfillment(of: [finished], timeout: WebKitTimeout.launch) == .completed else {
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
        try await waitUntil(timeout: WebKitTimeout.launch) {
            web.url == dead && !web.isLoading && !controller.conversationView.accessibilityElementsHidden && cover.isHidden
        }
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
        afterRetry: () -> Void = {},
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
            \(pageFixtureHTML)
            <section id="transcript">Ready</section>
            <script>addEventListener('load', () => reportPage('chat'))</script>
            """, at: Console.home)
        try await waitUntil(timeout: WebKitTimeout.launch) {
            web.url == Console.home && !web.isLoading && !controller.conversationView.accessibilityElementsHidden && cover.isHidden
        }

        let destination = try XCTUnwrap(URL(string: "/cloud/session/a%2Fb", relativeTo: Console.origin)?.absoluteURL)
        try await begin(controller, web, destination)
        let status = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIStackView }.first)
        let recovery = try XCTUnwrap(status.arrangedSubviews.compactMap { $0 as? UIStackView }.first)
        try await waitUntil(timeout: 20) {
            !cover.isHidden && !recovery.isHidden
        }
        let buttons = recovery.arrangedSubviews.compactMap { $0 as? UIButton }
        let retry = try XCTUnwrap(buttons.first { $0.title(for: .normal) == String(localized: "Retry") })
        retry.sendActions(for: .touchUpInside)
        afterRetry()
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
        let bytes = try ConsoleController.readBrowserArchive()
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
        try await requireFulfillment(entry.loaded, timeout: WebKitTimeout.launch)
        try await ConsoleController.startFrontend(in: web, account: nil)
        try await waitForFrontend(web, at: url)
        let assetsLoaded = try await web.callAsyncJavaScript("""
            const viewer = await fetch('/assets/viz/index.html');
            const mermaid = await import('/assets/mermaid/mermaid.esm.min.mjs');
            return (await viewer.text()).includes('OpenSeek session viewer') && typeof mermaid.default.render === 'function';
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(assetsLoaded as? Bool, true)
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
        try await requireFulfillment(loaded.loaded, timeout: WebKitTimeout.launch)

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
            try await waitUntil {
                FileManager.default.fileExists(atPath: destination.path)
            }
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

    func testDrawerAndPanelActionsDecodeTheSharedFixture() throws {
        struct Fixture: Decodable {
            let loadingDocumentToolbar: Snapshot<ConsoleDocument>
            let documentToolbar: Snapshot<ConsoleDocument>
            let sidebar: Snapshot<ConsoleCatalog>
            let skills: Snapshot<ConsoleSkillsBar.Page>
            let settingsNavigation: Snapshot<ConsoleSettingsNavigation>
            let settingsDevices: Snapshot<ConsoleSettingsDevices>
            let settingsMCP: Snapshot<ConsoleSettingsMCP>
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: shellFixture())
        let catalog = fixture.sidebar.data
        let loading = fixture.loadingDocumentToolbar.data
        XCTAssertNil(loading.tools)
        XCTAssertTrue(loading.header.close.enabled)
        let ready = fixture.documentToolbar.data
        XCTAssertEqual(loading.header.file, ready.header.file)
        let toolbar = try XCTUnwrap(ready.tools)
        XCTAssertEqual(try XCTUnwrap(toolbar.zoom).zoom, 60)
        XCTAssertTrue(try XCTUnwrap(toolbar.paging).previous.disabled)
        let noticeJSON = Data("""
            {"token":"t-notice","file":"file:///archive.bin","version":"notice:binary:archive.bin","title":"archive.bin",
             "close":{"id":"close","label":"Close","enabled":true,"kind":"button"},
             "paging":null,"search":null,"extra":[{"id":"ignoreComments","label":"Ignore comments","enabled":true,"kind":"button","selected":true}],"warning":null}
            """.utf8)
        let noticeDoc = try JSONDecoder().decode(ConsoleDocument.self, from: noticeJSON)
        XCTAssertNotNil(noticeDoc.tools)
        XCTAssertNil(noticeDoc.tools?.zoom)
        XCTAssertEqual(noticeDoc.tools?.extra.first?.isSelected, true)
        let search = MobileCommand.edit(.documentToolbar, token: ready.header.token, id: try XCTUnwrap(toolbar.search).id, value: "Second").wire
        XCTAssertEqual(search.domain, "documentToolbar")
        XCTAssertEqual(search.action, "query")
        XCTAssertEqual(search.data["value"] as? String, "Second")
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
        XCTAssertTrue(policy.acceptsAny)
        XCTAssertEqual(policy.types, [.item])
        XCTAssertGreaterThan(policy.maxBytes, 0)
        XCTAssertEqual(fixture.hostedSurfaces.data.transfer?.token, "transfer-1")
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
        try await waitUntil { !menu.isHidden }
        menu.sendActions(for: .primaryActionTriggered)
        let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
        drawer.showWorkspaces()
        let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<RemoteWorkspaces> }.first)
        let model = host.rootView.model
        try await waitUntil { model.workspaces.account == "123" && !model.workspaces.loading }
        XCTAssertTrue(model.workspaces.devices.isEmpty)
        XCTAssertNil(model.workspaces.error)
        _ = try await web.evaluateJavaScript("""
            window.fixtureDevices = [{id: 'lab', name: 'Mac', hostname: 'east.local', online: false}]; void 0
            """)
        func refreshableScroll(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
            return view.subviews.lazy.compactMap { refreshableScroll(in: $0) }.first
        }
        try await waitUntil(timeout: 5) {
            refreshableScroll(in: host.view) != nil
        }
        let scroll = try XCTUnwrap(refreshableScroll(in: host.view))
        XCTAssertTrue(scroll.alwaysBounceVertical)
        XCTAssertLessThan(scroll.contentSize.height, scroll.bounds.height)
        let control = try XCTUnwrap(scroll.refreshControl)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await waitUntil { model.workspaces.devices.first?.hostname == "east.local" && !model.workspaces.loading }
        XCTAssertEqual(model.workspaces.devices.first?.id, "remote.lab")
    }

    func testNativeSidebarOpensEachAdvertisedImport() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitForFrontend(web, at: Console.home)
        let button = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleMenuButton }.first)
        let edge = try XCTUnwrap(controller.view.gestureRecognizers?.compactMap { $0 as? UIScreenEdgePanGestureRecognizer }.first)
        for (action, control) in [("importGithub", "refresh"), ("importCloud", "file")] {
            try await waitUntil { !button.isHidden && edge.isEnabled }
            button.sendActions(for: .primaryActionTriggered)
            let drawer = try XCTUnwrap(controller.children.compactMap { $0 as? SidebarDrawer }.first)
            let host = try XCTUnwrap(drawer.children.compactMap { $0 as? UIHostingController<ConsoleNavigator> }.first)
            let item = try XCTUnwrap(host.rootView.model.catalog.action(action))
            host.rootView.perform(.init(id: item.id))
            try await waitUntil(timeout: 5) {
                drawer.parent == nil && button.isHidden && !edge.isEnabled && self.toolForm(in: controller) != nil
            }
            let form = try XCTUnwrap(toolForm(in: controller))
            XCTAssertTrue(form.page.items.contains { $0.id == control })
            if action == "importGithub" {
                try await checkGitHubAuthorization(in: controller)
            }
            let current = try XCTUnwrap(toolForm(in: controller))
            current.perform(try XCTUnwrap(current.page.items.first?.close?.id))
        }
    }

    private func checkGitHubAuthorization(in controller: ConsoleController) async throws {
        func access() -> ConsoleToolPage.GitHubAccess? { toolForm(in: controller)?.page.githubAccess }
        try await waitUntil { access()?.connect?.enabled == true }
        try XCTUnwrap(toolForm(in: controller)).perform(XCTUnwrap(access()?.connect?.id))
        try await waitUntil { access()?.authorization?.url != nil }
        let pending = try XCTUnwrap(access()?.authorization)
        XCTAssertEqual(pending.row.statuses.first { $0.kind == .code }?.text, "SAMPLE-42")
        XCTAssertTrue(pending.row.controls.contains { $0.kind == .link && $0.enabled })
        XCTAssertEqual(pending.url?.absoluteString, "https://provider.invalid/activate")
        XCTAssertEqual(access()?.links.compactMap { $0.linkURL?.host }, ["github.com"])
        let cancel = try XCTUnwrap(pending.row.controls.first { $0.kind == .button && $0.enabled })
        try XCTUnwrap(toolForm(in: controller)).perform(cancel.id)
        try await waitUntil { access()?.authorization == nil && access()?.connect?.enabled == true }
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
            const f = \(fixture), id = f.conversation.documentId;
            const names = ['page','chatHeader','transcript','presentation','documentToolbar','composer'];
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
                post({type:'hello',href:location.href,capabilities:names});
                state('page',{state:'chat',href:location.href});
                showConversation(f.conversation.data.presentationId);
            });
            </script>
            """, at: Console.home)
        let actions = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleChatActionsButton }.first)
        let jump = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "conversation.jumpLatest" })
        func reachable(_ button: UIButton) -> Bool {
            let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
            return window.hitTest(point, with: nil) === button
        }
        try await waitUntil(timeout: WebKitTimeout.launch) { reachable(actions) && reachable(jump) }
        let originalActions = actions.frame
        let bar = controller.documentBar
        _ = try await web.evaluateJavaScript("post(f.loadingDocumentToolbar); true")
        try await waitUntil { !bar.isHidden && !reachable(actions) }
        XCTAssertFalse(web.allowsBackForwardNavigationGestures)
        _ = try await web.evaluateJavaScript("post(f.composer); true")
        try await waitUntil { controller.composer.state != nil }
        XCTAssertTrue(controller.composer.isHidden)
        _ = try await web.evaluateJavaScript("post(f.documentToolbar); true")
        try await waitForPageCondition("document.documentElement.dataset.documentToolbar === 'compact'", in: web)
        controller.view.layoutIfNeeded()
        _ = try await web.evaluateJavaScript("state('documentToolbar',null); true")
        try await waitUntil { bar.isHidden && reachable(actions) && reachable(jump) }
        XCTAssertFalse(controller.composer.isHidden)
        XCTAssertEqual(actions.frame, originalActions)
        XCTAssertTrue(web.allowsBackForwardNavigationGestures)
        web.scrollView.setZoomScale(2, animated: false)
        XCTAssertGreaterThan(web.scrollView.zoomScale, 1)
        XCTAssertTrue(reachable(actions))
        let export = try XCTUnwrap(actions.menu?.children.compactMap { $0 as? UIAction }.first { $0.identifier.rawValue == "export" })
        actions.sendAction(export)
        try await waitForPageCondition("exportDialog.open", in: web)
        try await waitUntil { !reachable(jump) && !reachable(actions) }
        jump.sendActions(for: .primaryActionTriggered)
        _ = try await web.evaluateJavaScript("exportDialog.close(); showConversation('restored-conversation'); true")
        try await waitUntil { reachable(jump) && reachable(actions) }
        jump.sendActions(for: .primaryActionTriggered)
        try await waitForPageCondition("jumps === 1 && messages.scrollTop >= messages.scrollHeight - messages.clientHeight - 1", in: web)
    }

    func testWorkspaceBarSwitchesSectionsAndSuppressesBehindDocumentBar() throws {
        let bar = ConsoleWorkspaceBar(frame: CGRect(x: 0, y: 0, width: 393, height: ConsoleWorkspaceBar.barHeight))
        var dispatched: [(String, String, String?)] = []
        bar.send = { token, id, value, done in
            dispatched.append((token, id, value))
            done(true)
        }
        let filesPayload = Data("""
            {"token":"ws-1","title":"文件","section":"files",
             "close":{"id":"close","label":"返回","enabled":true,"kind":"button"},
             "launcher":[
               {"id":"files","label":"文件","enabled":true,"kind":"button","selected":true},
               {"id":"changes","label":"更改","enabled":true,"kind":"button","badge":"3"},
               {"id":"search","label":"搜索","enabled":true,"kind":"button"},
               {"id":"github","label":"GitHub","enabled":true,"kind":"button"}
             ],
             "search":null,
             "content":[],"confirmation":null}
            """.utf8)
        let filesPanel = try JSONDecoder().decode(ConsoleWorkspacePanel.self, from: filesPayload)
        bar.apply(filesPanel, documentBarVisible: false)
        XCTAssertFalse(bar.isHidden)

        let switcher = try XCTUnwrap(bar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.switcher" })
        let searchButton = try XCTUnwrap(bar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.search" })
        let searchField = try XCTUnwrap(bar.subviews.compactMap { $0 as? UITextField }.first { $0.accessibilityIdentifier == "workspace.searchField" })
        let closeButton = try XCTUnwrap(bar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.close" })
        XCTAssertFalse(switcher.isHidden)
        XCTAssertFalse(searchButton.isHidden)
        XCTAssertTrue(searchField.isHidden)

        let menuItems = try XCTUnwrap(switcher.menu?.children.compactMap { $0 as? UIAction })
        XCTAssertEqual(menuItems.map(\.identifier.rawValue), ["files", "changes", "github"])
        XCTAssertEqual(menuItems.first { $0.identifier.rawValue == "files" }?.state, .on)
        XCTAssertEqual(menuItems.first { $0.identifier.rawValue == "changes" }?.state, .off)
        XCTAssertEqual(menuItems.first { $0.identifier.rawValue == "changes" }?.title, "更改 (3)")

        searchButton.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(dispatched.last?.0, "ws-1")
        XCTAssertEqual(dispatched.last?.1, "search")
        XCTAssertNil(dispatched.last?.2)

        let searchPayload = Data("""
            {"token":"ws-2","title":"搜索","section":"search",
             "close":{"id":"close","label":"返回","enabled":true,"kind":"button"},
             "launcher":[
               {"id":"files","label":"文件","enabled":true,"kind":"button"},
               {"id":"search","label":"搜索","enabled":true,"kind":"button","selected":true}
             ],
             "search":{
               "id":"searchQuery",
               "placeholder":"搜索工作区文件名或代码…",
               "value":"",
               "submit":{"id":"searchSubmit","label":"搜索","enabled":true,"kind":"button"}
             },
             "content":[],"confirmation":null}
            """.utf8)
        let searchPanel = try JSONDecoder().decode(ConsoleWorkspacePanel.self, from: searchPayload)
        bar.apply(searchPanel, documentBarVisible: false)
        XCTAssertTrue(switcher.isHidden)
        XCTAssertTrue(searchButton.isHidden)
        XCTAssertFalse(searchField.isHidden)
        XCTAssertEqual(searchField.placeholder, "搜索工作区文件名或代码…")

        searchField.text = "README"
        searchField.sendActions(for: .editingChanged)
        XCTAssertEqual(dispatched.last?.0, "ws-2")
        XCTAssertEqual(dispatched.last?.1, "searchQuery")
        XCTAssertEqual(dispatched.last?.2, "README")

        _ = bar.textFieldShouldReturn(searchField)
        XCTAssertEqual(dispatched.last?.0, "ws-2")
        XCTAssertEqual(dispatched.last?.1, "searchSubmit")
        XCTAssertNil(dispatched.last?.2)

        closeButton.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(dispatched.last?.0, "ws-2")
        XCTAssertEqual(dispatched.last?.1, "close")

        bar.setDocumentBarVisible(true)
        XCTAssertTrue(bar.isHidden)
        XCTAssertFalse(ConsoleWorkspacePanel.rendersNativeBody(for: "terminal"))
        let invalidPayload = Data("""
            {"token":"ws-bad","title":"Terminal","section":"terminal",
             "close":{"id":"close","label":"Close","enabled":true,"kind":"button"},
             "launcher":[],"search":null,"content":[],"confirmation":null}
            """.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(ConsoleWorkspacePanel.self, from: invalidPayload))
    }

    func testPackagedChatOpensWorkspacePanelSwitchesSearchAndReturnsToChat() async throws {
        let session = "11111111-1111-4111-8111-111111111111"
        let route = Console.home.appending(path: "session/" + session)
        let name = "workspace.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(route, forKey: "console.lastPage")

        let controller = ConsoleController(websiteDataStore: .nonPersistent(), pageDefaults: defaults)
        let web = try SettingsCloudFixture.install(in: controller)
        web.configuration.userContentController.addUserScript(WKUserScript(source: """
            const fixtureFetch = window.fetch;
            window.fetch = async (input, options = {}) => {
                const request = new Request(input, options);
                const path = new URL(request.url).pathname;
                if (path === '/v1/sessions') {
                    return Response.json({sessions: [{
                        id: '\(session)', title: 'Workspace chat', updated_at: 1000,
                        generating: false, archived: false
                    }]});
                }
                if (path === '/v1/sessions/\(session)/messages') {
                    return Response.json({
                        generating: false,
                        messages: [{task_id: '\(session)', kind: 'assistant_message', data: {content: 'Ready'}, created_at: 1000}],
                        session: {events: [{sequence: 1, ts: 1000, item: {kind: 'assistant', payload: {content: 'Ready'}}}]}
                    });
                }
                if (path === '/v1/sessions/\(session)/events' || path === '/v1/sessions/\(session)/files/events') {
                    return new Response(new ReadableStream(), {headers: {'Content-Type': 'text/event-stream'}});
                }
                if (path === '/v1/sessions/\(session)/files') {
                    return Response.json({entries: [{name: 'README.md', is_dir: false}]});
                }
                if (path === '/v1/sessions/\(session)/files/content') {
                    return Response.json({kind: 'content', content: '# Hello', absolute: '/README.md', sig: 'sig-1'});
                }
                if (path === '/v1/sessions/\(session)/files/index') {
                    return Response.json({files: ['README.md']});
                }
                return fixtureFetch(input, options);
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.rootViewController = nil; window.isHidden = true; previous?.makeKey() }

        try await waitForFrontend(web, at: route)
        let workspaceQuickButton = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleChatWorkspaceButton }.first)
        let actionsButton = try XCTUnwrap(controller.conversationView.subviews.compactMap { $0 as? ConsoleChatActionsButton }.first)
        func menuActions() -> [UIAction] {
            actionsButton.menu?.children.compactMap { $0 as? UIAction } ?? []
        }
        try await waitUntil("chat header workspace button and actions menu ready") {
            !workspaceQuickButton.isHidden && !actionsButton.isHidden && !controller.composer.isHidden &&
                menuActions().first?.identifier.rawValue == "panel"
        }
        XCTAssertEqual(workspaceQuickButton.accessibilityLabel, "Project files")
        workspaceQuickButton.sendActions(for: .primaryActionTriggered)

        let workspaceBar = controller.workspaceBar
        let switcher = try XCTUnwrap(workspaceBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.switcher" })
        let searchButton = try XCTUnwrap(workspaceBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.search" })
        let searchField = try XCTUnwrap(workspaceBar.subviews.compactMap { $0 as? UITextField }.first { $0.accessibilityIdentifier == "workspace.searchField" })
        let closeButton = try XCTUnwrap(workspaceBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "workspace.close" })

        func nativeWorkspaceBody() -> ConsoleWorkspaceBody? {
            controller.children.compactMap { ($0 as? UIHostingController<ConsoleWorkspaceBody>)?.rootView }.first
        }
        try await waitUntil("workspace panel open with native file list") {
            !workspaceBar.isHidden && !switcher.isHidden && !searchButton.isHidden && searchField.isHidden &&
                workspaceQuickButton.isHidden && actionsButton.isHidden && controller.composer.isHidden &&
                nativeWorkspaceBody()?.list?.groups.first?.rows.contains(where: { $0.title == "README.md" }) == true
        }
        let readmeRow = try XCTUnwrap(nativeWorkspaceBody()?.list?.groups.first?.rows.first { $0.title == "README.md" })
        nativeWorkspaceBody()?.perform(readmeRow.id)
        let documentBar = controller.documentBar
        try await waitUntil("document preview suppresses workspace bar and native list") {
            !documentBar.isHidden && workspaceBar.isHidden && nativeWorkspaceBody() == nil
        }
        let closeDocument = try XCTUnwrap(
            documentBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "document.close" }
        )
        closeDocument.sendActions(for: .primaryActionTriggered)
        try await waitUntil("document back returns to native workspace files") {
            documentBar.isHidden && !workspaceBar.isHidden &&
                nativeWorkspaceBody()?.list?.groups.first?.rows.contains(where: { $0.title == "README.md" }) == true
        }

        // Also test jumping directly to Files from the document's centered title switcher (`README.md ⌄`).
        let reopenRow = try XCTUnwrap(nativeWorkspaceBody()?.list?.groups.first?.rows.first { $0.title == "README.md" })
        nativeWorkspaceBody()?.perform(reopenRow.id)
        try await waitUntil("reopened document preview") {
            !documentBar.isHidden && workspaceBar.isHidden && nativeWorkspaceBody() == nil
        }
        let docSwitcher = try XCTUnwrap(
            documentBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "document.switcher" }
        )
        let moreButton = try XCTUnwrap(
            documentBar.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "document.more" }
        )
        func documentSwitcherActions() -> [UIAction] {
            docSwitcher.menu?.children.compactMap { $0 as? UIAction } ?? []
        }
        func documentMoreActions() -> [UIAction] {
            moreButton.menu?.children.flatMap { element -> [UIAction] in
                if let action = element as? UIAction { return [action] }
                if let submenu = element as? UIMenu {
                    return submenu.children.compactMap { $0 as? UIAction }
                }
                return []
            } ?? []
        }
        try await waitUntil("document centered title switcher offers workspace sections while more menu stays document-only") {
            !docSwitcher.isHidden &&
                documentSwitcherActions().contains { $0.identifier.rawValue == "files" } &&
                !documentMoreActions().contains { $0.title == "Browse files" }
        }
        let filesAction = try XCTUnwrap(documentSwitcherActions().first { $0.identifier.rawValue == "files" })
        docSwitcher.sendAction(filesAction)
        try await waitUntil("document title switcher jumps directly to native workspace files") {
            documentBar.isHidden && !workspaceBar.isHidden && !switcher.isHidden && !searchButton.isHidden &&
                nativeWorkspaceBody()?.list?.groups.first?.rows.contains(where: { $0.title == "README.md" }) == true
        }

        searchButton.sendActions(for: .primaryActionTriggered)
        try await waitUntil("workspace search mode shows inline search field and native search body") {
            !workspaceBar.isHidden && switcher.isHidden && searchButton.isHidden && !searchField.isHidden &&
                nativeWorkspaceBody()?.list != nil
        }

        closeButton.sendActions(for: .primaryActionTriggered)
        try await waitUntil("return from search to files") {
            !workspaceBar.isHidden && !switcher.isHidden && !searchButton.isHidden && searchField.isHidden
        }

        closeButton.sendActions(for: .primaryActionTriggered)
        try await waitUntil("return from workspace to chat") {
            workspaceBar.isHidden && !workspaceQuickButton.isHidden && !actionsButton.isHidden && !controller.composer.isHidden
        }
    }

    func testSidebarTracksTheDragCapsItsWidthAfterRotationAndKeepsTheDraft() async throws {
        let web = WKWebView()
        let loaded = DocumentLoaded()
        web.navigationDelegate = loaded
        web.loadHTMLString("<textarea id='task'></textarea>", baseURL: Console.home)
        try await requireFulfillment(loaded.loaded, timeout: WebKitTimeout.launch)
        _ = try await web.evaluateJavaScript("document.querySelector('#task').value = 'Unsent draft'")

        let remote = ConsoleWorkspaces(account: "123", devices: [], projects: [], loading: false, inWorkspace: false, error: nil, actions: [])
        let catalog = ConsoleCatalog(notice: nil, account: "123", identity: .init(login: "", avatar: nil), actions: [], scope: "7")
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
        try await requireFulfillment(closed, timeout: 2)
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
        let offline = try await recoveryForm("refresh", in: controller)
        XCTAssertTrue(offline.page.items.contains { $0.title.contains("Office Mac") })
        offline.perform("refresh")
        let refreshed = try await recoveryForm("cloud", in: controller, after: offline.page.token)
        XCTAssertFalse(controller.conversationView.accessibilityElementsHidden)
        refreshed.perform("cloud")
        try await waitForFrontend(web, at: Console.home)
    }

    func testSlowCloudSendShowsOneBubbleAndRestoresDraftOnRejection() async throws {
        let controller = testConsole()
        let web = try SettingsCloudFixture.install(in: controller)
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
        try await waitUntil { !composer.isHidden && composer.editor.isEditable }
        XCTAssertTrue(composer.editor.becomeFirstResponder())
        let editor = composer.editor
        editor.insertText("你好，")
        editor.setMarkedText("shijie", selectedRange: NSRange(location: 6, length: 0))
        try await waitUntil { composer.state?.text == "你好，shijie" && !send.isHidden && send.isEnabled }
        // Deliver the tap before UITextView's final change notification.
        editor.delegate = nil
        editor.insertText("世界")
        editor.unmarkText()
        editor.delegate = composer
        send.sendActions(for: .primaryActionTriggered)
        send.sendActions(for: .primaryActionTriggered)
        try await waitUntil { !send.isEnabled && !composer.editor.isFirstResponder }
        func bubbleCount() async throws -> Int {
            try await web.evaluateJavaScript("Array.from(document.querySelectorAll('#transcript .msg.user')).filter(row => row.textContent.includes('你好，世界')).length") as? Int ?? -1
        }
        let pending = try await bubbleCount()
        XCTAssertEqual(pending, 1)
        let attempts = try await web.evaluateJavaScript("window.creations")
        XCTAssertEqual(attempts as? Int, 1)
        _ = try await web.evaluateJavaScript("window.rejectCreation()")
        try await waitUntil { !send.isHidden && send.isEnabled && composer.editor.text == "你好，世界" }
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
        try await requireFulfillment(document.loaded, timeout: WebKitTimeout.launch)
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
            try await requireFulfillment(document.loaded, timeout: WebKitTimeout.launch)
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
