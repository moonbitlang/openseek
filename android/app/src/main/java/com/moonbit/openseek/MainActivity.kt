package com.moonbit.openseek

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.webkit.CookieManager
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.zIndex
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import androidx.webkit.WebViewAssetLoader
import org.json.JSONObject

@Composable
private fun ConsoleAlertDialog(
    title: String,
    message: String,
    confirmLabel: String,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit = onDismiss,
    dismissLabel: String? = null,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = MaterialTheme.shapes.extraLarge,
        containerColor = ConsoleTheme.colors.cardSurface,
        titleContentColor = MaterialTheme.colorScheme.onSurface,
        textContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
        title = { Text(title) },
        text = { Text(message) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(confirmLabel, color = MaterialTheme.colorScheme.onSurface) }
        },
        dismissButton = {
            if (dismissLabel != null) {
                TextButton(onClick = onDismiss) { Text(dismissLabel, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
        },
    )
}

/** Remote client only. No native command bridge or local agent runtime. */
class MainActivity : ComponentActivity() {
    private lateinit var webView: WebView
    private lateinit var bridge: ConsoleBridge
    private var bridgeInstalled = false
    private var fileResult: ValueCallback<Array<Uri>>? = null
    private val updater = AppUpdater(this)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val statePrefs by lazy { getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE) }

    // Reactive shell UI state rendered by Compose over the persistent WebView.
    private var isLaunching by mutableStateOf(true)
    private var loadingCoverVisible by mutableStateOf(false)
    private var loadingSlow by mutableStateOf(false)
    private var loadErrorMessage by mutableStateOf<String?>(null)
    private var signInErrorMessage by mutableStateOf<String?>(null)
    private var welcomeVisible by mutableStateOf(false)
    private var catalog by mutableStateOf<ConsoleCatalog?>(null)
    private var cloudHistory by mutableStateOf<List<RecentChat>>(emptyList())
    private val accountHistory = MobileAccountHistory()
    private var sharedSidebar: ConsoleCatalog? = null
    private var drawerAccount: MobileAccount? = null
    private var sharedWorkspaces: MobileShellViews.Workspaces? = null
    private var sharedPresentation by mutableStateOf<MobileShellPanels.Presentation?>(null)
    private val presentation get() = sharedPresentation?.kind ?: "web"
    private var sharedHeader by mutableStateOf<MobileShellPanels.Header?>(null)
    private var sharedJump by mutableStateOf<MobileShellPanels.Jump?>(null)
    private val composer = ComposerSession { command, done -> bridge.shell.command(command, done) }
    private val composerControls = ComposerControls()
    private var focusToken by mutableStateOf<String?>(null)
    private var sharedSkills: ConsolePanel.Skills? = null
    private var sharedNavigation: MobileShellPanels.Navigation? = null
    private var sharedDevices: MobileShellPanels.Form? = null
    private var sharedMCP: MobileShellPanels.Form? = null
    private var themeOverride by mutableStateOf("")
    private var canvasRgb by mutableStateOf<List<Int>?>(null)
    private var activePanel by mutableStateOf<ConsolePanel?>(null)
    private var drawerOpen by mutableStateOf(false)
    private var workspacesOpen by mutableStateOf(false)
    private var workspacesRefreshing by mutableStateOf(false)

    private var failedPage: String? = null
    private var restoringPage: String? = null
    private var unavailablePage: String? = null

    private val slowLoadRunnable = Runnable {
        if (loadingCoverVisible && loadErrorMessage == null) {
            loadingSlow = true
        }
    }

    private val signIn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val account = result.data?.getStringExtra("account")
        if (result.resultCode == Activity.RESULT_OK && account != null && ConsoleOrigin.contains(webView.url)) {
            // The frontend owns its current destination. Refresh it after updating
            // the shared account store; never parse or rebuild an application URL.
            // Tokens never appear in a navigation URL or native link.
            welcomeVisible = false
            showLoading(webView.url ?: ConsoleOrigin.HOME_URL)
            webView.evaluateJavascript(
                "localStorage.setItem('seekmoon.account.v1', ${JSONObject.quote(account)});" +
                    "location.reload();",
                null,
            )
        } else {
            // The frontend marked a sign-in as pending before its navigation,
            // which this activity took over. Reload it so Sign in works again
            // after a cancellation, denial or failed exchange.
            if (!welcomeVisible && ConsoleOrigin.contains(webView.url)) webView.reload()
            signInErrorMessage = result.data?.getStringExtra("error")
        }
    }

    private val picker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        fileResult?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(it.resultCode, it.data))
        fileResult = null
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        webView = WebView(this).apply {
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG)
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            mediaPlaybackRequiresUserGesture = true
            // Identify the app and native navigation shell before any page runs.
            userAgentString += " SeekMoonAndroid/${BuildConfig.VERSION_NAME} SeekMoonMobileShell/2"
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false)

        // Reserve this path for the app's frontend. API calls retain the
        // real HTTPS origin, its cookies and the shared account-token and Connect-ticket protocol.
        val frontend = WebViewAssetLoader.AssetsPathHandler(this)
        val assets = WebViewAssetLoader.Builder()
            .setDomain(ConsoleOrigin.HOST)
            .addPathHandler(ConsoleOrigin.ASSET_PATH, frontend)
            .addPathHandler(ConsoleOrigin.FRONTEND_PATH) { path -> frontend.handle("assets/$path") }
            .build()

        val downloads = BlobDownloads(this, webView)
        val deviceLocation = DeviceLocationBridge(this, webView)
        bridge = ConsoleBridge(webView, lifecycleScope) { event ->
            runOnUiThread { handleBridgeEvent(event) }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val url = request.url
                if (request.isForMainFrame && request.method == "GET" &&
                    ConsoleOrigin.contains(url.toString()) && ConsoleOrigin.servesDocument(url.path)
                ) {
                    val document = this@MainActivity.assets.open("index.html")
                    return WebResourceResponse("text/html", "utf-8", document)
                }
                return assets.shouldInterceptRequest(url)
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                if (ConsoleOrigin.contains(uri.toString())) {
                    if (request.isForMainFrame && uri.path == "/v2/auth/login" && ConsoleOrigin.contains(view.url)) {
                        launchSignIn(method = null)
                        return true
                    }
                    return false
                }
                if (request.isForMainFrame && request.hasGesture() && uri.scheme in setOf("https", "http", "mailto")) {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                    } catch (_: ActivityNotFoundException) {
                        Toast.makeText(this@MainActivity, R.string.no_app_open_link, Toast.LENGTH_SHORT).show()
                    }
                }
                return true
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                downloads.documentReplaced()
                deviceLocation.documentReplaced()
                bridge.shell.navigationStarted()
                welcomeVisible = false
                themeOverride = ""
                canvasRgb = null
                accountHistory.identify(null)
                drawerAccount = null
                sharedSidebar = null
                sharedWorkspaces = null
                clearSharedPanels()
                cloudHistory = emptyList()
                catalog = null
                workspacesRefreshing = false
                resetTransientOverlays()
                // System Back can leave a failed page without going through Retry or Open Cloud.
                if ((bridgeInstalled || loadErrorMessage != null) && ConsoleOrigin.contains(url)) {
                    showLoading(url)
                }
            }

            override fun onPageCommitVisible(view: WebView, url: String) {
                bridge.shell.documentCommitted()
            }

            override fun onPageFinished(view: WebView, url: String) {
                CookieManager.getInstance().flush()
                rememberPage(url)
                if (!bridgeInstalled) revealWebContent()
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame && !isFinishing) {
                    showLoadError(request.url.toString(), "HTTP ${response.statusCode}")
                }
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && !isFinishing) {
                    showLoadError(request.url.toString(), error.description.toString())
                }
            }
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(
                view: WebView,
                callback: ValueCallback<Array<Uri>>,
                params: FileChooserParams,
            ): Boolean {
                // Only documents on the application origin may request attachments.
                if (!ConsoleOrigin.contains(view.url)) return false
                fileResult?.onReceiveValue(null)
                fileResult = callback
                try {
                    picker.launch(params.createIntent())
                } catch (_: ActivityNotFoundException) {
                    fileResult?.onReceiveValue(null)
                    fileResult = null
                }
                return true
            }
        }

        downloads.install()
        deviceLocation.install()
        bridgeInstalled = bridge.install()

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                handleBack()
            }
        })

        setContent {
            ConsoleShellContent()
        }

        if (savedInstanceState == null || webView.restoreState(savedInstanceState) == null) {
            val savedRoute = ConsoleOrigin.restorableUrl(statePrefs.getString(KEY_LAST_PAGE, null))
            val startUrl = savedRoute ?: ConsoleOrigin.ENTRY_URL
            restoringPage = if (savedRoute != null && savedRoute != ConsoleOrigin.HOME_URL) savedRoute else null
            if (bridgeInstalled) showLoading(startUrl)
            webView.loadUrl(startUrl)
        } else {
            isLaunching = false
        }
        updater.restoreState(savedInstanceState)
        LegacyFrontendCleanup.start(applicationContext, statePrefs)
    }

    @OptIn(ExperimentalLayoutApi::class)
    @Composable
    private fun ConsoleShellContent() {
        val darkTheme = isConsoleDarkTheme(themeOverride)
        val windowBgColor = canvasRgb?.let { rgb ->
            Color(red = rgb[0] / 255f, green = rgb[1] / 255f, blue = rgb[2] / 255f)
        }

        SideEffect {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            controller.isAppearanceLightStatusBars = !darkTheme
            controller.isAppearanceLightNavigationBars = !darkTheme
        }

        MoonBitTheme(darkTheme = darkTheme) {
            val error = signInErrorMessage
            val offer = updater.pendingOffer
            if (error != null) {
                ConsoleAlertDialog(
                    title = stringResource(R.string.unable_to_sign_in),
                    message = error,
                    confirmLabel = stringResource(R.string.ok),
                    onDismiss = { signInErrorMessage = null },
                )
            } else if (offer != null) {
                ConsoleAlertDialog(
                    title = stringResource(R.string.update_available),
                    message = stringResource(R.string.update_message, offer.version),
                    confirmLabel = stringResource(R.string.update_now),
                    dismissLabel = stringResource(R.string.update_later),
                    onDismiss = updater::dismissOffer,
                    onConfirm = { updater.acceptOffer(offer) },
                )
            }

            val backgroundColor = windowBgColor ?: MaterialTheme.colorScheme.background
            val drawer = remember { SidebarMotion() }
            val drawerVisible by remember { derivedStateOf { drawer.progress > 0f || drawer.dragging } }
            val currentCatalog = catalog
            val drawerAllowed = currentCatalog != null && !welcomeVisible && !loadingCoverVisible &&
                !workspacesOpen && activePanel == null && presentation == "none"
            val targetOpen = drawerOpen && drawerAllowed
            LaunchedEffect(targetOpen, drawer.dragging) {
                if (!drawer.dragging) {
                    if (targetOpen) hideKeyboard()
                    drawer.settle(targetOpen)
                }
            }

            Surface(
                modifier = Modifier.fillMaxSize(),
                color = backgroundColor,
            ) {
                Box(modifier = Modifier.fillMaxSize()) {
                    val panelSnapshot = activePanel
                    val density = LocalDensity.current
                    var overlayHeight by remember(panelSnapshot) {
                        mutableStateOf(when (panelSnapshot) {
                            is ConsolePanel.Skills -> if (panelSnapshot.page.tabs.isEmpty()) 56.dp else 104.dp
                            is ConsolePanel.Settings -> if (panelSnapshot.page.showsWebContent) 56.dp else 0.dp
                            null -> 0.dp
                        })
                    }
                    // Measure inside statusBarsPadding: the WebView already consumes the system insets.
                    val measureBar = Modifier.onSizeChanged { size ->
                        overlayHeight = with(density) { size.height.toDp() }
                    }
                    val mainContentCovered = drawerOpen || drawerVisible || workspacesOpen ||
                        welcomeVisible || loadingCoverVisible ||
                        (panelSnapshot is ConsolePanel.Settings && !panelSnapshot.page.showsWebContent)

                    Box(Modifier.fillMaxSize()) {
                        val showComposer = composer.editor?.covered == false && presentation == "none" &&
                            !mainContentCovered
                        val composerIme = showComposer && WindowInsets.isImeVisible
                        LaunchedEffect(composerIme) {
                            if (ConsoleOrigin.contains(webView.url)) {
                                webView.evaluateJavascript(
                                    "document.documentElement.toggleAttribute('data-composer-ime', $composerIme);" +
                                        "requestAnimationFrame(()=>{const t=document.getElementById('transcript');" +
                                        "if(t)t.dispatchEvent(new Event('scroll'));});",
                                    null,
                                )
                            }
                        }
                        val safeInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .windowInsetsPadding(safeInsets)
                                .then(if (mainContentCovered) Modifier.clearAndSetSemantics {} else Modifier),
                        ) {
                            val nativeToolbar = catalog?.owner != null && !welcomeVisible &&
                                activePanel == null && presentation == "none"
                            val header = sharedHeader
                            val headerActions = header?.actions.orEmpty()
                            val showChatHeader = (nativeToolbar || (headerActions.isNotEmpty() &&
                                !welcomeVisible && activePanel == null && presentation == "none"))
                            val topInset = if (showChatHeader) 56.dp else overlayHeight
                            Box(Modifier.fillMaxSize().padding(top = topInset)) {
                                AndroidView(
                                    factory = { webView },
                                    modifier = Modifier.fillMaxSize().sidebarSwipeGesture(
                                        motion = drawer,
                                        enabled = drawerAllowed && !drawerOpen,
                                        webView = webView,
                                        onStart = ::hideKeyboard,
                                        onSettle = { drawerOpen = it },
                                    ),
                                )
                                val jump = sharedJump
                                var lastJumpLabel by remember { mutableStateOf("") }
                                if (jump != null) lastJumpLabel = jump.label
                                val showJump = jump != null && presentation == "none" &&
                                    !mainContentCovered && activePanel == null
                                Box(Modifier.matchParentSize().imePadding(), contentAlignment = Alignment.BottomCenter) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                    ) {
                                        AnimatedVisibility(
                                            visible = showJump,
                                            enter = fadeIn(tween(150)),
                                            exit = fadeOut(tween(120)),
                                            modifier = Modifier.zIndex(1f),
                                        ) {
                                            JumpToLatestButton(
                                                label = jump?.label ?: lastJumpLabel,
                                                onClick = {
                                                    if (jump != null && sharedJump == jump && presentation == "none") {
                                                        bridge.shell.command(MobileCommand.jumpToLatest(jump.token))
                                                    }
                                                },
                                                modifier = Modifier.padding(bottom = if (showComposer) 4.dp else 76.dp),
                                            )
                                        }
                                        CloudComposer(
                                            composer, composerControls,
                                            visible = showComposer,
                                            darkTheme = darkTheme,
                                            canvasColor = backgroundColor,
                                            focusToken = focusToken,
                                            consumeFocus = { focusToken = null },
                                        )
                                    }
                                }
                            }

                            if (showChatHeader && !loadingCoverVisible) {
                                val currentChatTitle = cloudHistory.firstOrNull { it.current }?.title
                                    ?: currentCatalog?.remote?.projects?.asSequence()
                                        ?.flatMap { it.chats.asSequence() }
                                        ?.firstOrNull { it.current }?.title
                                    ?: stringResource(R.string.app_name)
                                ChatTopBar(
                                    title = currentChatTitle,
                                    backgroundColor = backgroundColor,
                                    showNavigation = nativeToolbar,
                                    onOpenNavigation = ::openNavigation,
                                    actions = if (presentation == "none") headerActions else emptyList(),
                                    onAction = { id ->
                                        if (header != null && sharedHeader == header && presentation == "none") {
                                            bridge.shell.command(MobileCommand.control(ControlDomain.CHAT_HEADER, header.token, id))
                                        }
                                    },
                                    modifier = Modifier.align(Alignment.TopStart),
                                )
                            }
                        }

                        if (drawerVisible) {
                            Box(
                                Modifier.fillMaxSize()
                                    .graphicsLayer { alpha = drawer.progress }
                                    .background(ConsoleTheme.colors.scrim)
                                    .pointerInput(Unit) {},
                            )
                        }
                        // Keep the list measured offscreen so its first composition doesn't
                        // block motion events during a short opening fling.
                        if (currentCatalog != null && !welcomeVisible) {
                            SidebarDrawerPanel(
                                open = targetOpen,
                                catalog = currentCatalog,
                                recentChats = cloudHistory,
                                onOpenChat = ::openRecentChat,
                                onAction = { performAction(it, currentCatalog) },
                                onOpenWorkspaces = {
                                    drawerOpen = false
                                    workspacesOpen = true
                                },
                                onClose = { drawerOpen = false },
                                modifier = Modifier
                                    .graphicsLayer { translationX = (drawer.progress - 1f) * size.width }
                                    .then(if (drawerVisible) Modifier else Modifier.clearAndSetSemantics {}),
                                swipeModifier = Modifier.sidebarSwipeGesture(
                                    motion = drawer,
                                    enabled = targetOpen,
                                    onStart = ::hideKeyboard,
                                    onSettle = { drawerOpen = it },
                                ),
                            )
                        }
                    }

                    // Native Settings or Skills overlays.
                    when (val panel = panelSnapshot) {
                        is ConsolePanel.Settings -> {
                            ConsoleSettingsOverlay(
                                page = panel.page,
                                contentModifier = measureBar,
                                onOverview = { settingsAction(panel, "back") },
                                onAction = { id -> settingsAction(panel, id) },
                                modifier = Modifier.align(Alignment.TopStart),
                            )
                        }
                        is ConsolePanel.Skills -> {
                            ConsoleSkillsBarOverlay(
                                page = panel.page,
                                contentModifier = measureBar,
                                onAction = { id -> skillsAction(panel, id) },
                                modifier = Modifier.align(Alignment.TopStart),
                            )
                        }
                        null -> Unit
                    }

                    // Full-screen Remote Workspaces browser.
                    AnimatedVisibility(
                        visible = workspacesOpen && currentCatalog != null && !welcomeVisible,
                        enter = fadeIn(),
                        exit = fadeOut(),
                    ) {
                        if (currentCatalog != null) {
                            RemoteWorkspacesScreen(
                                remote = currentCatalog.remote,
                                refreshing = workspacesRefreshing,
                                onRefresh = { refreshWorkspaces() },
                                onAction = ::workspaceAction,
                                onShowSidebar = {
                                    workspacesOpen = false
                                    drawerOpen = true
                                },
                                onClose = { workspacesOpen = false },
                            )
                        }
                    }

                    // Native Welcome screen when signed out.
                    AnimatedVisibility(
                        visible = welcomeVisible,
                        enter = fadeIn(),
                        exit = fadeOut(),
                    ) {
                        WelcomeScreen(onSignIn = { method -> launchSignIn(method) })
                    }

                    // Cold-launch rabbit cover and slow/error recovery screen.
                    AnimatedVisibility(
                        visible = loadingCoverVisible && !welcomeVisible,
                        enter = fadeIn(),
                        exit = fadeOut(),
                    ) {
                        LaunchCover(
                            isLaunching = isLaunching,
                            slow = loadingSlow,
                            errorMessage = loadErrorMessage,
                            onRetry = {
                                val target = failedPage ?: ConsoleOrigin.HOME_URL
                                showLoading(target)
                                webView.loadUrl(target)
                            },
                            onOpenCloud = {
                                showLoading(ConsoleOrigin.HOME_URL)
                                webView.loadUrl(ConsoleOrigin.HOME_URL)
                            },
                        )
                    }
                }
            }
        }
    }

    private fun handleBridgeEvent(event: ConsoleBridgeEvent) {
        when (event) {
            is ConsoleBridgeEvent.Loading -> {
                if (event.inline && !isLaunching) {
                    loadingCoverVisible = false
                    loadingSlow = false
                    loadErrorMessage = null
                    mainHandler.removeCallbacks(slowLoadRunnable)
                } else {
                    showLoading(event.href.ifEmpty { webView.url ?: ConsoleOrigin.HOME_URL })
                }
            }
            is ConsoleBridgeEvent.Ready -> {
                rememberPage(event.href)
                val restored = restoringPage != null &&
                    ConsoleOrigin.restorableUrl(event.href) == restoringPage
                if (event.unavailable != null) {
                    unavailablePage = ConsoleOrigin.restorableUrl(event.href)
                    statePrefs.edit { putString(KEY_LAST_PAGE, ConsoleOrigin.HOME_URL) }
                    restoringPage = null
                    if (restored) {
                        showLoading(ConsoleOrigin.HOME_URL)
                        webView.loadUrl(ConsoleOrigin.HOME_URL)
                    } else {
                        showLoadError(event.href, event.unavailable)
                    }
                    return
                }
                if (event.chat || !restored) restoringPage = null
                unavailablePage = null
                finishLoading()
            }
            is ConsoleBridgeEvent.Login -> {
                welcomeVisible = event.visible
                if (event.visible) {
                    resetTransientOverlays()
                    finishLoading()
                }
            }
            is ConsoleBridgeEvent.ShellConnected -> {
                // Only a verified hello can tell us that no page state will follow.
                if ("page" !in event.domains) revealWebContent()
                if ("appearance" in event.domains) {
                    themeOverride = ""
                    canvasRgb = null
                }
                if ("cloudHistory" in event.domains) cloudHistory = emptyList()
                if ("sidebar" in event.domains) catalog = null
                if ("presentation" in event.domains) {
                    clearSharedPanels()
                    activePanel = null
                }
            }
            is ConsoleBridgeEvent.ShellState -> when (event.domain) {
                "appearance" -> {
                    val appearance = MobileShellViews.appearance(event.data)
                    themeOverride = appearance?.mode.orEmpty()
                    canvasRgb = appearance?.canvas
                }
                "page" -> showShellPage(MobileShellPage.decode(event.data))
                "account" -> {
                    val previous = drawerAccount
                    accountHistory.identify((event.data?.opt("id") as? String)?.takeIf { it.isNotEmpty() })
                    drawerAccount = MobileAccount.decode(event.data)
                    if (previous != null && previous != drawerAccount) {
                        if (sharedPresentation?.accountScope == previous.scope) clearSharedPanels()
                        resetTransientOverlays()
                        updateSharedPanel()
                    }
                    cloudHistory = accountHistory.chats
                    updateSharedCatalog()
                }
                "cloudHistory" -> {
                    accountHistory.present(AccountHistory.decode(event.data))
                    cloudHistory = accountHistory.chats
                }
                "sidebar" -> {
                    sharedSidebar = MobileShellViews.sidebar(event.data)
                    updateSharedCatalog()
                }
                "workspaces" -> {
                    sharedWorkspaces = MobileShellViews.workspaces(event.data)
                    updateSharedCatalog()
                }
                "presentation" -> {
                    val next = MobileShellPanels.presentation(event.data)
                    if (next?.id != sharedPresentation?.id) clearSharedPanels()
                    sharedPresentation = next
                    if (presentation != "none") {
                        drawerOpen = false
                        workspacesOpen = false
                    }
                    updateSharedPanel()
                }
                "skills" -> {
                    sharedSkills = MobileShellPanels.skills(scopedControls(event.data))
                    updateSharedPanel()
                }
                "settingsNavigation" -> {
                    sharedNavigation = MobileShellPanels.navigation(scopedControls(event.data))
                    updateSharedPanel()
                }
                "settingsDevices" -> {
                    sharedDevices = MobileShellPanels.devices(scopedControls(event.data))
                    updateSharedPanel()
                }
                "settingsMCP" -> {
                    sharedMCP = MobileShellPanels.connectors(scopedControls(event.data))
                    updateSharedPanel()
                }
                "composer" -> {
                    composer.update(event.data)
                    if (composer.editor?.token != focusToken) focusToken = null
                }
                "composerControls" -> composerControls.update(event.data)
                "chatHeader" -> sharedHeader = MobileShellPanels.header(scopedControls(event.data))
                "transcript" -> sharedJump = MobileShellPanels.jump(scopedControls(event.data))
            }
            is ConsoleBridgeEvent.ShellEvent -> {
                if (event.domain == "composer" && event.data.opt("event") == "focus" && !drawerOpen && !workspacesOpen) {
                    focusToken = composer.editor?.token?.takeIf { it == event.data.opt("token") }
                }
                if (event.domain == "sidebar" && event.data.opt("event") == "open" &&
                    presentation == "none" && catalog?.owner != null && MobileAccount.decode(event.data, "account") == catalog?.owner) openNavigation()
                if (event.domain == "settingsMCP" && event.data.opt("event") == "openAuthorization") {
                    val panel = activePanel as? ConsolePanel.Settings
                    val url = (event.data.opt("url") as? String)?.let(Uri::parse)
                    if (panel?.formDomain == ControlDomain.SETTINGS_MCP && panel.formToken == event.data.opt("token") &&
                        url?.scheme in setOf("https", "http") && !url?.host.isNullOrEmpty()) {
                        try { startActivity(Intent(Intent.ACTION_VIEW, url)) } catch (_: ActivityNotFoundException) {
                            Toast.makeText(this, R.string.no_app_open_link, Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            }
        }
    }

    private fun clearSharedPanels() {
        sharedPresentation = null
        sharedHeader = null
        sharedJump = null
        composer.update(null)
        composerControls.clear()
        focusToken = null
        sharedSkills = null
        sharedNavigation = null
        sharedDevices = null
        sharedMCP = null
    }

    private fun scopedControls(data: JSONObject?) = data?.takeIf { sharedPresentation?.matches(it) == true }

    private fun updateSharedPanel() {
        activePanel = when (presentation) {
            "skills" -> sharedSkills?.takeIf { it.page.detail == (sharedPresentation?.page == "detail") }
            "settings" -> sharedNavigation?.takeIf { it.page == sharedPresentation?.page }?.let { nav ->
                val domain = when (nav.page) {
                    "remote" -> ControlDomain.SETTINGS_DEVICES.takeIf { bridge.shell.owns(it.wire) }
                    "connectors" -> ControlDomain.SETTINGS_MCP.takeIf { bridge.shell.owns(it.wire) }
                    else -> null
                }
                val form = when (domain) {
                    ControlDomain.SETTINGS_DEVICES -> sharedDevices
                    ControlDomain.SETTINGS_MCP -> sharedMCP
                    else -> null
                }
                MobileShellPanels.settings(nav, form, domain, AccountIdentity(catalog?.account.orEmpty(), catalog?.avatar),
                    getString(R.string.settings))
            }
            else -> null
        }
    }

    private fun skillsAction(panel: ConsolePanel.Skills, id: String) {
        if (activePanel != panel) return
        bridge.shell.command(MobileCommand.control(ControlDomain.SKILLS, panel.token, id))
    }

    private fun settingsAction(panel: ConsolePanel.Settings, id: String) {
        if (activePanel != panel) return
        if (id == "back" || id == "close" || panel.page.sections.any { it.id == id }) {
            bridge.shell.command(MobileCommand.control(ControlDomain.SETTINGS_NAVIGATION, panel.navigationToken, id))
        } else if (panel.formDomain != null && panel.formToken != null) {
            bridge.shell.command(MobileCommand.control(panel.formDomain, panel.formToken, id))
        }
    }

    private fun updateSharedCatalog() {
        val owner = drawerAccount
        val workspaces = sharedWorkspaces?.takeIf { it.owner == owner }
        catalog = sharedSidebar?.takeIf { it.owner == owner }?.copy(
            remote = workspaces?.remote ?: MobileShellViews.emptyRemote,
            inWorkspace = workspaces?.inWorkspace == true,
        )
        if (catalog == null) drawerOpen = false
        if (catalog == null || workspaces == null) workspacesOpen = false
    }

    private fun showShellPage(page: MobileShellPage?) {
        welcomeVisible = page?.state == "signIn"
        when (page?.state) {
            "loading" -> handleBridgeEvent(ConsoleBridgeEvent.Loading(page.href, page.inline))
            "ready", "chat", "unavailable" -> handleBridgeEvent(
                ConsoleBridgeEvent.Ready(page.href, page.state == "chat", page.reason),
            )
            "signIn" -> handleBridgeEvent(ConsoleBridgeEvent.Login(true))
            "crashed" -> {
                // The shared crash page provides Reload. Withdraw native controls
                // so the user can reach it, also when the page state cannot be decoded.
                resetTransientOverlays()
                clearSharedPanels()
                catalog = null
                cloudHistory = emptyList()
                finishLoading()
            }
            else -> finishLoading()
        }
    }

    private fun openNavigation() {
        if (presentation != "none") return
        val current = catalog ?: return
        hideKeyboard()
        if (current.inWorkspace) {
            drawerOpen = false
            workspacesOpen = true
        } else {
            workspacesOpen = false
            drawerOpen = true
        }
    }

    private fun openRecentChat(id: RecentChatId) {
        if (accountHistory.chats.none { it.id == id }) return
        hideKeyboard()
        bridge.shell.command(MobileCommand.open(id)) { handled -> finishNavigation(handled, close = true) }
    }

    private fun performAction(name: String, source: ConsoleCatalog) {
        val owner = source.owner
        if (owner != drawerAccount || owner != catalog?.owner) return
        if (source.tools.none { it.id == name && it.enabled }) return
        hideKeyboard()
        bridge.shell.command(MobileCommand.sidebar(owner, name)) { handled ->
            finishNavigation(handled, close = name != "retry")
        }
    }

    private fun workspaceAction(project: CatalogProject, action: WorkspaceAction) {
        if (project.owner != drawerAccount) return
        val command = MobileCommand.workspace(project, action) ?: return
        bridge.shell.command(command) { handled ->
            finishNavigation(handled, close = action != WorkspaceAction.ShowMore)
        }
    }

    private fun finishNavigation(handled: Boolean, close: Boolean) {
        if (handled && close) {
            drawerOpen = false
            workspacesOpen = false
        } else if (!handled && (drawerOpen || workspacesOpen)) {
            Toast.makeText(this, R.string.item_unavailable, Toast.LENGTH_SHORT).show()
        }
    }

    private fun refreshWorkspaces() {
        if (workspacesRefreshing) return
        val current = sharedWorkspaces ?: return
        if (current.owner != drawerAccount || !current.remote.canRefresh) return
        workspacesRefreshing = true
        bridge.shell.command(MobileCommand.refreshDevices(current.owner)) {
            workspacesRefreshing = false
        }
    }

    private fun launchSignIn(method: SignInMethod?) {
        val intent = Intent(this, SignInActivity::class.java).apply {
            putExtra(SignInActivity.EXTRA_THEME_OVERRIDE, themeOverride)
            if (method != null) putExtra(SignInActivity.EXTRA_METHOD, method.extraValue)
        }
        signIn.launch(intent)
    }

    private fun showLoading(pageUrl: String) {
        failedPage = if (ConsoleOrigin.isPage(pageUrl)) pageUrl else ConsoleOrigin.HOME_URL
        loadErrorMessage = null
        loadingSlow = false
        loadingCoverVisible = true
        mainHandler.removeCallbacks(slowLoadRunnable)
        mainHandler.postDelayed(slowLoadRunnable, SLOW_LOAD_TIMEOUT_MS)
    }

    private fun revealWebContent() {
        // Neither a partial handshake nor onPageFinished supersedes a main-frame error.
        if (loadErrorMessage == null) finishLoading()
    }

    private fun finishLoading() {
        mainHandler.removeCallbacks(slowLoadRunnable)
        loadingCoverVisible = false
        loadingSlow = false
        loadErrorMessage = null
        isLaunching = false
    }

    private fun showLoadError(url: String?, message: String) {
        mainHandler.removeCallbacks(slowLoadRunnable)
        resetTransientOverlays()
        if (ConsoleOrigin.isPage(url)) failedPage = url
        isLaunching = false
        loadingSlow = false
        loadErrorMessage = message
        loadingCoverVisible = true
    }

    private fun resetTransientOverlays() {
        drawerOpen = false
        workspacesOpen = false
        activePanel = null
    }

    private fun handleBack() {
        val panel = activePanel
        if (panel is ConsolePanel.Settings && !panel.page.showsWebContent) {
            settingsAction(panel, if (panel.page.overview) panel.page.close else "back")
            return
        }
        if (workspacesOpen) {
            workspacesOpen = false
            return
        }
        if (drawerOpen) {
            drawerOpen = false
            return
        }
        if (ConsoleOrigin.contains(webView.url)) {
            bridge.dispatchWebBack { handled ->
                if (handled || panel != activePanel) return@dispatchWebBack
                when (panel) {
                    is ConsolePanel.Settings -> settingsAction(panel, "back")
                    is ConsolePanel.Skills -> skillsAction(panel, panel.page.close.id)
                    null -> navigateBack()
                }
            }
        } else {
            navigateBack()
        }
    }

    private fun navigateBack() {
        if (webView.canGoBack()) webView.goBack() else moveTaskToBack(true)
    }

    private fun rememberPage(rawUrl: String?) {
        val restorable = ConsoleOrigin.restorableUrl(rawUrl) ?: return
        val target = if (restorable == unavailablePage) ConsoleOrigin.HOME_URL else restorable
        statePrefs.edit { putString(KEY_LAST_PAGE, target) }
    }

    private fun hideKeyboard() {
        val imm = getSystemService(InputMethodManager::class.java) ?: return
        imm.hideSoftInputFromWindow(webView.windowToken, 0)
        webView.clearFocus()
    }

    override fun onStart() {
        super.onStart()
        updater.onStart()
    }

    override fun onStop() {
        rememberPage(webView.url)
        updater.onStop()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        updater.onResume()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        webView.saveState(outState)
        updater.saveState(outState)
        super.onSaveInstanceState(outState)
    }

    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(slowLoadRunnable)
        bridge.shell.navigationStarted()
        fileResult?.onReceiveValue(null)
        webView.destroy()
        super.onDestroy()
    }

    private companion object {
        const val STATE_PREFS = "console_state"
        const val KEY_LAST_PAGE = "last_page"
        const val SLOW_LOAD_TIMEOUT_MS = 12_000L
    }
}
