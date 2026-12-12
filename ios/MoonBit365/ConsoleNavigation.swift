import SwiftUI
import WebKit

@MainActor final class ConsoleNavigation: NSObject, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private enum PageState: String { case loading, ready, chat, signIn, unavailable, crashed }

    private struct ChatHeaderMenu: Decodable, Equatable {
        struct Item: Decodable, Equatable {
            let id: String
            let title: String
        }
        let token: String
        let actions: [Item]
    }

    private struct Presentation: Decodable {
        enum Kind: String, Decodable { case none, web, skills, settings }
        let kind: Kind
        let page: String?
        let presentationId: String
    }

    private static let legacyPresentationDomains = [
        "consoleChatHeaderV1": "chatHeader", "consoleTranscriptV1": "transcript", "consoleSkillsV1": "skills",
        "consoleSettingsNavigationV1": "settingsNavigation", "consoleSettingsDevicesV1": "settingsDevices",
        "consoleSettingsMCPV1": "settingsMCP"
    ]

    private weak var parent: ConsoleController?
    private weak var web: WKWebView?
    private lazy var shell: ConsoleMobileShell = {
        var domains: Set<String> = ["page", "account", "cloudHistory", "sidebar", "workspaces", "appearance",
            "chatHeader", "transcript", "skills", "settingsNavigation", "settingsDevices", "settingsMCP", "presentation"]
        if hostedGlass != nil { domains.insert("hostedSurfaces") }
        if web != nil && parent?.composer.web === web { domains.insert("composer") }
        return ConsoleMobileShell(offering: domains)
    }()
    private var transferToken: String?
    private var transferKeyboard = (moving: false, visible: false)
    struct Appearance: Decodable {
        enum Mode: String, Decodable { case system, light, dark }
        let mode: Mode
        let canvas: [Int]
        var rgb: [CGFloat]? {
            guard canvas.count == 3, canvas.allSatisfy({ (0...255).contains($0) }) else { return nil }
            return canvas.map { CGFloat($0) }
        }
    }
    private var presentation: Presentation?
    private var skills: ConsoleSkillsBar.Page?
    private var jump: ConsoleTranscriptButton?
    private var conversationExposed: Bool {
        if shell.capabilities.contains("presentation") { return presentation?.kind == Presentation.Kind.none }
        return !webModal
    }
    private var ownsMenuPlacement: Bool {
        shell.capabilities.contains("sidebar") || (shell.capabilities.contains("chatHeader") && chatHeader != nil)
    }
    private var menuButton: UIButton?
    private var chatHeader: ChatHeaderMenu?
    private var menuBounds: CGRect?
    private var hostedGlass: ConsoleHostedGlass?
    private var pageCanvas: UIColor?
    private var underPage: UIColor?
    private var canSwipe = false
    private var webModal = false
    private var menuCovered = false
    private var settings: UIHostingController<ConsoleSettingsScreen>?
    private var settingsNavigation: ConsoleSettingsNavigation?
    private var settingsSurface: ConsoleSettings?
    private var settingsDevices: ConsoleSettingsDevices?
    private var settingsMCP: ConsoleSettingsMCP?
    private let settingsViewport = UIView()
    private var skillsBar: UIHostingController<ConsoleSkillsBar>?
    private var settingsCoversPage: Bool { settings?.rootView.page.showsWebContent == false }
    private var welcome: UIHostingController<WelcomeScreen>?
    private var drawer: SidebarDrawer?
    private weak var edgeDrawer: SidebarDrawer?
    private lazy var edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(panFromEdge(_:)))
    private var model: NavigationModel?
    private var catalogID: UUID?
    private var cloudChats: [ConsoleCloudChat] = []
    private var accountID: String?
    private var accountScope: String?
    private struct History: Decodable {
        let account: String?
        let chats: [ConsoleCloudChat]
    }
    private var pendingHistory: History?
    private var pendingCatalog: ConsoleCatalog?
    private var pendingWorkspaces: ConsoleWorkspaces?
    private var workspaces = ConsoleWorkspaces.waiting
    private var acting = false
    private var documentActive = false

    func attach(to parent: ConsoleController, web: WKWebView) {
        self.parent = parent
        self.web = web
        if let container = web.superview {
            let button = ConsoleMenuButton(action: UIAction { [weak self] _ in self?.openNavigation() })
            container.addSubview(button)
            menuButton = button
            jump = ConsoleTranscriptButton(web: web, container: container) { [weak self] token in
                guard let self, conversationExposed, jump?.action?.token == token else { return }
                perform("jumpToLatest", in: "transcript", token: token)
            }
        }
        if #available(iOS 26.0, *), let container = web.superview {
            hostedGlass = ConsoleHostedGlass(web: web, container: container)
        }
        edge.edges = .left
        edge.delegate = self
        edge.isEnabled = false
        parent.view.addGestureRecognizer(edge)
        NotificationCenter.default.addObserver(self, selector: #selector(updateTransparency),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        web.registerForTraitChanges([UITraitAccessibilityContrast.self], target: self, action: #selector(updateTransparency))
        let scripts = web.configuration.userContentController
        shell.install(in: scripts, handler: self)
        parent.composer.shell = shell
        hostedGlass?.shell = shell
        if let contentURL = Bundle.main.url(forResource: "mobile_content", withExtension: "css"),
           let content = try? String(contentsOf: contentURL, encoding: .utf8),
           let platformURL = Bundle.main.url(forResource: "ConsoleMobile", withExtension: "css"),
           let platform = try? String(contentsOf: platformURL, encoding: .utf8),
           let encoded = try? JSONEncoder().encode(content + "\n" + platform) {
            let installStyle = """
                (() => {
                    if (location.origin !== 'https://moonbit365.com' || !/^\\/(cloud(?:\\/|$)|device\\/)/.test(location.pathname)) return;
                    const style = document.createElement('style');
                    style.textContent = \(String(decoding: encoded, as: UTF8.self));
                    if (document.documentElement) (document.head || document.documentElement).append(style);
                    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', () => document.head?.append(style), {once:true});
                })();
                """
            scripts.addUserScript(WKUserScript(source: installStyle, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        guard let url = Bundle.main.url(forResource: "ConsoleNavigation", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let surfacesURL = Bundle.main.url(forResource: "ConsoleSurfaces", withExtension: "js"),
              let surfaces = try? String(contentsOf: surfacesURL, encoding: .utf8),
              let composerURL = Bundle.main.url(forResource: "ConsoleComposer", withExtension: "js"),
              let composer = try? String(contentsOf: composerURL, encoding: .utf8),
              let options = try? JSONSerialization.data(withJSONObject: ["nativeMenu": menuButton != nil,
                  "hostedGlass": hostedGlass != nil]) else { return }
        let script = """
            document.addEventListener('DOMContentLoaded', () => {
                const mobile = \(String(decoding: options, as: UTF8.self));
                \(surfaces)
                \(source)
            }, {once:true});
            """
        scripts.add(self, contentWorld: .defaultClient, name: "consoleNavigation")
        scripts.add(self, contentWorld: .page, name: "consolePageV1")
        scripts.add(self, contentWorld: .page, name: "consoleSidebarV1")
        scripts.add(self, contentWorld: .page, name: "consoleCloudHistoryV1")
        scripts.add(self, contentWorld: .page, name: "consoleWorkspacesV1")
        if hostedGlass != nil {
            scripts.add(self, contentWorld: .page, name: "consoleTranscriptV1")
        }
        if menuButton != nil {
            scripts.add(self, contentWorld: .page, name: "consoleSkillsV1")
            scripts.add(self, contentWorld: .page, name: "consoleChatHeaderV1")
            scripts.add(self, contentWorld: .page, name: "consoleSettingsDevicesV1")
            scripts.add(self, contentWorld: .page, name: "consoleSettingsMCPV1")
            scripts.add(self, contentWorld: .page, name: "consoleSettingsNavigationV1")
        }
        if parent.composer.web === web {
            scripts.add(self, contentWorld: .page, name: "consoleComposerV1")
            scripts.addUserScript(WKUserScript(source: composer, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        scripts.addScriptMessageHandler(self, contentWorld: .page, name: "consoleHistoryCache")
        scripts.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard documentActive, message.frameInfo.isMainFrame, message.webView === web, parent?.awaitingDocumentCommit == false,
              Console.isPage(message.frameInfo.request.url), let page = web?.url, Console.isPage(page) else { return }
        if message.name == ConsoleMobileShell.channel, let web {
            shell.receive(message.body, in: web, didNegotiate: { [weak self] in
                guard let self else { return }
                if shell.capabilities.contains("account") {
                    let catalog = model?.catalog
                    setCatalog(nil)
                    receiveCatalog(catalog)
                }
                if shell.capabilities.contains("appearance") { setAppearance(mode: nil, rgb: nil) }
                if shell.capabilities.contains("composer") { parent?.setComposer(nil) }
                if shell.capabilities.contains("hostedSurfaces") { hostedGlass?.update(nil) }
                if shell.capabilities.contains("cloudHistory") { setCloudChats([]) }
                if shell.capabilities.contains("sidebar") {
                    canSwipe = conversationExposed
                    receiveCatalog(nil)
                }
                if shell.capabilities.contains("workspaces") { setWorkspaces(nil) }
                for domain in Self.legacyPresentationDomains.values where shell.capabilities.contains(domain) {
                    receivePresentationState(domain, nil)
                }
                jump?.native = shell.capabilities.contains("transcript")
                if shell.capabilities.contains("presentation") { updatePresentation() }
            }, deliver: { [weak self] type, domain, payload in
                self?.receive(type, domain: domain, payload: payload)
            })
            return
        }
        if message.name == "consolePageV1" {
            if !shell.capabilities.contains("page") { receivePage(message.body, at: page) }
            return
        }
        if let domain = Self.legacyPresentationDomains[message.name] {
            guard !shell.capabilities.contains(domain) else { return }
            if domain == "settingsMCP", let event = message.body as? [String: Any], event["event"] as? String == "openAuthorization" {
                openAuthorization(event)
            } else {
                receivePresentationState(domain, message.body)
            }
            return
        }
        if message.name == "consoleCloudHistoryV1" {
            guard !shell.capabilities.contains("cloudHistory"), let rows = message.body as? [[String: Any]],
                  let json = try? JSONSerialization.data(withJSONObject: rows),
                  let chats = try? JSONDecoder().decode([ConsoleCloudChat].self, from: json) else { return }
            setCloudChats(chats)
            return
        }
        if message.name == "consoleWorkspacesV1" {
            if !shell.capabilities.contains("workspaces") { setWorkspaces(Self.decode(ConsoleWorkspaces.self, message.body)) }
            return
        }
        guard let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        if message.name == "consoleSidebarV1" {
            guard !shell.capabilities.contains("sidebar") else { return }
            switch event {
            case "state":
                if body["data"] is NSNull { receiveCatalog(nil) }
                else if let data = body["data"] as? [String: Any],
                        let json = try? JSONSerialization.data(withJSONObject: data),
                        let catalog = try? JSONDecoder().decode(ConsoleCatalog.self, from: json) {
                    receiveCatalog(catalog)
                }
            case "open":
                if let model, body["account"] as? String == model.catalog.account { openNavigation() }
            default: break
            }
            return
        }
        if message.name == "consoleComposerV1" {
            guard !shell.capabilities.contains("composer") else { return }
            if event == "state" {
                if body["data"] is NSNull { parent?.setComposer(nil) }
                else if let data = body["data"] as? [String: Any],
                        let json = try? JSONSerialization.data(withJSONObject: data),
                        let state = try? JSONDecoder().decode(ConsoleComposer.State.self, from: json) {
                    parent?.setComposer(state)
                }
            } else if event == "focus", let token = body["token"] as? String {
                parent?.composer.revealEnd(token: token)
            }
            return
        }
        if event == "transferBackdrop" {
            guard !shell.capabilities.contains("hostedSurfaces") else { return }
            hostedGlass?.captureBackdrop(for: body["token"] as? String)
            return
        }
        if event == "glass", let hostedGlass {
            guard !shell.capabilities.contains("hostedSurfaces") else { return }
            let placement = Self.decode(ConsoleHostedGlass.Placement.self, body["data"])
            hostedGlass.update(placement)
            if !shell.capabilities.contains("transcript") { jump?.anchor = placement?.jump }
            updateWebBacking()
            return
        }
        if event == "panel" {
            guard !shell.capabilities.contains("settingsNavigation") else { return }
            let data = (body["data"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            settingsSurface = data.flatMap { try? JSONDecoder().decode(ConsoleSettings.self, from: $0) }
            showSettings()
            return
        }
        guard event == "update" else { return }
        if !shell.capabilities.contains("appearance") {
            setAppearance(mode: body["theme"] as? String, rgb: body["canvas"] as? [CGFloat], dim: body["dialogDim"] as? CGFloat)
        }
        menuCovered = !shell.capabilities.contains("sidebar") && (body["menu"] as? [String: Any])?["covered"] as? Bool == true
        updateWebBacking()
        webModal = body["modal"] as? Bool == true
        if shell.capabilities.contains("sidebar") {
            canSwipe = conversationExposed
        } else if let menuButton {
            canSwipe = body["canSwipe"] as? Bool == true
            if let frame = body["menu"] as? [String: Any], let x = frame["x"] as? CGFloat,
               let y = frame["y"] as? CGFloat, let size = frame["size"] as? CGFloat {
                menuBounds = CGRect(x: x, y: y, width: size, height: size)
                let covered = frame["covered"] as? Bool == true
                if menuButton.isUserInteractionEnabled == covered, let web, let container = web.superview {
                    // Let WebKit draw the modal scrim over the actual glass button.
                    if covered { container.insertSubview(menuButton, belowSubview: web) }
                    else { container.insertSubview(menuButton, aboveSubview: web) }
                    menuButton.isUserInteractionEnabled = !covered
                    menuButton.isAccessibilityElement = !covered
                }
            } else { menuBounds = nil }
        }
        layoutControls()
        if !acting && !edge.isEnabled && menuBounds == nil { drawer?.settle(open: false) }
    }

    private func setAppearance(mode: String?, rgb: [CGFloat]?, dim: CGFloat? = nil) {
        let style: UIUserInterfaceStyle = mode == "dark" ? .dark : mode == "light" ? .light : .unspecified
        web?.overrideUserInterfaceStyle = style
        parent?.composer.setAppearance(style)
        menuButton?.overrideUserInterfaceStyle = style
        skillsBar?.overrideUserInterfaceStyle = style
        settings?.overrideUserInterfaceStyle = style
        welcome?.overrideUserInterfaceStyle = style
        drawer?.overrideUserInterfaceStyle = style
        jump?.style = style
        pageCanvas = rgb.flatMap { $0.count == 3 ? UIColor(red: $0[0]/255, green: $0[1]/255, blue: $0[2]/255, alpha: 1) : nil }
        parent?.setPageCanvas(pageCanvas, dialogDim: dim)
        updateWebBacking()
    }

    private func receive(_ type: String, domain: String, payload: Any?) {
        guard let page = web?.url else { return }
        if type == "event" {
            let event = payload as? [String: Any]
            if domain == "composer", event?["event"] as? String == "focus", let token = event?["token"] as? String {
                parent?.composer.revealEnd(token: token)
            }
            if domain == "hostedSurfaces", event?["event"] as? String == "backdrop" {
                transferToken = event?["token"] as? String
                hostedGlass?.captureBackdrop(for: transferToken)
                if transferToken != nil { updateTransferKeyboard(moving: transferKeyboard.moving, visible: transferKeyboard.visible) }
            }
            if domain == "sidebar", event?["event"] as? String == "open", let model,
               event?["account"] as? String == model.catalog.account,
               event?["scope"] as? String == model.catalog.scope { openNavigation() }
            if domain == "settingsMCP", let event, event["event"] as? String == "openAuthorization" { openAuthorization(event) }
            return
        }
        switch domain {
        case "appearance":
            let state = Self.decode(Appearance.self, payload).flatMap { $0.rgb == nil ? nil : $0 }
            setAppearance(mode: state?.mode.rawValue, rgb: state?.rgb)
        case "composer":
            parent?.setComposer(Self.decode(ConsoleComposer.State.self, payload))
        case "hostedSurfaces":
            hostedGlass?.update(Self.decode(ConsoleHostedGlass.Placement.self, payload))
            updateWebBacking()
        case "page": receivePage(payload, at: page)
        case "account":
            let id = (payload as? [String: Any])?["id"] as? String
            setAccount(id.flatMap { $0.isEmpty ? nil : $0 }, scope: (payload as? [String: Any])?["scope"] as? String)
        case "cloudHistory":
            guard let body = payload as? [String: Any], body["account"] != nil,
                  let history = Self.decode(History.self, body),
                  history.chats.allSatisfy({ $0.id.account == history.account }),
                  Set(history.chats.map(\.id)).count == history.chats.count else {
                pendingHistory = nil
                setCloudChats([])
                return
            }
            if !shell.capabilities.contains("account") || history.account == accountID { setCloudChats(history.chats) }
            else { pendingHistory = history }
        case "sidebar":
            let catalog = Self.decode(ConsoleCatalog.self, payload)
            receiveCatalog(catalog?.actions != nil && catalog?.scope?.isEmpty == false ? catalog : nil)
        case "workspaces":
            let state = Self.decode(ConsoleWorkspaces.self, payload)
            guard let state, state.account?.isEmpty == false, state.actions != nil, state.scope?.isEmpty == false,
                  state.projects.allSatisfy({ project in
                      project.id.account == state.account && project.actions != nil && project.chats.allSatisfy { $0.actions != nil }
                  }) else {
                pendingWorkspaces = nil
                setWorkspaces(nil)
                return
            }
            if state.account == accountID && state.scope == accountScope { setWorkspaces(state) }
            else { pendingWorkspaces = state }
        case "presentation":
            let next = Self.decode(Presentation.self, payload).flatMap { $0.presentationId.isEmpty ? nil : $0 }
            if presentation?.presentationId != next?.presentationId {
                for domain in Self.legacyPresentationDomains.values where shell.capabilities.contains(domain) {
                    receivePresentationState(domain, nil)
                }
            }
            presentation = next
            updatePresentation()
        default:
            let scope = (payload as? [String: Any])?["presentationId"] as? String
            receivePresentationState(domain, scope != nil && scope == presentation?.presentationId ? payload : nil)
        }
    }

    private func receivePresentationState(_ domain: String, _ payload: Any?) {
        switch domain {
        case "transcript":
            jump?.action = Self.decode(ConsoleTranscriptButton.Action.self, payload)
        case "chatHeader":
            setChatHeader(Self.decode(ChatHeaderMenu.self, payload))
        case "skills":
            skills = Self.decode(ConsoleSkillsBar.Page.self, payload)
            showSkillsBar(currentSkills)
        case "settingsNavigation":
            settingsNavigation = Self.decode(ConsoleSettingsNavigation.self, payload)
            showSettings()
        case "settingsDevices":
            settingsDevices = Self.decode(ConsoleSettingsDevices.self, payload)
            showSettings()
        case "settingsMCP":
            settingsMCP = Self.decode(ConsoleSettingsMCP.self, payload)
            showSettings()
        default: break
        }
    }

    private func openAuthorization(_ event: [String: Any]) {
        guard let token = event["token"] as? String, token == settingsMCP?.token,
              settings?.rootView.page.showsMCP == true, settingsNavigation?.page == "connectors",
              let href = event["url"] as? String, let url = URL(string: href), url.host != nil,
              ["https", "http"].contains(url.scheme?.lowercased()) else { return }
        parent?.openConsoleLink(url)
    }

    private func updatePresentation() {
        if shell.capabilities.contains("sidebar") { canSwipe = conversationExposed }
        if !conversationExposed && !acting { drawer?.settle(open: false) }
        showSkillsBar(currentSkills)
        showSettings()
        layoutControls()
    }

    private var currentSkills: ConsoleSkillsBar.Page? {
        guard shell.capabilities.contains("skills") else { return skills }
        guard presentation?.kind == .skills, let skills else { return nil }
        if let page = presentation?.page, page != (skills.list == nil ? "detail" : "list") { return nil }
        return skills
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ payload: Any?) -> T? {
        guard let payload, JSONSerialization.isValidJSONObject(payload),
              let json = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    private func receivePage(_ payload: Any?, at page: URL) {
        let body = payload as? [String: Any]
        guard let raw = body?["state"] as? String, let state = PageState(rawValue: raw),
              let href = body?["href"] as? String, let rendered = URL(string: href), Console.isPage(rendered),
              state != .loading || body?["inline"] is Bool,
              state != .unavailable || body?["reason"] is String else {
            if shell.capabilities.contains("page") {
                showWelcome(false)
                parent?.showLoading(for: page)
            }
            return
        }
        guard rendered.path(percentEncoded: true) == page.path(percentEncoded: true) else { return }
        switch state {
        case .crashed:
            reset()
            parent?.consoleDidRender()
        case .loading:
            if welcome != nil { showWelcome(false) }
            parent?.showLoading(for: page, inline: body?["inline"] as? Bool == true)
        case .ready, .chat, .signIn, .unavailable:
            if state == .signIn { parent?.retireAccountIfSignedOut() }
            if (welcome != nil) != (state == .signIn) { showWelcome(state == .signIn) }
            updateTransparency()
            parent?.consoleDidRenderPage(page, unavailable: state == .unavailable ? body?["reason"] as? String : nil,
                                         chat: state == .chat)
        }
    }

    private func setAccount(_ id: String?, scope: String?) {
        guard accountID != id || accountScope != scope else { return }
        shell.cancelRequests(in: ["cloudHistory", "sidebar", "workspaces"])
        accountID = id
        accountScope = scope
        if shell.capabilities.contains("cloudHistory") {
            setCloudChats(pendingHistory?.account == id ? pendingHistory?.chats ?? [] : [])
            pendingHistory = nil
        }
        if shell.capabilities.contains("workspaces") {
            setWorkspaces(pendingWorkspaces?.account == id && pendingWorkspaces?.scope == scope ? pendingWorkspaces : nil)
            pendingWorkspaces = nil
        }
        let catalog = pendingCatalog?.account == id && (!shell.capabilities.contains("sidebar") || pendingCatalog?.scope == scope) ? pendingCatalog : nil
        pendingCatalog = nil
        setCatalog(catalog)
    }

    private func receiveCatalog(_ catalog: ConsoleCatalog?) {
        if let catalog, shell.capabilities.contains("account"),
           accountID != catalog.account || (shell.capabilities.contains("sidebar") && accountScope != catalog.scope) { pendingCatalog = catalog }
        else {
            pendingCatalog = nil
            setCatalog(catalog)
        }
    }

    private func setCloudChats(_ chats: [ConsoleCloudChat]) {
        cloudChats = chats
        if let model { model.cloudChats = chats.filter { $0.id.account == model.catalog.account } }
    }

    private func setWorkspaces(_ state: ConsoleWorkspaces?) {
        workspaces = state ?? .waiting
        if let model { model.workspaces = workspaces.account == model.catalog.account ? workspaces : .waiting }
    }

    func layoutControls() {
        guard let web else { return }
        hostedGlass?.layout()
        jump?.covered = !conversationExposed || welcome != nil || drawer != nil || parent?.awaitingDocumentCommit != false
        jump?.layout()
        if let skillsBar, let parent {
            let frame = parent.view.safeAreaLayoutGuide.layoutFrame
            skillsBar.view.frame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: skillsBar.rootView.page.height)
        }
        if let host = settings, let view = parent?.view {
            // Only the toolbar intercepts touches over a hosted editor. Keep the
            // NavigationStack at screen size throughout its push and pop animations.
            var visible = view.bounds
            if host.rootView.page.showsWebContent { visible.size.height = view.safeAreaInsets.top + 56 }
            settingsViewport.frame = visible
            host.view.frame = view.bounds
        }
        let inset = web.scrollView.adjustedContentInset
        edge.isEnabled = (ownsMenuPlacement ? conversationExposed : canSwipe) && model != nil && welcome == nil
        if ownsMenuPlacement {
            let actionsOnly = model == nil && chatHeader?.actions.isEmpty == false
            menuButton?.showsMenuAsPrimaryAction = actionsOnly
            menuButton?.isHidden = (model == nil && !actionsOnly) || welcome != nil || !conversationExposed
            if menuButton?.isUserInteractionEnabled == false, let menuButton, let container = web.superview {
                container.insertSubview(menuButton, aboveSubview: web)
            }
            menuButton?.isUserInteractionEnabled = true
            menuButton?.isAccessibilityElement = true
            let frame = CGRect(x: 12, y: 8, width: 44, height: 44)
            menuButton?.frame = web.convert(frame, to: menuButton?.superview)
        } else if let menuBounds {
            menuButton?.isHidden = model == nil || welcome != nil
            menuButton?.frame = web.convert(menuBounds.offsetBy(dx: inset.left, dy: inset.top), to: menuButton?.superview)
        } else { menuButton?.isHidden = true }
    }

    private func updateWebBacking() {
        guard #available(iOS 26.0, *), let web else { return }
        parent?.hostedGlassCanvas = hostedGlass?.canvasColor
        let transparent = menuCovered || hostedGlass?.needsTransparentWeb == true
        let fill: UIColor? = transparent ? .clear : pageCanvas
        guard underPage != fill else { return }
        underPage = fill
        web.underPageBackgroundColor = fill
    }

    func updateTransferKeyboard(moving: Bool, visible: Bool) {
        transferKeyboard = (moving, visible)
        guard hostedGlass != nil, let web, Console.isPage(web.url) else { return }
        if shell.capabilities.contains("hostedSurfaces") {
            guard let token = transferToken else { return }
            shell.send("keyboard", in: "hostedSurfaces", data: ["token": token, "moving": moving, "visible": visible], web: web)
            return
        }
        web.callAsyncJavaScript("window.consoleTransferKeyboard?.(moving, visible)",
            arguments: ["moving": moving, "visible": visible], in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func setChatHeader(_ menu: ChatHeaderMenu?) {
        guard chatHeader != menu, let menuButton else { return }
        defer { layoutControls() }
        chatHeader = menu
        guard let menu, !menu.actions.isEmpty else {
            menuButton.menu = nil
            menuButton.accessibilityHint = nil
            return
        }
        let actions = menu.actions.map { item in
            UIAction(title: item.title, identifier: UIAction.Identifier(item.id)) { [weak self] _ in
                guard let self, self.chatHeader?.token == menu.token, self.drawer == nil,
                      self.ownsMenuPlacement ? self.conversationExposed : self.canSwipe,
                      self.menuButton?.isHidden == false, self.parent?.awaitingDocumentCommit == false,
                      let web = self.web, Console.isPage(web.url) else { return }
                self.perform(item.id, in: "chatHeader", token: menu.token)
            }
        }
        menuButton.menu = UIMenu(children: actions)
        menuButton.accessibilityHint = String(localized: "Touch and hold for conversation actions.")
    }

    private func showSkillsBar(_ page: ConsoleSkillsBar.Page?) {
        guard let parent else { return }
        guard let page else {
            guard let skillsBar else { return }
            skillsBar.willMove(toParent: nil)
            skillsBar.view.removeFromSuperview()
            skillsBar.removeFromParent()
            self.skillsBar = nil
            return
        }
        let bar = ConsoleSkillsBar(page: page) { [weak self] id in
            guard let self, skillsBar?.rootView.page.token == page.token else { return }
            perform(id, in: "skills", token: page.token)
        }
        if let skillsBar {
            skillsBar.rootView = bar
        } else {
            let host = UIHostingController(rootView: bar)
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            parent.addChild(host)
            parent.view.insertSubview(host.view, aboveSubview: parent.conversationView)
            host.didMove(toParent: parent)
            skillsBar = host
        }
        skillsBar?.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        layoutControls()
    }

    private func showSettings() {
        guard let parent else { return }
        guard let page = currentSettingsPage, let navigation = settingsNavigation else {
            guard let settings else { return }
            settings.willMove(toParent: nil)
            settings.view.removeFromSuperview()
            settings.removeFromParent()
            settingsViewport.removeFromSuperview()
            self.settings = nil
            parent.conversationView.accessibilityElementsHidden = drawer != nil || welcome != nil
            return
        }
        // The page component and WebKit layout arrive from separate content worlds.
        guard page.section == navigation.page else { return }
        let screen = ConsoleSettingsScreen(page: page, navigation: navigation, identity: model?.catalog.identity,
                                          devices: page.showsDevices ? settingsDevices : nil,
                                          mcp: page.showsMCP ? settingsMCP : nil, navigate: { [weak self] id in
            guard let self, self.settings?.rootView.navigation.token == navigation.token,
                  self.settingsNavigation?.token == navigation.token else { return }
            perform(id, in: "settingsNavigation", token: navigation.token)
        }, performDevice: { [weak self] token, id in
            guard let self, self.settingsDevices?.token == token, self.settings?.rootView.page.showsDevices == true else { return }
            perform(id, in: "settingsDevices", token: token)
        }) { [weak self] token, id in
            guard let self, self.settingsMCP?.token == token, self.settings?.rootView.page.showsMCP == true else { return }
            perform(id, in: "settingsMCP", token: token)
        }
        if let settings {
            settings.rootView = screen
        } else {
            let host = UIHostingController(rootView: screen)
            host.view.backgroundColor = .clear
            parent.addChild(host)
            settingsViewport.clipsToBounds = true
            parent.view.insertSubview(settingsViewport, aboveSubview: parent.conversationView)
            settingsViewport.addSubview(host.view)
            host.didMove(toParent: parent)
            settings = host
            if drawer == nil { UIAccessibility.post(notification: .screenChanged, argument: host.view) }
        }
        layoutControls()
        settings?.view.accessibilityViewIsModal = !page.showsWebContent
        parent.conversationView.accessibilityElementsHidden = !page.showsWebContent || drawer != nil || welcome != nil
        settings?.overrideUserInterfaceStyle = page.theme == "dark" ? .dark : page.theme == "light" ? .light : .unspecified
    }

    private var currentSettingsPage: ConsoleSettings? {
        guard shell.capabilities.contains("settingsNavigation") else { return settingsSurface }
        guard presentation?.kind == .settings, let page = presentation?.page, settingsNavigation?.page == page else { return nil }
        let devices = page == "remote" && settingsDevices != nil
        let mcp = page == "connectors" && settingsMCP != nil
        let style = web?.overrideUserInterfaceStyle
        return ConsoleSettings(section: page, theme: style == .dark ? "dark" : style == .light ? "light" : "system",
                               hosted: !devices && !mcp, nativeDevices: devices, nativeMCP: mcp, canvas: nil)
    }

    private func perform(_ action: String, in domain: String, token: String) {
        guard let web, documentActive, parent?.awaitingDocumentCommit == false, Console.isPage(web.url) else { return }
        if shell.capabilities.contains(domain), let document = shell.documentID {
            Task {
                guard shell.documentID == document else { return }
                _ = await shell.dispatch(action, in: domain, data: ["token": token], web: web)
            }
        } else if let channel = Self.legacyPresentationDomains.first(where: { $0.value == domain })?.key {
            web.callAsyncJavaScript("return window[channel]?.perform(token, action)",
                arguments: ["channel": channel, "token": token, "action": action], in: nil, in: .page, completionHandler: nil)
        }
    }

    func documentDidCommit() {
        reset()
        documentActive = true
    }

    func reset() {
        documentActive = false
        shell.reset()
        transferToken = nil
        setAppearance(mode: nil, rgb: nil)
        accountID = nil
        accountScope = nil
        pendingHistory = nil
        pendingCatalog = nil
        cloudChats = []
        pendingWorkspaces = nil
        presentation = nil
        skills = nil
        settingsSurface = nil
        settingsNavigation = nil
        settingsDevices = nil
        settingsMCP = nil
        workspaces = .waiting
        hostedGlass?.update(nil)
        jump?.native = false
        jump?.action = nil
        jump?.anchor = nil
        parent?.setComposer(nil)
        menuCovered = false
        webModal = false
        updateWebBacking()
        setChatHeader(nil)
        showSkillsBar(nil)
        showSettings()
        canSwipe = false
        menuBounds = nil
        menuButton?.showsMenuAsPrimaryAction = false
        setCatalog(nil)
        showWelcome(false)
    }

    @objc private func updateTransparency() {
        guard let web, Console.isPage(web.url) else { return }
        let opaque = UIAccessibility.isReduceTransparencyEnabled || web.traitCollection.accessibilityContrast == .high
        web.callAsyncJavaScript("document.documentElement.toggleAttribute('data-ios-opaque', opaque)",
            arguments: ["opaque": opaque], in: nil, in: .defaultClient,
            completionHandler: nil)
    }

    func showWelcome(_ visible: Bool) {
        guard let parent else { return }
        if !visible {
            welcome?.willMove(toParent: nil)
            welcome?.view.removeFromSuperview()
            welcome?.removeFromParent()
            welcome = nil
            parent.conversationView.accessibilityElementsHidden = drawer != nil || settingsCoversPage
        } else if welcome == nil {
            drawer?.settle(open: false, animated: false)
            let host = UIHostingController(rootView: WelcomeScreen { [weak parent] method in parent?.beginSignIn(method: method) })
            host.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
            parent.addChild(host)
            host.view.translatesAutoresizingMaskIntoConstraints = false
            parent.view.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.topAnchor.constraint(equalTo: parent.view.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor),
                host.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor)
            ])
            host.didMove(toParent: parent)
            welcome = host
            parent.conversationView.accessibilityElementsHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: host.view)
        }
        layoutControls()
    }

    private func setCatalog(_ catalog: ConsoleCatalog?) {
        if model?.catalog.account != catalog?.account || model?.catalog.scope != catalog?.scope {
            drawer?.settle(open: false, animated: false)
            model = nil
            catalogID = nil
        }
        if let catalog {
            if let model { model.catalog = catalog }
            else {
                let id = UUID()
                catalogID = id
                model = NavigationModel(catalog, cloudChats: cloudChats.filter { $0.id.account == catalog.account },
                    workspaces: workspaces.account == catalog.account ? workspaces : .waiting,
                    workspaceAction: { [weak self] action in
                        if self?.catalogID == id { self?.perform(.workspace(action)) }
                    }, openCloudChat: { [weak self] chat in
                        if self?.catalogID == id { self?.perform(.cloudChat(chat)) }
                    }) { [weak self] account in
                        guard let self, catalogID == id, let web else { return }
                        if shell.capabilities.contains("workspaces") {
                            guard workspaces.account == account, workspaces.offersRefresh, let scope = workspaces.scope else { return }
                            _ = await shell.dispatch("refreshDevices", in: "workspaces", data: ["account": account, "scope": scope], web: web)
                        } else {
                            _ = try? await web.callAsyncJavaScript("return await window.consoleWorkspacesV1?.refreshDevices(account)",
                                arguments: ["account": account], in: nil, contentWorld: .page)
                        }
                    }
            }
        }
        settings?.rootView.identity = catalog?.identity
        layoutControls()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        drawer == nil && welcome == nil && parent?.presentedViewController == nil && model != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edge, let web, let otherView = other.view else { return false }
        // Give a drag starting on the left edge to the sidebar. WebKit keeps
        // its other gestures, including navigation from the opposite edge.
        return other is UIPanGestureRecognizer && otherView.isDescendant(of: web)
    }

    @objc private func panFromEdge(_ gesture: UIScreenEdgePanGestureRecognizer) {
        let distance = gesture.translation(in: parent?.view).x
        switch gesture.state {
        case .began:
            edgeDrawer = openDrawer()
            edgeDrawer?.track(openingDistance: distance)
        case .changed: edgeDrawer?.track(openingDistance: distance)
        case .ended, .cancelled, .failed:
            edgeDrawer?.finishOpening(gesture)
            edgeDrawer = nil
        default: break
        }
    }

    private func openNavigation() {
        guard let drawer = openDrawer() else { return }
        if model?.workspaces.inWorkspace == true {
            drawer.showWorkspaces()
        }
        drawer.settle(open: true)
    }

    private func openDrawer() -> SidebarDrawer? {
        guard let parent, let web, let model, parent.presentedViewController == nil,
              drawer == nil, welcome == nil, !shell.capabilities.contains("sidebar") || canSwipe else { return nil }
        parent.view.endEditing(true)
        let host = SidebarDrawer(model: model, conversation: parent.conversationView, perform: { [weak self, weak model] action in
            guard let self, let model, self.model === model else { return }
            self.perform(.sidebar(model.catalog.account, action))
        }) { [weak self] in
            guard let self, let drawer else { return }
            drawer.willMove(toParent: nil)
            drawer.view.removeFromSuperview()
            drawer.removeFromParent()
            self.drawer = nil
            self.parent?.conversationView.accessibilityElementsHidden = self.welcome != nil || self.settingsCoversPage
            let target: UIView? = self.settings?.view ?? self.skillsBar?.view ??
                (self.menuButton?.isHidden == false ? self.menuButton : web)
            UIAccessibility.post(notification: .screenChanged, argument: target)
        }
        host.overrideUserInterfaceStyle = menuButton?.overrideUserInterfaceStyle ?? .unspecified
        drawer = host
        parent.addChild(host)
        host.view.frame = parent.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        host.view.layoutIfNeeded()
        parent.conversationView.accessibilityElementsHidden = true
        return host
    }

    private enum DrawerAction {
        case cloudChat(ConsoleCloudChat.ID)
        case workspace(ConsoleWorkspaces.Action)
        case sidebar(String, ConsoleCatalog.Action)
    }

    private func perform(_ action: DrawerAction) {
        guard !acting, let web, Console.isPage(web.url), let model else { return }
        let source = drawer
        let command: String
        let domain, operation: String
        var arguments: [String: Any]
        let closesDrawer: Bool
        switch action {
        case let .cloudChat(id):
            guard model.catalog.account == id.account, cloudChats.contains(where: { $0.id == id }) else { return }
            domain = "cloudHistory"
            operation = "open"
            command = "window.consoleCloudHistoryV1?.open(account, session)"
            arguments = ["account": id.account, "session": id.session]
            closesDrawer = source != nil
        case let .workspace(action):
            domain = "workspaces"
            let project: ConsoleWorkspaces.Project.ID
            arguments = [:]
            switch action {
            case let .newConversation(id):
                project = id
                operation = "newConversation"
                command = "window.consoleWorkspacesV1?.newConversation(project)"
                closesDrawer = source != nil
            case let .openConversation(id, session):
                project = id
                operation = "openConversation"
                arguments["session"] = session
                command = "window.consoleWorkspacesV1?.openConversation(project, session)"
                closesDrawer = source != nil
            case let .showMore(id):
                project = id
                operation = "showMore"
                command = "window.consoleWorkspacesV1?.showMore(project)"
                closesDrawer = false
            }
            guard project.account == model.catalog.account else { return }
            let scope = ["account": project.account, "channel": project.channel, "root": project.root]
            if shell.capabilities.contains(domain) {
                guard let owner = workspaces.scope, owner == model.catalog.scope else { return }
                arguments.merge(scope) { current, _ in current }
                arguments["scope"] = owner
            }
            else { arguments["project"] = scope }
        case let .sidebar(account, shortcut):
            domain = "sidebar"
            operation = shortcut.id
            command = "window.consoleSidebarV1?.perform(account, shortcut)"
            arguments = ["account": account]
            if shell.capabilities.contains(domain) {
                guard model.catalog.account == account, model.catalog.action(shortcut.id) != nil, let scope = model.catalog.scope else { return }
                arguments["scope"] = scope
            } else { arguments["shortcut"] = shortcut.id }
            closesDrawer = source != nil && shortcut != .retry
        }
        acting = true
        if closesDrawer { source?.holdConversation() }
        Task {
            defer { acting = false }
            guard self.model === model else { return }
            let handled: Bool
            if shell.capabilities.contains(domain) {
                handled = await shell.dispatch(operation, in: domain, data: arguments, web: web)
            } else {
                handled = (try? await web.callAsyncJavaScript("return \(command) ?? false",
                    arguments: arguments, in: nil, contentWorld: .page)) as? Bool == true
            }
            if handled && closesDrawer {
                _ = try? await web.callAsyncJavaScript("await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))",
                    arguments: [:], in: nil, contentWorld: .page)
            }
            guard source === drawer else { return }
            if handled {
                if closesDrawer { source?.settle(open: false) }
            } else if let drawer, drawer.presentedViewController == nil {
                drawer.releaseConversation()
                let alert = UIAlertController(title: String(localized: "This item is no longer available."), message: nil, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                drawer.present(alert, animated: true)
            }
        }
    }
}

extension ConsoleNavigation: WKScriptMessageHandlerWithReply {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard documentActive, let parent, !parent.awaitingDocumentCommit, message.webView === web, message.frameInfo.isMainFrame,
              Console.isPage(message.frameInfo.request.url), Console.isPage(web?.url),
              let request = message.body as? [String: Any] else {
            replyHandler(nil, "Unavailable")
            return
        }
        Task {
            do { replyHandler(try await parent.historyCache(request), nil) }
            catch { replyHandler(nil, error.localizedDescription) }
        }
    }
}
