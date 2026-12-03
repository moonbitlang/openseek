import SwiftUI
import WebKit

@MainActor final class ConsoleNavigation: NSObject, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private weak var parent: ConsoleController?
    private weak var web: WKWebView?
    private var menuButton: UIButton?
    private var menuBounds: CGRect?
    private var composerGlass: UIVisualEffectView?
    private var hostedGlass: ConsoleHostedGlass?
    private var pageCanvas: UIColor?
    private var underPage: UIColor?
    private var composerLayout: (leading: NSLayoutConstraint, bottom: NSLayoutConstraint,
                                 width: NSLayoutConstraint, height: NSLayoutConstraint)?
    private var settings: UIHostingController<ConsoleSettingsScreen>?
    private let settingsViewport = UIView()
    private var skillsBar: UIHostingController<ConsoleSkillsBar>?
    private var settingsCoversPage: Bool { settings?.rootView.page.showsWebContent == false }
    private var welcome: UIHostingController<WelcomeScreen>?
    private var drawer: SidebarDrawer?
    private weak var edgeDrawer: SidebarDrawer?
    private lazy var edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(panFromEdge(_:)))
    private var model: NavigationModel?
    private var acting = false

    func attach(to parent: ConsoleController, web: WKWebView) {
        self.parent = parent
        self.web = web
        if let container = web.superview {
            let button = ConsoleMenuButton(action: UIAction { [weak self] _ in self?.openNavigation() })
            container.addSubview(button)
            menuButton = button
        }
        if #available(iOS 26.0, *), let container = web.superview {
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.cornerConfiguration = .uniformCorners(radius: 22)
            glass.isUserInteractionEnabled = false
            glass.accessibilityIdentifier = "composer.glass"
            glass.isHidden = true
            glass.translatesAutoresizingMaskIntoConstraints = false
            container.insertSubview(glass, belowSubview: web)
            composerGlass = glass
            hostedGlass = ConsoleHostedGlass(web: web, container: container)
            let safe = parent.inputViewport
            let layout = (leading: glass.leftAnchor.constraint(equalTo: safe.leftAnchor),
                          bottom: glass.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
                          width: glass.widthAnchor.constraint(equalToConstant: 0),
                          height: glass.heightAnchor.constraint(equalToConstant: 0))
            composerLayout = layout
            NSLayoutConstraint.activate([layout.leading, layout.bottom, layout.width, layout.height])
        }
        edge.edges = .left
        edge.delegate = self
        edge.isEnabled = false
        parent.view.addGestureRecognizer(edge)
        NotificationCenter.default.addObserver(self, selector: #selector(updateTransparency),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        web.registerForTraitChanges([UITraitAccessibilityContrast.self], target: self, action: #selector(updateTransparency))
        guard let url = Bundle.main.url(forResource: "ConsoleNavigation", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let cssURL = Bundle.main.url(forResource: "ConsoleMobile", withExtension: "css"),
              let css = try? String(contentsOf: cssURL, encoding: .utf8),
              let surfacesURL = Bundle.main.url(forResource: "ConsoleSurfaces", withExtension: "js"),
              let surfaces = try? String(contentsOf: surfacesURL, encoding: .utf8),
              let options = try? JSONSerialization.data(withJSONObject: ["style": css, "nativeMenu": menuButton != nil,
                  "glassMenu": composerGlass != nil, "hostedGlass": hostedGlass != nil]) else { return }
        let script = "((mobile) => {\n" + surfaces + "\n" + source + "\n})(" + String(decoding: options, as: UTF8.self) + ");"
        let scripts = web.configuration.userContentController
        scripts.add(self, contentWorld: .defaultClient, name: "consoleNavigation")
        scripts.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.webView === web, parent?.awaitingDocumentCommit == false,
              Console.isPage(message.frameInfo.request.url), let page = web?.url, Console.isPage(page),
              let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
        if event == "ready" || event == "loading" {
            guard let href = body["href"] as? String, let rendered = URL(string: href),
                  Console.isPage(rendered), rendered.path(percentEncoded: true) == page.path(percentEncoded: true) else { return }
            if event == "ready" {
                updateTransparency()
                parent?.consoleDidRenderPage(page, unavailable: body["unavailable"] as? String, chat: body["chat"] as? Bool == true)
            } else {
                parent?.showLoading(for: page, inline: body["inline"] as? Bool == true)
            }
            return
        }
        if event == "login", let visible = body["visible"] as? Bool {
            if visible { parent?.retireAccountIfSignedOut() }
            showWelcome(visible)
            return
        }
        if event == "composer" {
            updateComposer(body["data"] as? [String: Any])
            return
        }
        if event == "transferBackdrop" {
            hostedGlass?.captureBackdrop(for: body["token"] as? String)
            return
        }
        if event == "glass", let hostedGlass {
            let data = (body["data"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            hostedGlass.update(data.flatMap { try? JSONDecoder().decode(ConsoleHostedGlass.Placement.self, from: $0) })
            updateWebBacking()
            return
        }
        if event == "panel" {
            let data = (body["data"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            switch body["mode"] as? String {
            case "settings", "toolbar":
                showSettings(data.flatMap { try? JSONDecoder().decode(ConsoleSettings.self, from: $0) })
                showSkillsBar(nil)
            case "list", "detail":
                showSkillsBar(data.flatMap { try? JSONDecoder().decode(ConsoleSkillsBar.Page.self, from: $0) })
                showSettings(nil)
            default:
                showSettings(nil)
                showSkillsBar(nil)
            }
            return
        }
        guard event == "open" || event == "update" else { return }
        if event == "update" {
            switch body["theme"] as? String {
            case "dark": web?.overrideUserInterfaceStyle = .dark
            case "light": web?.overrideUserInterfaceStyle = .light
            default: web?.overrideUserInterfaceStyle = .unspecified
            }
            if let rgb = body["canvas"] as? [CGFloat], rgb.count == 3 {
                pageCanvas = UIColor(red: rgb[0]/255, green: rgb[1]/255, blue: rgb[2]/255, alpha: 1)
            } else { pageCanvas = nil }
            updateWebBacking()
        }
        guard let data = body["data"] as? [String: Any],
              let json = try? JSONSerialization.data(withJSONObject: data),
              let catalog = try? JSONDecoder().decode(ConsoleCatalog.self, from: json) else {
            resetCatalog(dismissDrawer: !acting)
            if event == "open" { perform("webSidebar", nil) }
            return
        }
        if let model { model.catalog = catalog }
        else {
            model = NavigationModel(catalog) { [weak web = self.web] in
                _ = try? await web?.callAsyncJavaScript("return await window.consoleRefreshWorkspaces?.()",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
            }
        }
        if event == "open" {
            openNavigation()
            return
        }
        edge.isEnabled = body["canSwipe"] as? Bool == true
        if let menuButton {
            let commands = body["commands"] as? [String] ?? []
            if commands != (menuButton.menu?.children.map(\.title) ?? []) {
                let actions = commands.map { title in
                    UIAction(title: title) { [weak self] _ in self?.perform("header", title) }
                }
                menuButton.menu = actions.isEmpty ? nil : UIMenu(children: actions)
                menuButton.accessibilityHint = actions.isEmpty ? nil : String(localized: "Touch and hold for conversation actions.")
            }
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
                switch body["theme"] as? String {
                case "dark": menuButton.overrideUserInterfaceStyle = .dark
                case "light": menuButton.overrideUserInterfaceStyle = .light
                default: menuButton.overrideUserInterfaceStyle = .unspecified
                }
            } else { menuBounds = nil }
            layoutControls()
        }
        if !acting && !edge.isEnabled && menuBounds == nil { drawer?.settle(open: false) }
    }

    func layoutControls() {
        guard let web else { return }
        hostedGlass?.layout()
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
        menuButton?.isHidden = menuBounds == nil
        if let menuBounds {
            menuButton?.frame = web.convert(menuBounds.offsetBy(dx: inset.left, dy: inset.top), to: menuButton?.superview)
        }
    }

    private func updateComposer(_ data: [String: Any]?) {
        guard let glass = composerGlass, let layout = composerLayout else { return }
        if let data, let x = data["x"] as? CGFloat, let bottom = data["bottom"] as? CGFloat,
           let width = data["width"] as? CGFloat, let height = data["height"] as? CGFloat,
           let rgb = data["color"] as? [CGFloat], rgb.count == 3 {
            layout.leading.constant = x
            layout.bottom.constant = -bottom
            layout.width.constant = width
            layout.height.constant = height
            let color = UIColor(red: rgb[0]/255, green: rgb[1]/255, blue: rgb[2]/255, alpha: 1)
            parent?.setComposerCanvas(color, dialogDim: data["dialogDim"] as? CGFloat)
            glass.overrideUserInterfaceStyle = data["theme"] as? String == "dark" ? .dark : .light
            glass.isHidden = false
        } else if !glass.isHidden {
            glass.isHidden = true
            parent?.setComposerCanvas(nil)
        }
        updateWebBacking()
    }

    private func updateWebBacking() {
        guard #available(iOS 26.0, *), let web else { return }
        parent?.hostedGlassCanvas = hostedGlass?.canvasColor
        let transparent = composerGlass?.isHidden == false || hostedGlass?.needsTransparentWeb == true
        let fill: UIColor? = transparent ? .clear : pageCanvas
        guard underPage != fill else { return }
        underPage = fill
        web.underPageBackgroundColor = fill
    }

    func updateTransferKeyboard(moving: Bool, visible: Bool) {
        guard hostedGlass != nil, let web, Console.isPage(web.url) else { return }
        web.callAsyncJavaScript("window.consoleTransferKeyboard?.(moving, visible)",
            arguments: ["moving": moving, "visible": visible], in: nil, in: .defaultClient, completionHandler: nil)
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
            self?.web?.callAsyncJavaScript("return window.consoleSkillsAction?.(id)", arguments: ["id": id],
                in: nil, in: .defaultClient, completionHandler: nil)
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
        skillsBar?.overrideUserInterfaceStyle = page.theme == "dark" ? .dark : page.theme == "light" ? .light : .unspecified
        layoutControls()
    }

    private func showSettings(_ page: ConsoleSettings?) {
        guard let parent else { return }
        guard let page else {
            guard let settings else { return }
            settings.willMove(toParent: nil)
            settings.view.removeFromSuperview()
            settings.removeFromParent()
            settingsViewport.removeFromSuperview()
            self.settings = nil
            parent.conversationView.accessibilityElementsHidden = drawer != nil || welcome != nil
            return
        }
        let screen = ConsoleSettingsScreen(page: page, overview: { [weak self] in
            self?.web?.callAsyncJavaScript("window.consoleSettingsOverview?.()", arguments: [:],
                in: nil, in: .defaultClient, completionHandler: nil)
        }, perform: { [weak self] id in
            self?.web?.callAsyncJavaScript("return window.consoleSettingsAction?.(id)", arguments: ["id": id],
                in: nil, in: .defaultClient, completionHandler: nil)
        }) { [weak self] id, value in
            self?.web?.callAsyncJavaScript("return window.consoleArchiveFilter?.(id, value)", arguments: ["id": id, "value": value],
                in: nil, in: .defaultClient, completionHandler: nil)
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

    func reset() {
        hostedGlass?.update(nil)
        updateComposer(nil)
        showSkillsBar(nil)
        showSettings(nil)
        resetCatalog()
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
            resetCatalog()
            let host = UIHostingController(rootView: WelcomeScreen { [weak parent] method in parent?.beginSignIn(method: method) })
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
    }

    private func resetCatalog(dismissDrawer: Bool = true) {
        model = nil
        menuBounds = nil
        menuButton?.isHidden = true
        edge.isEnabled = false
        if dismissDrawer { drawer?.settle(open: false, animated: false) }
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
        if model?.catalog.inWorkspace == true {
            drawer.showWorkspaces()
        }
        drawer.settle(open: true)
    }

    private func openDrawer() -> SidebarDrawer? {
        guard let parent, let web, let model, parent.presentedViewController == nil,
              drawer == nil, welcome == nil else { return nil }
        parent.view.endEditing(true)
        let host = SidebarDrawer(model: model, conversation: parent.conversationView, perform: { [weak self] action, id in
            self?.perform(action, id)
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

    private func perform(_ action: String, _ id: String?) {
        guard !acting, let web else { return }
        acting = true
        let source = drawer
        let closesDrawer = source != nil && action != "more" && action != "retry"
        if closesDrawer { source?.holdConversation() }
        Task {
            defer { acting = false }
            let result = try? await web.callAsyncJavaScript(
                """
                const handled = window.consoleNavigationAction?.(action, id) ?? false;
                if (handled && closesDrawer) {
                    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                }
                return handled;
                """,
                arguments: ["action": action, "id": id ?? "", "closesDrawer": closesDrawer], in: nil, contentWorld: .defaultClient)
            guard source === drawer else { return }
            if result as? Bool == true {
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
