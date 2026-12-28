import AuthenticationServices
import SwiftUI
import UIKit
import WebKit

@MainActor final class ConsoleController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let navigation = ConsoleNavigation()
    private let locationBridge: ConsoleLocation
    private let web: WKWebView
    let conversationView = UIView()
    let documentBar = ConsoleDocumentBar()
    let workspaceBar = ConsoleWorkspaceBar()
    var workspaceCovered = false
    private var canvasObservation: NSKeyValueObservation?
    let composer = ConsoleComposer()
    let questionBar = UIHostingController(rootView: ConsoleQuestionBar())
    private var pageCanvas: UIColor?
    var presentationCanvas: UIColor? {
        didSet { if presentationCanvas != oldValue { paintCanvas() } }
    }
    let inputViewport = UIView()
    private lazy var keyboardLimit = inputViewport.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor)
    private lazy var resizeWebForKeyboard = questionBar.view.bottomAnchor.constraint(equalTo: inputViewport.bottomAnchor)
    private lazy var webAboveComposer = questionBar.view.bottomAnchor.constraint(equalTo: composer.topAnchor)
    private let launchRabbit = LaunchRabbitView()
    private var isLaunching = true
    private let indicator = UIActivityIndicatorView(style: .medium)
    private let statusCover = UIView()
    private var previousScreen: UIView?
    private let statusText = UILabel()
    private let recovery = UIStackView()
    private var slowLoad: Task<Void, Never>?
    let accountWeb: WKWebView
    private var account: String?
    private var restoringCookieAccount = false
    private var archiveNavigation: WKNavigation?
    private var pendingNavigation: WKNavigation?
    private var failedPage: URL?
    private var restoringPage: URL?
    private var unavailablePage: URL?
    private enum Document {
        case html(String)
        case archive(preservingHistory: Bool)
    }
    private var awaitingDocumentPolicy: (url: URL, navigation: WKNavigation)?
    private var queuedDocument: (url: URL, content: Document)?
    private var preparingArchive = false
    private(set) var awaitingDocumentCommit = false
    private var signIn: SignIn?
    private var downloads: [WKDownload: (temporaryFile: URL, filename: String)] = [:]
    private let lastPageKey = "console.lastPage"
    private let pageDefaults: UserDefaults
    private let openExternalURL: (URL) -> Void

    convenience init() { self.init(websiteDataStore: .default(), pageDefaults: .standard) }

    init(
        websiteDataStore: WKWebsiteDataStore,
        pageDefaults: UserDefaults,
        locationProvider: ConsoleLocationProviding? = nil,
        openExternalURL: @escaping (URL) -> Void = { UIApplication.shared.open($0) }
    ) {
        self.pageDefaults = pageDefaults
        self.locationBridge = ConsoleLocation(provider: locationProvider)
        self.openExternalURL = openExternalURL
        let config = WKWebViewConfiguration()
        config.websiteDataStore = websiteDataStore
        let storage = WKWebViewConfiguration()
        storage.websiteDataStore = config.websiteDataStore
        if let url = Bundle.main.url(forResource: "ConsoleHistoryCache", withExtension: "js"),
           let script = try? String(contentsOf: url, encoding: .utf8) {
            storage.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                forMainFrameOnly: true, in: .defaultClient))
        }
        accountWeb = WKWebView(frame: .zero, configuration: storage)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        config.applicationNameForUserAgent = "SeekMoonIOS/\(version) SeekMoonMobileShell/2"
        web = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            web.isOpaque = false
            web.backgroundColor = .clear
        }
        #if DEBUG
        web.isInspectable = true
        #endif
        conversationView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(conversationView)
        web.translatesAutoresizingMaskIntoConstraints = false
        conversationView.addSubview(web)
        documentBar.translatesAutoresizingMaskIntoConstraints = false
        conversationView.addSubview(documentBar)
        workspaceBar.translatesAutoresizingMaskIntoConstraints = false
        conversationView.addSubview(workspaceBar)
        documentBar.pagingBar.translatesAutoresizingMaskIntoConstraints = false
        conversationView.addSubview(documentBar.pagingBar)
        inputViewport.translatesAutoresizingMaskIntoConstraints = false
        inputViewport.isUserInteractionEnabled = false
        conversationView.insertSubview(inputViewport, belowSubview: web)
        addChild(questionBar)
        questionBar.safeAreaRegions = []
        questionBar.sizingOptions = .intrinsicContentSize
        questionBar.view.backgroundColor = .clear
        questionBar.view.translatesAutoresizingMaskIntoConstraints = false
        conversationView.addSubview(questionBar.view)
        questionBar.didMove(toParent: self)
        addChild(composer.accessories)
        conversationView.addSubview(composer)
        composer.accessories.didMove(toParent: self)
        composer.web = web
        composer.attachmentPicker.presenter = self
        composer.viewport = inputViewport
        navigation.attach(to: self, web: web)
        locationBridge.attach(to: self, web: web)
        // The input viewport follows the keyboard while the page canvas
        // continues behind its transparent margins.
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let restingBottom = inputViewport.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        restingBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            conversationView.topAnchor.constraint(equalTo: view.topAnchor),
            conversationView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            conversationView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            conversationView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            documentBar.topAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.topAnchor),
            documentBar.leadingAnchor.constraint(equalTo: web.leadingAnchor),
            documentBar.trailingAnchor.constraint(equalTo: web.trailingAnchor),
            workspaceBar.topAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.topAnchor),
            workspaceBar.leadingAnchor.constraint(equalTo: web.leadingAnchor),
            workspaceBar.trailingAnchor.constraint(equalTo: web.trailingAnchor),
            documentBar.pagingBar.centerXAnchor.constraint(equalTo: web.centerXAnchor),
            documentBar.pagingBar.bottomAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            web.topAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.topAnchor),
            web.leadingAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.trailingAnchor),
            inputViewport.topAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.topAnchor),
            inputViewport.leadingAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.leadingAnchor),
            inputViewport.trailingAnchor.constraint(equalTo: conversationView.safeAreaLayoutGuide.trailingAnchor),
            questionBar.view.topAnchor.constraint(equalTo: web.bottomAnchor),
            questionBar.view.leadingAnchor.constraint(equalTo: inputViewport.leadingAnchor),
            questionBar.view.trailingAnchor.constraint(equalTo: inputViewport.trailingAnchor),
            composer.leadingAnchor.constraint(equalTo: inputViewport.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: inputViewport.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: inputViewport.bottomAnchor),
            restingBottom
        ])
        resizeWebForKeyboard.isActive = true
        for event in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardVisibilityChanged(_:)), name: event, object: nil)
        }
        for event in [UIResponder.keyboardDidChangeFrameNotification, UIResponder.keyboardDidHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidSettle(_:)), name: event, object: nil)
        }
        canvasObservation = web.observe(\.underPageBackgroundColor, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.paintCanvas() }
        }

        statusCover.backgroundColor = .systemBackground
        statusCover.accessibilityIdentifier = "console.loading"
        statusCover.accessibilityViewIsModal = true
        statusCover.frame = view.bounds
        statusCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(statusCover)
        let retry = UIButton(type: .system)
        retry.setTitle(String(localized: "Retry"), for: .normal)
        retry.addAction(UIAction { [weak self] _ in self?.loadPage(self?.failedPage) }, for: .touchUpInside)
        let home = UIButton(type: .system)
        home.setTitle(String(localized: "Open Cloud"), for: .normal)
        home.addAction(UIAction { [weak self] _ in self?.loadPage(Console.home) }, for: .touchUpInside)
        retry.configuration = .consoleButton()
        home.configuration = .consoleButton()
        recovery.spacing = 20
        [retry, home].forEach(recovery.addArrangedSubview)
        statusText.numberOfLines = 0
        statusText.textAlignment = .center
        statusText.textColor = .label
        statusText.font = .preferredFont(forTextStyle: .body)
        statusText.adjustsFontForContentSizeCategory = true
        let status = UIStackView(arrangedSubviews: [launchRabbit, indicator, statusText, recovery])
        status.axis = .vertical
        status.spacing = 12
        status.alignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        statusCover.addSubview(status)
        let safe = statusCover.safeAreaLayoutGuide
        NSLayoutConstraint.activate([status.centerYAnchor.constraint(equalTo: statusCover.centerYAnchor),
                                     status.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
                                     status.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24)])
        NotificationCenter.default.addObserver(self, selector: #selector(rememberPage), name: UIApplication.didEnterBackgroundNotification, object: nil)
        let saved = pageDefaults.url(forKey: lastPageKey)
        let destination = saved.flatMap { Console.isPage($0) ? $0 : nil } ?? Console.home
        restoringPage = destination == Console.home ? nil : destination
        showLoading(for: destination)
        // This fixed local document opens WebKit's existing first-party storage.
        // No console scripts or network request are needed to show the login buttons.
        accountWeb.navigationDelegate = self
        accountWeb.loadHTMLString(Self.accountDocument, baseURL: destination)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        composer.updateTextLayout()
        navigation.layoutControls()
    }

    func setComposer(_ state: ConsoleComposer.State?) {
        composer.apply(state)
        updateComposerLayout()
    }

    // These two snapshots can arrive in either order during a file transition.
    func updateComposerLayout() {
        let visible = !workspaceCovered && documentBar.isHidden && workspaceBar.isHidden && composer.state?.covered == false
        guard webAboveComposer.isActive != visible else { return }
        composer.isHidden = !visible
        if visible {
            resizeWebForKeyboard.isActive = false
            webAboveComposer.isActive = true
        } else {
            composer.editor.resignFirstResponder()
            webAboveComposer.isActive = false
            resizeWebForKeyboard.isActive = true
        }
    }

    func setPageCanvas(_ color: UIColor?) {
        pageCanvas = color
        paintCanvas()
    }

    @objc private func keyboardVisibilityChanged(_ notification: Notification) {
        guard let window = view.window, window.isKeyWindow else { return }
        if let screen = notification.object as? UIScreen, screen !== window.windowScene?.screen { return }
        navigation.updateTransferKeyboard(moving: true, visible: keyboardLimit.isActive)
        // WebKit's accessory can leave the guide above the home indicator
        // after hiding. Only a visible keyboard limits the resting viewport.
        let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        let onScreen = end.map { window.windowScene?.screen.coordinateSpace.bounds.intersects($0) == true } ?? false
        keyboardLimit.isActive = notification.name != UIResponder.keyboardWillHideNotification && onScreen
        view.layoutIfNeeded()
    }

    @objc private func keyboardDidSettle(_ notification: Notification) {
        guard let window = view.window, window.isKeyWindow else { return }
        if let screen = notification.object as? UIScreen, screen !== window.windowScene?.screen { return }
        navigation.updateTransferKeyboard(moving: false, visible: keyboardLimit.isActive)
    }

    private func paintCanvas() {
        // A read-only chat still needs the page theme behind its toolbar and in the safe areas.
        let color = presentationCanvas ?? pageCanvas ?? web.underPageBackgroundColor ?? .systemBackground
        let fill = color.cgColor.alpha > 0 ? color : .systemBackground
        conversationView.backgroundColor = fill
        view.backgroundColor = fill
    }

    func loadLocalHTML(_ html: String, at url: URL) {
        requestDocument(.html(html), at: url)
    }

    static let accountDocument = """
        <!doctype html><html data-seekmoon-account><head>
        <meta name="color-scheme" content="light dark">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'">
        </head><body></body></html>
        """

    @objc private func rememberPage() {
        if let page = web.url, Console.isPage(page),
           var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) {
            parts.query = nil
            parts.fragment = nil
            let missing = page.path(percentEncoded: true) == unavailablePage?.path(percentEncoded: true)
            pageDefaults.set(missing ? Console.home : parts.url, forKey: lastPageKey)
        }
    }

    func consoleDidRenderPage(_ page: URL, unavailable reason: String?, chat: Bool) {
        let restored = page.path(percentEncoded: true) == restoringPage?.path(percentEncoded: true)
        if let reason {
            unavailablePage = page
            pageDefaults.set(Console.home, forKey: lastPageKey)
            restoringPage = nil
            if restored {
                loadPage(Console.home)
            } else {
                showError(reason, url: page)
            }
            return
        }
        if chat || !restored { restoringPage = nil }
        unavailablePage = nil
        consoleDidRender()
    }

    private func loadPage(_ page: URL?, preservingHistory: Bool = false) {
        let url = page.flatMap { Console.isPage($0) ? $0 : nil } ?? Console.home
        requestDocument(.archive(preservingHistory: preservingHistory), at: url)
    }

    private func requestDocument(_ content: Document, at url: URL) {
        awaitingDocumentCommit = true
        showLoading(for: url)
        navigation.reset()
        queuedDocument = (url, content)
        startNextDocument()
    }

    // WebKit identifies the request by URL in its policy callback. Keep one undecided
    // local load so a newer destination can replace it before it commits.
    private func startNextDocument(archive: Result<Data, Error>? = nil) {
        guard awaitingDocumentPolicy == nil, !preparingArchive, let next = queuedDocument else { return }
        let started: WKNavigation?
        switch next.content {
        case .html(let html):
            started = web.loadHTMLString(html, baseURL: next.url)
        case .archive(let preservingHistory):
            guard let archive else {
                // All routes use the same bytes. Keep the latest destination queued while decoding.
                preparingArchive = true
                let read = Task.detached(priority: .userInitiated) { try Self.readBrowserArchive() }
                Task { [weak self] in
                    let result = await read.result
                    self?.preparingArchive = false
                    self?.startNextDocument(archive: result)
                }
                return
            }
            switch archive {
            case .success(let data):
                started = loadArchive(data, at: next.url, preservingHistory: preservingHistory)
                archiveNavigation = started
            case .failure(let error):
                started = nil
                showError(error.localizedDescription, url: next.url)
            }
        }
        queuedDocument = nil
        if let started {
            pendingNavigation = started
            awaitingDocumentPolicy = (next.url, started)
        }
    }

    nonisolated static func readBrowserArchive() throws -> Data {
        guard let file = Bundle.main.url(forResource: "Console", withExtension: "webarchive.lzfse") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try NSData(contentsOf: file, options: .mappedIfSafe).decompressed(using: .lzfse) as Data
    }

    private func loadArchive(_ data: Data, at url: URL, preservingHistory: Bool) -> WKNavigation? {
        let mime = "application/x-webarchive"
        if preservingHistory {
            return web.load(data, mimeType: mime, characterEncodingName: "utf-8", baseURL: url)
        }
        let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
        return web.loadSimulatedRequest(URLRequest(url: url), response: response, responseData: data)
    }

    private func presentStatusCover() {
        statusCover.layer.removeAllAnimations()
        statusCover.alpha = 1
        statusCover.isUserInteractionEnabled = true
        statusCover.accessibilityElementsHidden = false
        statusCover.isHidden = false
        view.bringSubviewToFront(statusCover)
    }

    func showLoading(for page: URL, inline: Bool = false) {
        failedPage = page
        slowLoad?.cancel()
        recovery.isHidden = true
        statusText.isHidden = true
        launchRabbit.isHidden = !isLaunching
        if inline && !isLaunching {
            removePreviousScreen()
            indicator.stopAnimating()
            statusCover.isHidden = true
        } else {
            if !isLaunching, statusCover.isHidden, view.window != nil,
               let snapshot = view.snapshotView(afterScreenUpdates: false) {
                snapshot.accessibilityIdentifier = "console.previousScreen"
                snapshot.accessibilityElementsHidden = true
                snapshot.isUserInteractionEnabled = false
                snapshot.frame = statusCover.bounds
                snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                statusCover.insertSubview(snapshot, at: 0)
                previousScreen = snapshot
                statusCover.overrideUserInterfaceStyle = web.traitCollection.userInterfaceStyle
            }
            presentStatusCover()
            if isLaunching || previousScreen != nil { indicator.stopAnimating() } else { indicator.startAnimating() }
        }
        let deadline = ContinuousClock.now + .seconds(12)
        slowLoad = Task { [weak self] in
            if self?.previousScreen != nil {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                self?.indicator.startAnimating()
            }
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let web = self?.web else { return }
            // The renderer may be unresponsive. Make native recovery available before probing it.
            self?.presentSlowLoadRecovery()
            guard self?.awaitingDocumentCommit == false, Console.isPage(web.url) else { return }
            let fallback = try? await web.evaluateJavaScript(
                "window.seekMoonMobileShellHost?.webFallbackReady === true && !window.consoleMobileShellV2"
            )
            // A navigation, a main-frame error or a page state cancels this load.
            guard !Task.isCancelled, fallback as? Bool == true else { return }
            self?.consoleDidRender()
        }
    }

    private func presentSlowLoadRecovery() {
        removePreviousScreen()
        presentStatusCover()
        statusText.text = String(localized: "Loading is taking longer than usual. You can wait or retry.")
        statusText.isHidden = false
        recovery.isHidden = false
    }

    private func removePreviousScreen() {
        previousScreen?.removeFromSuperview()
        previousScreen = nil
    }

    func consoleDidRender() {
        slowLoad?.cancel()
        removePreviousScreen()
        indicator.stopAnimating()
        let fade = isLaunching && !UIAccessibility.isReduceMotionEnabled
        isLaunching = false
        if fade {
            view.bringSubviewToFront(statusCover)
            statusCover.isUserInteractionEnabled = false
            statusCover.accessibilityElementsHidden = true
            UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.statusCover.alpha = 0
            } completion: { [weak self] _ in
                guard let self, statusCover.alpha == 0 else { return }
                statusCover.isHidden = true
                launchRabbit.isHidden = true
            }
        } else {
            statusCover.isHidden = true
            launchRabbit.isHidden = true
        }
    }

    func showError(_ description: String? = nil, url: URL?) {
        slowLoad?.cancel()
        removePreviousScreen()
        navigation.reset()
        if Console.isPage(url) { failedPage = url }
        isLaunching = false
        launchRabbit.isHidden = true
        indicator.stopAnimating()
        statusText.text = [String(localized: "Couldn’t open MoonBit 365."), description].compactMap { $0 }.joined(separator: "\n")
        statusText.isHidden = false
        recovery.isHidden = false
        presentStatusCover()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if webView === accountWeb {
            decisionHandler(Console.isPage(url) && action.navigationType == .other ? .allow : .cancel)
            return
        }
        if url.scheme == "blob", action.shouldPerformDownload {
            let fromConsole = action.sourceFrame.isMainFrame && Console.isPage(webView.url)
            decisionHandler(fromConsole ? .download : .cancel)
            return
        }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        if Console.owns(url), url.path == "/v2/auth/login" {
            decisionHandler(.cancel)
            if action.sourceFrame.isMainFrame && Console.isPage(web.url) { beginSignIn(fromWebPage: true) }
            return
        }
        if action.targetFrame?.isMainFrame == true, action.request.httpMethod == "GET", Console.isPage(url) {
            if url == awaitingDocumentPolicy?.url && action.navigationType == .other {
                awaitingDocumentPolicy = nil
                decisionHandler(queuedDocument == nil ? .allow : .cancel)
                startNextDocument()
            } else {
                decisionHandler(.cancel)
                loadPage(url, preservingHistory: action.navigationType == .reload || action.navigationType == .backForward)
            }
            return
        }
        if action.targetFrame != nil && Console.owns(url) { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        if action.navigationType == .linkActivated && ["https", "http", "mailto"].contains(url.scheme?.lowercased()), Console.isPage(web.url) {
            openConsoleLink(url)
        }
    }

    func openConsoleLink(_ url: URL) {
        if Console.isPage(url) { loadPage(url) } else { openExternalURL(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame else { decisionHandler(.allow); return }
        guard Console.owns(response.response.url) else { decisionHandler(.cancel); return }
        if let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            decisionHandler(.cancel); showError("HTTP \(http.statusCode)", url: http.url); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === web, queuedDocument == nil else { return }
        guard !awaitingDocumentCommit || navigation === pendingNavigation else { return }
        awaitingDocumentCommit = false
        if navigation !== pendingNavigation, let page = webView.url, Console.isPage(page) {
            showLoading(for: page)
        }
        pendingNavigation = navigation
        self.navigation.documentDidCommit()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === accountWeb {
            Task {
                do {
                    account = try await accountWeb.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')") as? String
                    if archiveNavigation != nil || preparingArchive { return }
                    let cookies = await accountWeb.configuration.websiteDataStore.httpCookieStore.allCookies()
                    let host = Console.origin.host!
                    let hasCookie = cookies.contains { cookie in
                        let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        return domain == host || host.hasSuffix("." + domain)
                    }
                    if account != nil || hasCookie {
                        restoringCookieAccount = account == nil && hasCookie
                        loadPage(failedPage)
                    } else {
                        self.navigation.showWelcome(true)
                        consoleDidRender()
                    }
                } catch { showError(error.localizedDescription, url: failedPage) }
            }
            return
        }
        guard queuedDocument == nil else { return }
        rememberPage()
        if let navigation, navigation === archiveNavigation {
            Task {
                do {
                    try await Self.startFrontend(in: web, account: account)
                } catch {
                    if navigation === pendingNavigation { showError(error.localizedDescription, url: web.url) }
                }
            }
        } else if !Console.isPage(web.url) { consoleDidRender() }
    }

    static func startFrontend(in web: WKWebView, account: String?) async throws {
        if account != nil, !Console.isPage(web.url) { throw SignInError.callback }
        let started = try await web.callAsyncJavaScript("""
            const entry = document.querySelector('link#seekmoon-entry');
            if (!entry || entry.getAttribute('href') !== '/assets/frontend.js') return false;
            if (account !== null) {
                if (location.origin !== origin || !/^\\/(cloud(?:\\/|$)|device\\/)/.test(location.pathname)) return false;
                localStorage.setItem('seekmoon.account.v1', account);
            }
            const module = document.createElement('script');
            module.type = 'module';
            module.src = entry.href;
            entry.replaceWith(module);
            return true;
            """, arguments: ["account": account as Any? ?? NSNull(), "origin": Console.origin.absoluteString],
            in: nil, contentWorld: .defaultClient)
        guard started as? Bool == true else { throw SignInError.callback }
    }

    // An expired session or a completed web sign-out must also retire the
    // durable credential, otherwise a later launch would restore it.
    func retireAccountIfSignedOut() {
        guard let previous = account, Console.isPage(web.url) else { return }
        Task {
            guard let absent = try? await web.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1') === null"),
                  absent as? Bool == true, account == previous else { return }
            account = nil
            restoringCookieAccount = false
            _ = try? await accountWeb.callAsyncJavaScript("""
                if (localStorage.getItem('seekmoon.account.v1') === previous) {
                    localStorage.removeItem('seekmoon.account.v1');
                    window.consoleClearHistory?.(JSON.parse(previous)?.user?.user_id);
                }
                """, arguments: ["previous": previous], in: nil, contentWorld: .defaultClient)
        }
    }

    func acceptSignIn(_ session: String) async throws {
        try await Self.installAccount(session, in: accountWeb)
        restoringCookieAccount = false
        account = session
        loadPage(web.url ?? failedPage, preservingHistory: web.url != nil)
    }

    func historyCache(_ request: [String: Any]) async throws -> Any? {
        // A cookie-only launch gets its bearer from the frontend's successful
        // session exchange. Adopt it once, before opening that account's cache.
        if restoringCookieAccount, let token = request["token"] as? String,
           let value = try await web.evaluateJavaScript("localStorage.getItem('seekmoon.account.v1')") as? String,
           let session = try? JSONDecoder().decode(Account.self, from: Data(value.utf8)),
           session.token == token, restoringCookieAccount, !awaitingDocumentCommit, Console.isPage(web.url) {
            let stored = try await accountWeb.callAsyncJavaScript("""
                const current = localStorage.getItem('seekmoon.account.v1');
                if (current !== null && current !== value) return false;
                localStorage.setItem('seekmoon.account.v1', value);
                return true;
                """, arguments: ["value": value], in: nil, contentWorld: .defaultClient)
            if stored as? Bool == true, restoringCookieAccount {
                account = value
                restoringCookieAccount = false
            }
        }
        return try await accountWeb.callAsyncJavaScript("return await window.consoleHistoryCache(request)",
            arguments: ["request": request], in: nil, contentWorld: .defaultClient)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation, error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation, error)
    }

    private func navigationFailed(_ navigation: WKNavigation?, _ error: Error) {
        if let waiting = awaitingDocumentPolicy, waiting.navigation === navigation {
            awaitingDocumentPolicy = nil
            if queuedDocument != nil {
                startNextDocument()
                return
            }
        }
        let reason = error as NSError
        if reason.domain == NSURLErrorDomain && reason.code == NSURLErrorCancelled { return }
        if reason.domain == "WebKitErrorDomain" && reason.code == 102 { return }
        if let pendingNavigation, let navigation, pendingNavigation !== navigation && web.isLoading { return }
        showError(reason.localizedDescription, url: reason.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === accountWeb {
            accountWeb.loadHTMLString(Self.accountDocument, baseURL: failedPage ?? Console.home)
        } else {
            let interruptedPage = awaitingDocumentPolicy?.url ?? webView.url ?? failedPage
            awaitingDocumentPolicy = nil
            if queuedDocument != nil { startNextDocument() }
            else { loadPage(interruptedPage) }
        }
    }

    static func installAccount(_ account: String, in webView: WKWebView) async throws {
        let installed = try await webView.callAsyncJavaScript("""
            if (location.origin !== origin || !(location.pathname === '/cloud' || location.pathname.startsWith('/cloud/') || location.pathname.startsWith('/device/'))) return false;
            localStorage.setItem('seekmoon.account.v1', account);
            return true;
            """, arguments: ["account": account, "origin": Console.origin.absoluteString], in: nil, contentWorld: .defaultClient)
        guard installed as? Bool == true else { throw SignInError.callback }
    }

    func beginSignIn(method: SignInMethod? = nil, fromWebPage: Bool = false) {
        guard signIn == nil, Console.isPage(web.url ?? accountWeb.url), let window = view.window else { return }
        let attempt = SignIn(window: window)
        signIn = attempt
        attempt.start(method: method) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { signIn = nil }
                do {
                    let session = try result.get()
                    try await acceptSignIn(session)
                } catch {
                    // The web-initiated flow marks its own login action as pending.
                    if fromWebPage && Console.isPage(web.url) { web.reload() }
                    if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return }
                    let alert = UIAlertController(title: String(localized: "Unable to sign in"), message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default)); present(alert, animated: true)
                }
            }
        }
    }
}

