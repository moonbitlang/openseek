import SwiftUI
import WebKit

@MainActor final class ConsoleNavigation: NSObject, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private weak var parent: ConsoleController?
    private weak var web: WKWebView?
    private lazy var shell: ConsoleMobileShell = {
        var domains: Set<String> = ["page", "account", "cloudHistory", "sidebar", "workspaces", "appearance",
            "chatHeader", "transcript", "workspacePanel", "documentToolbar", "skills", "settingsNavigation", "settingsAppearance", "settingsDevices",
            "settingsMCP", "presentation", "settingsGeneral", "settingsEngine", "settingsData", "skillsContent", "schedules",
            "recovery", "transfers", "apiSetup", "deviceDialogs", "projectPicker", "questions", "notifications", "contextMenu"]
        if hostedGlass != nil { domains.insert("hostedSurfaces") }
        if web != nil && parent?.composer.web === web { domains.formUnion(["composer", "composerControls"]) }
        return ConsoleMobileShell(offering: domains)
    }()
    private var transferToken: String?
    private var transferKeyboard = (moving: false, visible: false)
    private var presentation: Presentation?
    private var skills: ConsoleSkillsBar.Page?
    private var jump: ConsoleTranscriptButton?
    private var conversationExposed: Bool {
        presentation?.kind == Presentation.Kind.none
    }
    private var menuButton: UIButton?
    private var chatHeaderBackdrop: ConsoleChatHeaderBackdrop?
    private var chatWorkspaceButton: ConsoleChatWorkspaceButton?
    private var chatActionsButton: ConsoleChatActionsButton?
    private var chatHeader: ChatHeaderMenu?
    private var workspacePanel: ConsoleWorkspacePanel?
    private var workspaceBody: UIHostingController<ConsoleWorkspaceBody>?
    private var workspaceQueue = ConsoleFormQueue()
    private weak var workspaceConfirmationAlert: UIAlertController?
    private var presentedConfirmation: (token: String, dialog: ConsoleWorkspacePanel.Confirmation)?
    private var hostedGlass: ConsoleHostedGlass?
    private var pageCanvas: UIColor?
    private var underPage: UIColor?
    private var webDialogID: String?
    private var settings: UIHostingController<ConsoleSettingsScreen>?
    private var settingsNavigation: ConsoleSettingsNavigation?
    private var settingsForm: ConsoleSettingsForm?
    private let settingsViewport = UIView()
    private var skillsBar: UIHostingController<ConsoleSkillsBar>?
    private var toolScreen: UIHostingController<ConsoleToolScreen>?
    private var recovery: UIHostingController<ConsoleRecovery>?
    private var tool: (domain: MobileCommand.Control, form: ConsoleToolForm)?
    private var toolQueue = ConsoleFormQueue()
    private var question: QuestionSession?
    private var notifications: UIHostingController<ConsoleNotifications>?
    private var contextMenu: UIAlertController?
    private var toolCoversPage: Bool {
        settings?.rootView.showsWebContent == false ||
            skillsBar?.rootView.content != nil ||
            toolScreen != nil ||
            workspaceBody != nil
    }
    private var welcome: UIHostingController<WelcomeScreen>?
    private var drawer: SidebarDrawer?
    private weak var edgeDrawer: SidebarDrawer?
    private lazy var edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(panFromEdge(_:)))
    private var model: NavigationModel?
    private var catalogID: UUID?
    private var history: History?
    private var archiveNotice: UIButton? {
        didSet { oldValue?.removeFromSuperview() }
    }
    private var accountID: String?
    private var accountScope: String?
    private var pendingHistory: History?
    private var pendingCatalog: ConsoleCatalog?
    private var pendingWorkspaces: ConsoleWorkspaces?
    private var workspaces = ConsoleWorkspaces.waiting
    private var acting = false
    private var documentActive = false

    func attach(to parent: ConsoleController, web: WKWebView) {
        self.parent = parent
        self.web = web
        parent.documentBar.presenter = parent
        parent.documentBar.send = { [weak self] token, id, value, done in
            guard let self else { done(false); return }
            sendControl(.documentToolbar, token: token, id: id, value: value, completion: done)
        }
        parent.documentBar.setLayout = { [weak self] _ in
            self?.parent?.workspaceBar.setDocumentBarVisible(self?.parent?.documentBar.isHidden == false)
            self?.syncToolbarWebLayout()
        }
        parent.workspaceBar.send = { [weak self] token, id, value, done in
            guard let self else { done(false); return }
            sendControl(.workspacePanel, token: token, id: id, value: value, completion: done)
        }
        parent.workspaceBar.onVisibilityChanged = { [weak self] in
            self?.syncToolbarWebLayout()
        }
        if let container = web.superview {
            let button = ConsoleMenuButton(action: UIAction { [weak self] _ in self?.openNavigation() })
            container.addSubview(button)
            menuButton = button
            let headerBackdrop = ConsoleChatHeaderBackdrop()
            container.addSubview(headerBackdrop)
            chatHeaderBackdrop = headerBackdrop
            let workspaceButton = ConsoleChatWorkspaceButton(action: UIAction { [weak self] _ in
                guard let self, let menu = self.chatHeader,
                      let panel = menu.actions.first(where: { $0.id == "panel" }),
                      self.drawer == nil, self.conversationExposed,
                      self.chatWorkspaceButton?.isHidden == false,
                      self.parent?.awaitingDocumentCommit == false,
                      let web = self.web, Console.isPage(web.url) else { return }
                self.sendControl(.chatHeader, token: menu.token, id: panel.id)
            })
            container.addSubview(workspaceButton)
            chatWorkspaceButton = workspaceButton
            let actionsButton = ConsoleChatActionsButton()
            container.addSubview(actionsButton)
            chatActionsButton = actionsButton
            jump = ConsoleTranscriptButton(web: web, container: container) { [weak self] token in
                guard let self, conversationExposed, jump?.action?.token == token,
                      let web = self.web, documentActive, self.parent?.awaitingDocumentCommit == false,
                      Console.isPage(web.url) else { return }
                shell.send(.jumpToLatest(token: token), web: web)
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
        scripts.addScriptMessageHandler(self, contentWorld: .page, name: "consoleHistoryCache")
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == ConsoleMobileShell.channel, documentActive, message.frameInfo.isMainFrame,
              let web, message.webView === web, parent?.awaitingDocumentCommit == false,
              Console.isPage(message.frameInfo.request.url), Console.isPage(web.url) else { return }
        shell.receive(message.body, in: web, didNegotiate: { [weak self] in
            guard let self, !shell.capabilities.contains("page") else { return }
            // A partial shell without page state leaves loading and recovery to the web UI.
            updateTransparency()
            parent?.consoleDidRender()
        }, deliver: { [weak self] type, domain, payload in
            self?.receive(type, domain: domain, payload: payload)
        })
    }

    private func setAppearance(mode: String?, rgb: [CGFloat]?) {
        let style: UIUserInterfaceStyle = mode == "dark" ? .dark : mode == "light" ? .light : .unspecified
        web?.overrideUserInterfaceStyle = style
        parent?.composer.setAppearance(style)
        parent?.questionBar.overrideUserInterfaceStyle = style
        parent?.documentBar.overrideUserInterfaceStyle = style
        parent?.workspaceBar.overrideUserInterfaceStyle = style
        workspaceBody?.overrideUserInterfaceStyle = style
        workspaceConfirmationAlert?.overrideUserInterfaceStyle = style
        notifications?.overrideUserInterfaceStyle = style
        contextMenu?.overrideUserInterfaceStyle = style
        menuButton?.overrideUserInterfaceStyle = style
        chatHeaderBackdrop?.overrideUserInterfaceStyle = style
        chatWorkspaceButton?.overrideUserInterfaceStyle = style
        chatActionsButton?.overrideUserInterfaceStyle = style
        skillsBar?.overrideUserInterfaceStyle = style
        toolScreen?.overrideUserInterfaceStyle = style
        recovery?.overrideUserInterfaceStyle = style
        settings?.overrideUserInterfaceStyle = style
        welcome?.overrideUserInterfaceStyle = style
        drawer?.overrideUserInterfaceStyle = style
        archiveNotice?.overrideUserInterfaceStyle = style
        jump?.style = style
        pageCanvas = rgb.flatMap { $0.count == 3 ? UIColor(red: $0[0]/255, green: $0[1]/255, blue: $0[2]/255, alpha: 1) : nil }
        parent?.setPageCanvas(pageCanvas)
        updateWebBacking()
    }

    private func receive(_ type: String, domain: String, payload: Any?) {
        guard let page = web?.url, let route = Self.route(type, domain: domain, payload: payload) else { return }
        switch route {
        case .signedOut: parent?.retireAccountIfSignedOut()
        case .focus(let token): parent?.composer.revealEnd(token: token)
        case .backdrop(let token):
            transferToken = token
            hostedGlass?.captureBackdrop(for: token)
            if token != nil { updateTransferKeyboard(moving: transferKeyboard.moving, visible: transferKeyboard.visible) }
        case .openDrawer(let account, let scope):
            if let model, account == model.catalog.account, scope == model.catalog.scope { openNavigation() }
        case .authorize(let token, let url):
            if token == settings?.rootView.mcp?.token, settingsNavigation?.page == "connectors" { parent?.openConsoleLink(url) }
        case .appearance(let state): setAppearance(mode: state?.mode.rawValue, rgb: state?.rgb)
        case .composer(let state): parent?.setComposer(state)
        case .controls(let state): parent?.composer.applyControls(state)
        case .hosted(let placement):
            hostedGlass?.update(placement)
            updateWebBacking()
        case .page(let rendered): receivePage(rendered, at: page)
        case .account(let id, let scope, let cleared):
            // Without Page, a transition out of a known account can recover a
            // lost signedOut event. The initial null during startup cannot.
            if !shell.capabilities.contains("page"), accountID != nil, cleared { parent?.retireAccountIfSignedOut() }
            setAccount(id, scope: scope)
        case .history(let history):
            guard let history else {
                pendingHistory = nil
                setHistory(nil)
                return
            }
            if !shell.capabilities.contains("account") || history.account == accountID { setHistory(history) }
            else { pendingHistory = history }
        case .sidebar(let catalog): receiveCatalog(catalog)
        case .workspaces(let state):
            guard let state else {
                pendingWorkspaces = nil
                setWorkspaces(nil)
                return
            }
            if state.account == accountID && state.scope == accountScope { setWorkspaces(state) }
            else { pendingWorkspaces = state }
        case .presentation(let next):
            if presentation?.presentationId != next?.presentationId {
                clearPresentationControls()
            }
            presentation = next
            updatePresentation()
            updateWebDialog(next)
        default:
            if let scope = (payload as? [String: Any])?["presentationId"] as? String {
                guard scope == presentation?.presentationId else { return }
                receivePresentationState(domain, payload)
            } else {
                receivePresentationState(domain, nil)
            }
        }
    }
}

// All controls below are retired together on a presentation change or reset.
private extension ConsoleNavigation {
    func clearPresentationControls() {
        parent?.documentBar.apply(nil)
        workspacePanel = nil
        workspaceQueue = ConsoleFormQueue()
        parent?.workspaceBar.apply(nil, documentBarVisible: false)
        hideWorkspaceBody()
        dismissWorkspaceConfirmation()
        hideRecovery()
        jump?.action = nil
        setChatHeader(nil)
        skills = nil
        tool = nil
        toolQueue = ConsoleFormQueue()
        setQuestion(nil)
        showNotifications(nil)
        showContextMenu(nil)
        settingsNavigation = nil
        settingsForm = nil
    }

    func receivePresentationState(_ domain: String, _ payload: Any?) {
        switch domain {
        case "workspacePanel" where presentation?.kind == .workspacePanel:
            setWorkspacePanel(Self.decode(ConsoleWorkspacePanel.self, payload))
        case "documentToolbar" where conversationExposed ||
            (presentation?.kind == .workspacePanel && ["file", "diff"].contains(presentation?.page)):
            parent?.documentBar.isInteractive = presentation?.isWebOverlay != true
            parent?.documentBar.apply(Self.decode(ConsoleDocument.self, payload))
            parent?.workspaceBar.setDocumentBarVisible(parent?.documentBar.isHidden == false)
        case "questions" where conversationExposed:
            setQuestion(Self.decode(ConsoleQuestions.self, payload))
        case "notifications":
            showNotifications(Self.decode(ConsoleNotifications.Panel.self, payload))
        case "contextMenu" where conversationExposed ||
            (presentation?.kind == .workspacePanel && ["files", "search", "changes", "file", "diff"].contains(presentation?.page)):
            showContextMenu(Self.decode(ConsoleContextMenu.self, payload))
        case "recovery" where conversationExposed:
            setTool(.recovery, payload)
            showRecovery()
        case "transcript":
            jump?.action = Self.decode(ConsoleTranscriptButton.Action.self, payload)
        case "chatHeader":
            setChatHeader(Self.decode(ChatHeaderMenu.self, payload))
        case "skills":
            skills = Self.decode(ConsoleSkillsBar.Page.self, payload)
            showSkillsBar(currentSkills)
        case "skillsContent" where presentation?.kind == .skills:
            setTool(.skillsContent, payload)
            showSkillsBar(currentSkills)
        case "schedules", "transfers", "apiSetup", "deviceDialogs", "projectPicker":
            guard presentation?.kind.rawValue == domain, let control = MobileCommand.Control(rawValue: domain) else { return }
            setTool(control, payload)
            showToolScreen()
        case "settingsNavigation":
            settingsNavigation = Self.decode(ConsoleSettingsNavigation.self, payload)
            showSettings()
        case "settingsGeneral" where presentation?.page == "general",
             "settingsData" where presentation?.page == "data",
             "settingsEngine" where presentation?.page == "engine":
            guard let control = MobileCommand.Control(rawValue: domain) else { return }
            setTool(control, payload)
            settingsForm = tool.map { .tool($0.domain, $0.form) }
            showSettings()
        case "settingsAppearance" where presentation?.page == "appearance":
            settingsForm = Self.decode(ConsoleSettingsAppearance.self, payload).map(ConsoleSettingsForm.appearance)
            showSettings()
        case "settingsDevices" where presentation?.page == "remote":
            settingsForm = Self.decode(ConsoleSettingsDevices.self, payload).map(ConsoleSettingsForm.devices)
            showSettings()
        case "settingsMCP" where presentation?.page == "connectors":
            settingsForm = Self.decode(ConsoleSettingsMCP.self, payload).map(ConsoleSettingsForm.mcp)
            showSettings()
        default: break
        }
    }

    func updatePresentation() {
        if !conversationExposed && !acting { drawer?.settle(open: false) }
        showWorkspaceBody()
        showWorkspaceConfirmation()
        showToolScreen()
        showSkillsBar(currentSkills)
        showSettings()
        layoutControls()
    }

    var currentSkills: ConsoleSkillsBar.Page? {
        guard presentation?.kind == .skills, let skills else { return nil }
        if let page = presentation?.page, page != (skills.list == nil ? "detail" : "list") { return nil }
        return skills
    }
}

extension ConsoleNavigation {
    private func receivePage(_ rendered: RenderedPage?, at page: URL) {
        guard let rendered else {
            showWelcome(false)
            parent?.showLoading(for: page)
            return
        }
        guard rendered.url.path(percentEncoded: true) == page.path(percentEncoded: true) else { return }
        let state = rendered.state
        switch state {
        case .crashed:
            if shell.capabilities.contains("recovery") {
                parent?.showError(url: page)
            } else {
                reset()
                parent?.consoleDidRender()
            }
        case .loading:
            if welcome != nil { showWelcome(false) }
            parent?.showLoading(for: page, inline: rendered.inline)
        case .ready, .chat, .signIn, .unavailable:
            if state == .signIn { parent?.retireAccountIfSignedOut() }
            if (welcome != nil) != (state == .signIn) { showWelcome(state == .signIn) }
            updateTransparency()
            parent?.consoleDidRenderPage(page, unavailable: state == .unavailable ? rendered.reason : nil,
                                         chat: state == .chat)
        }
    }

    private func setAccount(_ id: String?, scope: String?) {
        guard accountID != id || accountScope != scope else { return }
        shell.cancelRequests(in: ["cloudHistory", "sidebar", "workspaces"])
        accountID = id
        accountScope = scope
        if shell.capabilities.contains("cloudHistory") {
            setHistory(pendingHistory?.account == id ? pendingHistory : nil)
            pendingHistory = nil
        }
        if shell.capabilities.contains("workspaces") {
            setWorkspaces(pendingWorkspaces?.account == id && pendingWorkspaces?.scope == scope ? pendingWorkspaces : nil)
            pendingWorkspaces = nil
        }
        let catalog = pendingCatalog?.account == id && pendingCatalog?.scope == scope ? pendingCatalog : nil
        pendingCatalog = nil
        setCatalog(catalog)
    }

    private func receiveCatalog(_ catalog: ConsoleCatalog?) {
        if let catalog, accountID != catalog.account || accountScope != catalog.scope { pendingCatalog = catalog }
        else {
            pendingCatalog = nil
            setCatalog(catalog)
        }
    }

    private func setHistory(_ next: History?) {
        let previousUndo = history?.undo
        if let selected = history?.chats.first(where: \.current)?.id, let next,
           next.account == selected.account, !next.chats.contains(where: { $0.id == selected || $0.current }) {
            drawer?.settle(open: false)
        }
        history = next
        if let model {
            model.cloudChats = next?.account == model.catalog.account ? next?.chats ?? [] : []
            model.historyLabels = next?.account == model.catalog.account ? next?.labels : nil
        }
        guard next?.undo != previousUndo else { return }
        archiveNotice = nil
        guard let id = next?.undo, id.account == next?.account, id.account == accountID,
              let labels = next?.labels else { return }
        var config = UIButton.Configuration.consoleButton()
        config.buttonSize = .large
        config.image = UIImage(systemName: "arrow.uturn.backward")
        config.imagePadding = 10
        config.title = labels.undo
        config.subtitle = labels.archived
        let button = UIButton(type: .system)
        button.configuration = config
        button.accessibilityIdentifier = "navigation.undoArchive"
        button.addAction(UIAction { [weak self] action in
            guard let self, let button = action.sender as? UIButton, button === archiveNotice,
                  history?.undo == id, accountID == id.account, let web, Console.isPage(web.url) else { return }
            archiveNotice = nil
            shell.send(.history(id, .undo), web: web)
        }, for: .primaryActionTriggered)
        button.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        button.translatesAutoresizingMaskIntoConstraints = false
        archiveNotice = button
        placeArchiveNotice()
        UIAccessibility.post(notification: .announcement, argument: labels.archived + ", " + labels.undo)
    }

    // The drawer is accessibility-modal, so keep Undo inside it until dismissal.
    private func placeArchiveNotice() {
        guard let button = archiveNotice, let parent, let host = drawer?.view ?? parent.view else { return }
        button.removeFromSuperview()
        host.addSubview(button)
        let position = drawer == nil
            ? button.bottomAnchor.constraint(equalTo: parent.questionBar.view.topAnchor, constant: -8)
            : button.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor, constant: 60)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            button.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -32),
            position
        ])
    }

    private func setWorkspaces(_ state: ConsoleWorkspaces?) {
        workspaces = state ?? .waiting
        if let model { model.workspaces = workspaces.account == model.catalog.account ? workspaces : .waiting }
    }

    func layoutControls() {
        guard let web else { return }
        let showChat = conversationExposed &&
            parent?.documentBar.isHidden == true &&
            parent?.workspaceBar.isHidden == true
        hostedGlass?.layout()
        jump?.covered = !showChat || welcome != nil || drawer != nil || parent?.awaitingDocumentCommit != false
        jump?.layout()
        if let skillsBar, let parent {
            let frame = parent.view.safeAreaLayoutGuide.layoutFrame
            skillsBar.view.frame = skillsBar.rootView.content != nil ? parent.view.bounds :
                CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: skillsBar.rootView.page.height)
        }
        if let host = settings, let view = parent?.view {
            // Only the toolbar intercepts touches over a hosted editor. Keep the
            // NavigationStack at screen size throughout its push and pop animations.
            var visible = view.bounds
            if host.rootView.showsWebContent { visible.size.height = view.safeAreaInsets.top + 56 }
            settingsViewport.frame = visible
            host.view.frame = view.bounds
        }
        edge.isEnabled = showChat && model != nil && welcome == nil
        menuButton?.isHidden = model == nil || welcome != nil || !showChat
        let hasActions = chatHeader?.actions.isEmpty == false && welcome == nil && showChat
        let panelAction = chatHeader?.actions.first { $0.id == "panel" }
        let hasWorkspace = hasActions && panelAction != nil
        chatHeaderBackdrop?.isHidden = !hasActions
        chatHeaderBackdrop?.showsDivider = hasWorkspace
        chatWorkspaceButton?.isHidden = !hasWorkspace
        if let panelAction {
            chatWorkspaceButton?.accessibilityLabel = panelAction.title
        }
        chatActionsButton?.isHidden = !hasActions
        let size = ConsoleNavigator.headerButtonSize
        let frame = CGRect(x: 12, y: ConsoleNavigator.headerTopInset, width: size, height: size)
        menuButton?.frame = web.convert(frame, to: menuButton?.superview)
        if hasWorkspace {
            let slotWidth = size - 2
            let capsuleWidth = slotWidth * 2
            let capsuleX = max(12 + size + 8, web.bounds.width - 12 - capsuleWidth)
            let capsuleFrame = CGRect(x: capsuleX, y: ConsoleNavigator.headerTopInset, width: capsuleWidth, height: size)
            let workspaceFrame = CGRect(x: capsuleX, y: ConsoleNavigator.headerTopInset, width: slotWidth, height: size)
            let actionsFrame = CGRect(x: capsuleX + slotWidth, y: ConsoleNavigator.headerTopInset, width: slotWidth, height: size)
            chatHeaderBackdrop?.frame = web.convert(capsuleFrame, to: chatHeaderBackdrop?.superview)
            chatWorkspaceButton?.frame = web.convert(workspaceFrame, to: chatWorkspaceButton?.superview)
            chatActionsButton?.frame = web.convert(actionsFrame, to: chatActionsButton?.superview)
        } else {
            let actionsX = max(12 + size + 8, web.bounds.width - 12 - size)
            let actionsFrame = CGRect(x: actionsX, y: ConsoleNavigator.headerTopInset, width: size, height: size)
            chatHeaderBackdrop?.frame = web.convert(actionsFrame, to: chatHeaderBackdrop?.superview)
            chatActionsButton?.frame = web.convert(actionsFrame, to: chatActionsButton?.superview)
        }
    }

    // Keep the chat viewport stable. Only the workspace and document surfaces need
    // room for the native 46pt bar, and horizontal drags belong to those surfaces.
    private func syncToolbarWebLayout() {
        parent?.updateComposerLayout()
        let docHeight = parent?.documentBar.isHidden == false ? ConsoleDocumentBar.barHeight : 0
        let workspaceHeight = parent?.workspaceBar.isHidden == false ? ConsoleWorkspaceBar.barHeight : 0
        let barHeight = max(docHeight, workspaceHeight)
        web?.allowsBackForwardNavigationGestures = barHeight == 0
        layoutControls()
        guard let web, let id = shell.documentID, Console.isPage(web.url) else { return }
        web.callAsyncJavaScript("""
            if (window.consoleMobileShellV2?.documentId !== id) return;
            const root = document.documentElement;
            cancelAnimationFrame(root.clearDocumentToolbar);
            if (barHeight > 0) {
                root.style.setProperty('--workspace-toolbar-height', barHeight + 'px');
            }
            if (docHeight > 0) {
                root.style.setProperty('--document-toolbar-height', docHeight + 'px');
                root.dataset.documentToolbar = 'compact';
            } else if (barHeight > 0) {
                root.style.removeProperty('--document-toolbar-height');
                delete root.dataset.documentToolbar;
            } else {
                // The null snapshot precedes the panel's DOM update. Let it
                // render before restoring the shared controls.
                root.clearDocumentToolbar = requestAnimationFrame(() => {
                    root.style.removeProperty('--workspace-toolbar-height');
                    root.style.removeProperty('--document-toolbar-height');
                    delete root.dataset.documentToolbar;
                });
            }
            """, arguments: ["id": id, "docHeight": docHeight, "barHeight": barHeight], in: nil, in: .page)
    }

    // A web presentation can be a popover or a modal. Only the latter dims
    // the document inside WebKit's safe-area frame.
    private func updateWebDialog(_ next: Presentation?) {
        webDialogID = nil
        updateWebBacking()
        guard let next, next.kind == .web else { return }
        // The presentation may arrive just before showModal() runs.
        let checkDialog = """
            await new Promise(resolve => requestAnimationFrame(resolve));
            return document.querySelector('dialog:modal')?.id ?? null;
            """
        web?.callAsyncJavaScript(checkDialog, arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, presentation?.presentationId == next.presentationId,
                  case .success(let id as String) = result else { return }
            webDialogID = id
            updateWebBacking()
        }
    }

    private func updateWebBacking() {
        guard let web else { return }
        let traits = web.traitCollection
        if presentation?.kind == .settings ||
            (presentation?.kind == .workspacePanel && ConsoleWorkspacePanel.rendersNativeBody(for: presentation?.page)) ||
            webDialogID == "session-import-dialog" {
            parent?.presentationCanvas = UIColor.systemGroupedBackground.resolvedColor(with: traits)
        } else if webDialogID != nil {
            // Matches the 50% black backdrop in ConsoleMobile.css.
            parent?.presentationCanvas = UIColor(white: traits.userInterfaceStyle == .dark ? 0 : 0.5, alpha: 1)
        } else {
            parent?.presentationCanvas = hostedGlass?.canvasColor
        }
        guard #available(iOS 26.0, *) else { return }
        let transparent = hostedGlass?.needsTransparentWeb == true
        let fill: UIColor? = transparent ? .clear : pageCanvas
        guard underPage != fill else { return }
        underPage = fill
        web.underPageBackgroundColor = fill
    }

    func updateTransferKeyboard(moving: Bool, visible: Bool) {
        transferKeyboard = (moving, visible)
        guard let token = transferToken, let web, Console.isPage(web.url) else { return }
        shell.send(.keyboard(token: token, moving: moving, visible: visible), web: web)
    }

    private static func chatHeaderSymbol(_ id: String) -> UIImage? {
        switch id {
        case "panel": UIImage(systemName: "folder")
        case "overview": UIImage(systemName: "clock")
        case "export": UIImage(systemName: "square.and.arrow.up")
        case "terminal": UIImage(systemName: "terminal")
        default: nil
        }
    }

    private func setChatHeader(_ menu: ChatHeaderMenu?) {
        guard chatHeader != menu, let chatActionsButton else { return }
        defer { layoutControls() }
        chatHeader = menu
        guard let menu, !menu.actions.isEmpty else {
            chatActionsButton.menu = nil
            return
        }
        let actions = menu.actions.map { item in
            UIAction(
                title: item.title,
                image: Self.chatHeaderSymbol(item.id),
                identifier: UIAction.Identifier(item.id)
            ) { [weak self] _ in
                guard let self, self.chatHeader?.token == menu.token, self.drawer == nil,
                      self.conversationExposed,
                      self.chatActionsButton?.isHidden == false, self.parent?.awaitingDocumentCommit == false,
                      let web = self.web, Console.isPage(web.url) else { return }
                self.sendControl(.chatHeader, token: menu.token, id: item.id)
            }
        }
        chatActionsButton.menu = UIMenu(children: actions)
    }

    private func setWorkspacePanel(_ next: ConsoleWorkspacePanel?) {
        workspacePanel = next
        if next == nil {
            workspaceQueue = ConsoleFormQueue()
        }
        parent?.workspaceBar.isInteractive = presentation?.isWebOverlay != true && next?.confirmation == nil
        parent?.workspaceBar.apply(next, documentBarVisible: parent?.documentBar.isHidden == false)
        showWorkspaceBody()
        showWorkspaceConfirmation()
    }

    private func configureWorkspaceQueue(scope: String) {
        workspaceQueue.submit = { [weak self] id, value, done in
            guard let self, self.presentation?.presentationId == scope,
                  let activeToken = self.workspacePanel?.token else { done(false); return }
            self.sendControl(.workspacePanel, token: activeToken, id: id, value: value, completion: done)
        }
    }

    private func workspaceToolForm(panel: ConsoleWorkspacePanel, scope: String) -> ConsoleToolForm? {
        guard let page = panel.contentPage else { return nil }
        return ConsoleToolForm(page: page, domain: .workspacePanel, perform: { [weak self] id in
            guard let self, self.workspacePanel?.token == panel.token else { return }
            self.workspaceQueue.enqueue(id)
        }, edit: { [weak self] id, value in
            guard let self, self.presentation?.presentationId == scope else { return }
            self.workspaceQueue.enqueue(id, value: value)
        })
    }

    private func hideWorkspaceBody() {
        guard let workspaceBody else { return }
        workspaceBody.willMove(toParent: nil)
        workspaceBody.view.removeFromSuperview()
        workspaceBody.removeFromParent()
        self.workspaceBody = nil
        web?.accessibilityElementsHidden = recovery != nil
    }

    private func showWorkspaceBody() {
        guard let parent, let web,
              presentation?.kind == .workspacePanel,
              let scope = presentation?.presentationId,
              ConsoleWorkspacePanel.rendersNativeBody(for: presentation?.page),
              let panel = workspacePanel else {
            hideWorkspaceBody()
            return
        }
        configureWorkspaceQueue(scope: scope)
        let body = ConsoleWorkspaceBody(
            list: panel.list,
            content: workspaceToolForm(panel: panel, scope: scope),
            perform: { [weak self] id in
                guard let self, self.workspacePanel?.token == panel.token else { return }
                self.parent?.workspaceBar.endEditing(true)
                self.workspaceQueue.enqueue(id)
            }
        )
        if let workspaceBody {
            workspaceBody.rootView = body
            return
        }
        let host = UIHostingController(rootView: body)
        host.overrideUserInterfaceStyle = web.overrideUserInterfaceStyle
        parent.addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        parent.conversationView.insertSubview(host.view, belowSubview: parent.workspaceBar)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: parent.workspaceBar.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: parent.conversationView.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: parent.conversationView.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: parent.conversationView.bottomAnchor)
        ])
        web.accessibilityElementsHidden = true
        host.didMove(toParent: parent)
        workspaceBody = host
    }

    private func dismissWorkspaceConfirmation() {
        workspaceConfirmationAlert?.dismiss(animated: false)
        workspaceConfirmationAlert = nil
        presentedConfirmation = nil
    }

    private func showWorkspaceConfirmation() {
        guard let parent, presentation?.kind == .workspacePanel,
              let panel = workspacePanel, let dialog = panel.confirmation else {
            dismissWorkspaceConfirmation()
            return
        }
        if let current = presentedConfirmation,
           current.token == panel.token,
           current.dialog == dialog,
           workspaceConfirmationAlert?.presentingViewController != nil {
            return
        }
        dismissWorkspaceConfirmation()
        guard parent.presentedViewController == nil, drawer == nil, welcome == nil else { return }
        let alert = UIAlertController(title: dialog.title, message: dialog.message, preferredStyle: .alert)
        alert.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        for item in dialog.actions {
            let style: UIAlertAction.Style = if item.danger {
                .destructive
            } else if item.id == "cancel" {
                .cancel
            } else {
                .default
            }
            let action = UIAlertAction(title: item.label, style: style) { [weak self] _ in
                self?.presentedConfirmation = nil
                self?.sendControl(.workspacePanel, token: panel.token, id: item.id)
            }
            action.isEnabled = item.enabled
            alert.addAction(action)
        }
        presentedConfirmation = (panel.token, dialog)
        workspaceConfirmationAlert = alert
        parent.present(alert, animated: true)
    }

    private func setTool(_ domain: MobileCommand.Control, _ payload: Any?) {
        guard let page = Self.decode(ConsoleToolPage.self, payload), let scope = presentation?.presentationId else {
            tool = nil
            toolQueue = ConsoleFormQueue()
            return
        }
        toolQueue.submit = { [weak self] id, value, done in
            guard let self, let tool = self.tool, self.presentation?.presentationId == scope,
                  tool.domain == domain else { done(false); return }
            sendControl(domain, token: tool.form.page.token, id: id, value: value, completion: done)
        }
        let form = ConsoleToolForm(page: page, domain: domain, perform: { [weak self] id in
            guard let self, self.tool?.form.page.token == page.token else { return }
            toolQueue.enqueue(id)
        }, edit: { [weak self] id, value in
            guard let self, self.presentation?.presentationId == scope, self.tool?.domain == domain else { return }
            toolQueue.enqueue(id, value: value)
        })
        tool = (domain, form)
    }

    private func sendControl(_ domain: MobileCommand.Control, token: String, id: String, value: String? = nil,
                             completion: ((Bool) -> Void)? = nil) {
        guard let web, documentActive, Console.isPage(web.url), parent?.awaitingDocumentCommit == false else {
            completion?(false)
            return
        }
        let command: MobileCommand = value.map { .edit(domain, token: token, id: id, value: $0) }
            ?? .control(domain, token: token, id: id)
        shell.send(command, web: web, completion: completion)
    }

    private func setQuestion(_ panel: ConsoleQuestions?) {
        if question?.request != panel?.request || panel?.items.isEmpty == true {
            question?.resetEdits()
        }
        guard let panel, let step = panel.items.first else {
            question = nil
            parent?.questionBar.rootView = ConsoleQuestionBar()
            return
        }
        if let question, question.request == panel.request {
            question.update(panel, step: step)
            return
        }
        let session = QuestionSession(panel, step: step)
        session.queue.submit = { [weak self, weak session] id, value, done in
            guard let self, let session, question === session else { done(false); return }
            sendControl(.questions, token: session.token, id: id, value: value, completion: done)
        }
        question = session
        parent?.questionBar.rootView = ConsoleQuestionBar(session: session)
    }

    private func showNotifications(_ panel: ConsoleNotifications.Panel?) {
        guard let parent, let panel, !panel.items.isEmpty else {
            notifications?.willMove(toParent: nil)
            notifications?.view.removeFromSuperview()
            notifications?.removeFromParent()
            notifications = nil
            return
        }
        let content = ConsoleNotifications(panel: panel) { [weak self] id in
            self?.sendControl(.notifications, token: panel.token, id: id)
        }
        if let notifications, notifications.rootView.panel.corner == panel.corner {
            notifications.rootView = content
            parent.view.bringSubviewToFront(notifications.view)
            return
        }
        if notifications != nil { showNotifications(nil) }
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        host.safeAreaRegions = []
        host.sizingOptions = .intrinsicContentSize
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        parent.addChild(host)
        parent.view.addSubview(host.view)
        let area = parent.view.safeAreaLayoutGuide
        let width = host.view.widthAnchor.constraint(equalTo: area.widthAnchor, constant: -24)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width, host.view.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            panel.corner.hasSuffix("left")
                ? host.view.leftAnchor.constraint(equalTo: area.leftAnchor, constant: 12)
                : host.view.rightAnchor.constraint(equalTo: area.rightAnchor, constant: -12),
            panel.corner.hasPrefix("top")
                ? host.view.topAnchor.constraint(equalTo: area.topAnchor, constant: 60)
                : host.view.bottomAnchor.constraint(equalTo: parent.questionBar.view.topAnchor, constant: -8)
        ])
        host.didMove(toParent: parent)
        notifications = host
    }

    private func showContextMenu(_ panel: ConsoleContextMenu?) {
        contextMenu?.dismiss(animated: false)
        contextMenu = nil
        guard let panel, let parent else { return }
        let perform: (String) -> Void = { [weak self] id in
            self?.sendControl(.contextMenu, token: panel.token, id: id)
        }
        guard parent.presentedViewController == nil, drawer == nil, welcome == nil else {
            perform("cancel")
            return
        }
        let menu = UIAlertController(title: panel.title, message: nil, preferredStyle: .actionSheet)
        menu.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        for item in panel.items {
            let action = UIAlertAction(title: item.label, style: .default) { _ in perform(item.id) }
            action.isEnabled = item.enabled
            menu.addAction(action)
        }
        menu.addAction(UIAlertAction(title: panel.copy.label, style: .default) { [weak self] _ in
            self?.sendControl(.contextMenu, token: panel.token, id: panel.copy.id) { accepted in
                if accepted { UIPasteboard.general.string = panel.title }
            }
        })
        menu.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in perform("cancel") })
        if let popover = menu.popoverPresentationController {
            popover.sourceView = parent.view
            popover.sourceRect = CGRect(origin: parent.view.center, size: .zero)
            popover.permittedArrowDirections = []
        }
        contextMenu = menu
        parent.present(menu, animated: true)
    }

    private func hideRecovery() {
        guard let recovery else { return }
        recovery.willMove(toParent: nil)
        recovery.view.removeFromSuperview()
        recovery.removeFromParent()
        self.recovery = nil
        web?.accessibilityElementsHidden = false
    }

    private func showRecovery() {
        guard let parent, let web, let container = web.superview, let tool, tool.domain == .recovery else {
            hideRecovery()
            return
        }
        let screen = ConsoleRecovery(content: tool.form)
        if let recovery { recovery.rootView = screen; return }
        let host = UIHostingController(rootView: screen)
        parent.addChild(host)
        container.insertSubview(host.view, aboveSubview: web)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: web.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: web.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: web.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: web.trailingAnchor)
        ])
        host.overrideUserInterfaceStyle = web.overrideUserInterfaceStyle
        web.accessibilityElementsHidden = true
        host.didMove(toParent: parent)
        recovery = host
    }

    private func showToolScreen() {
        guard let parent else { return }
        defer { parent.conversationView.accessibilityElementsHidden = toolCoversPage || drawer != nil || welcome != nil }
        guard let tool, tool.domain.rawValue == presentation?.kind.rawValue else {
            toolScreen?.willMove(toParent: nil)
            toolScreen?.view.removeFromSuperview()
            toolScreen?.removeFromParent()
            toolScreen = nil
            return
        }
        let screen = ConsoleToolScreen(content: tool.form)
        if let toolScreen { toolScreen.rootView = screen; return }
        let host = UIHostingController(rootView: screen)
        parent.addChild(host)
        host.view.frame = parent.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.accessibilityViewIsModal = true
        host.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        parent.view.insertSubview(host.view, aboveSubview: parent.conversationView)
        host.didMove(toParent: parent)
        toolScreen = host
    }

    private func showSkillsBar(_ page: ConsoleSkillsBar.Page?) {
        guard let parent else { return }
        defer { parent.conversationView.accessibilityElementsHidden = toolCoversPage || drawer != nil || welcome != nil }
        guard let page else {
            guard let skillsBar else { return }
            skillsBar.willMove(toParent: nil)
            skillsBar.view.removeFromSuperview()
            skillsBar.removeFromParent()
            self.skillsBar = nil
            return
        }
        let content = tool?.domain == .skillsContent ? tool?.form : nil
        let bar = ConsoleSkillsBar(page: page, content: content) { [weak self] id in
            guard let self, skillsBar?.rootView.page.token == page.token else { return }
            sendControl(.skills, token: page.token, id: id)
        }
        if let skillsBar {
            skillsBar.rootView = bar
        } else {
            let host = UIHostingController(rootView: bar)
            host.view.backgroundColor = .clear
            parent.addChild(host)
            parent.view.insertSubview(host.view, aboveSubview: parent.conversationView)
            host.didMove(toParent: parent)
            skillsBar = host
        }
        skillsBar?.safeAreaRegions = content == nil ? [] : .all
        skillsBar?.view.accessibilityViewIsModal = content != nil
        skillsBar?.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
        layoutControls()
    }

    private func showSettings() {
        guard let parent else { return }
        guard presentation?.kind == .settings, let navigation = settingsNavigation,
              navigation.page == presentation?.page else {
            guard let settings else { return }
            settings.willMove(toParent: nil)
            settings.view.removeFromSuperview()
            settings.removeFromParent()
            settingsViewport.removeFromSuperview()
            self.settings = nil
            parent.conversationView.accessibilityElementsHidden = toolCoversPage || drawer != nil || welcome != nil
            return
        }
        let target = settingsForm?.target
        let screen = ConsoleSettingsScreen(navigation: navigation, identity: model?.catalog.identity,
                                          nativeForm: settingsForm, navigate: { [weak self] id in
            guard let self, self.settings?.rootView.navigation.token == navigation.token,
                  self.settingsNavigation?.token == navigation.token else { return }
            sendControl(.settingsNavigation, token: navigation.token, id: id)
        }) { [weak self] id in
            guard let self, let target, let visible = self.settings?.rootView.nativeForm?.target,
                  visible == target else { return }
            if let tool, tool.domain == target.domain { tool.form.perform(id) }
            else { sendControl(target.domain, token: target.token, id: id) }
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
        settings?.view.accessibilityViewIsModal = !screen.showsWebContent
        parent.conversationView.accessibilityElementsHidden = !screen.showsWebContent || drawer != nil || welcome != nil
        settings?.overrideUserInterfaceStyle = web?.overrideUserInterfaceStyle ?? .unspecified
    }

    func documentDidCommit() {
        reset()
        documentActive = true
    }

    func reset() {
        documentActive = false
        shell.reset()
        transferToken = nil
        webDialogID = nil
        setAppearance(mode: nil, rgb: nil)
        accountID = nil
        accountScope = nil
        pendingHistory = nil
        pendingCatalog = nil
        setHistory(nil)
        pendingWorkspaces = nil
        presentation = nil
        clearPresentationControls()
        workspaces = .waiting
        hostedGlass?.update(nil)
        parent?.setComposer(nil)
        updateWebBacking()
        showSkillsBar(nil)
        showToolScreen()
        showSettings()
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
            parent.conversationView.accessibilityElementsHidden = drawer != nil || toolCoversPage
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
                let current = history?.account == catalog.account ? history : nil
                model = NavigationModel(catalog, cloudChats: current?.chats ?? [],
                    workspaces: workspaces.account == catalog.account ? workspaces : .waiting,
                    workspaceAction: { [weak self] action in
                        if self?.catalogID == id { self?.perform(.workspace(action)) }
                    }, openCloudChat: { [weak self] chat in
                        if self?.catalogID == id { self?.perform(.cloudChat(chat)) }
                    }) { [weak self] account in
                        guard let self, catalogID == id, let web else { return }
                        guard workspaces.account == account, workspaces.offersRefresh, let scope = workspaces.scope else { return }
                        _ = await shell.dispatch(.refreshDevices(account: account, scope: scope), web: web)
                    }
                model?.historyLabels = current?.labels
                model?.editCloudChat = { [weak self] chat, action in
                    guard let self, catalogID == id, accountID == chat.account,
                          history?.chats.contains(where: { $0.id == chat && $0.editable == true }) == true,
                          let web, Console.isPage(web.url) else { return }
                    shell.send(.history(chat, action), web: web)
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
              drawer == nil, welcome == nil, conversationExposed else { return nil }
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
            self.placeArchiveNotice()
            self.parent?.conversationView.accessibilityElementsHidden = self.welcome != nil || self.toolCoversPage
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
        placeArchiveNotice()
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
        let input: MobileCommand
        let closesDrawer: Bool
        switch action {
        case let .cloudChat(id):
            guard model.catalog.account == id.account, model.cloudChats.contains(where: { $0.id == id }) else { return }
            input = .open(id)
            closesDrawer = source != nil
        case let .workspace(action):
            guard action.project.account == model.catalog.account else { return }
            guard let scope = workspaces.scope, scope == model.catalog.scope else { return }
            input = .workspace(action, scope: scope)
            if case .showMore = action { closesDrawer = false } else { closesDrawer = source != nil }
        case let .sidebar(account, shortcut):
            guard model.catalog.account == account, model.catalog.action(shortcut.id) != nil else { return }
            input = .sidebar(shortcut, account: account, scope: model.catalog.scope)
            closesDrawer = source != nil && shortcut != .retry
        }
        acting = true
        if closesDrawer { source?.holdConversation() }
        Task {
            defer { acting = false }
            guard self.model === model else { return }
            let handled = await shell.dispatch(input, web: web)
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