extension ConsoleController: WKDownloadDelegate {
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let temporaryFile = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let basename = (suggestedFilename as NSString).lastPathComponent
        let filename = ["", ".", "..", "/"].contains(basename) ? "Download" : basename
        downloads[download] = (temporaryFile, filename)
        completionHandler(temporaryFile)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: download) else { return }
        do {
            try Self.saveDownload(file.temporaryFile, named: file.filename)
        } catch {
            try? FileManager.default.removeItem(at: file.temporaryFile)
            showDownloadError(error)
        }
    }

    private static func saveDownload(_ temporaryFile: URL, named filename: String) throws {
        let files = FileManager.default
        let folder = try files.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var candidate = filename
        var number = 2
        while true {
            do {
                try files.moveItem(at: temporaryFile, to: folder.appending(component: candidate))
                return
            } catch CocoaError.fileWriteFileExists {
                candidate = numberedFilename(filename, number: number)
                number += 1
            }
        }
    }

    private static func numberedFilename(_ filename: String, number: Int) -> String {
        let name = filename as NSString
        let counter = " (\(number))"
        let ext = name.pathExtension
        var ending = ext.isEmpty ? counter : counter + "." + ext
        var stem = name.deletingPathExtension
        if ending.utf8.count > Int(NAME_MAX) {
            stem = filename
            ending = counter
        }
        var remaining = Int(NAME_MAX) - ending.utf8.count
        let prefix = stem.prefix { character in
            remaining -= character.utf8.count
            return remaining >= 0
        }
        return prefix + ending
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let file = downloads.removeValue(forKey: download) {
            try? FileManager.default.removeItem(at: file.temporaryFile)
        }
        showDownloadError(error)
    }

    private func showDownloadError(_ error: Error) {
        let alert = UIAlertController(title: "Couldn’t save download", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
