package com.moonbit.openseek

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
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
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.TextButton
import androidx.compose.material3.Text
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.webkit.WebViewAssetLoader
import org.json.JSONObject
import java.io.File
import kotlin.math.roundToInt

/** Remote client only. No native command bridge or local agent runtime. */
class MainActivity : ComponentActivity() {
    private lateinit var webView: WebView
    private lateinit var bridge: ConsoleBridge
    private var bridgeInstalled = false
    private var fileResult: ValueCallback<Array<Uri>>? = null
    private val updater = AppUpdater(this)
    private val frontendUpdater = FrontendUpdater(this)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val statePrefs by lazy { getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE) }

    // Reactive shell UI state rendered by Compose over the persistent WebView.
    private var isLaunching by mutableStateOf(true)
    private var loadingCoverVisible by mutableStateOf(false)
    private var loadingSlow by mutableStateOf(false)
    private var loadErrorMessage by mutableStateOf<String?>(null)
    private var welcomeVisible by mutableStateOf(false)
    private var catalog by mutableStateOf<ConsoleCatalog?>(null)
    // Null until this document publishes V1. Older frontend bundles supply recent chats in the catalog.
    private var cloudHistory by mutableStateOf<List<RecentChat>?>(null)
    private val accountHistory = MobileAccountHistory()
    private var sharedSidebar: ConsoleCatalog? = null
    private var drawerAccount: MobileAccount? = null
    private var sharedWorkspaces: MobileShellViews.Workspaces? = null
    private var legacyPanel: ConsolePanel? = null
    private var sharedPresentation by mutableStateOf<MobileShellPanels.Presentation?>(null)
    private val presentation get() = sharedPresentation?.kind ?: if (bridge.shell.owns("presentation")) "web" else "none"
    private var sharedHeader by mutableStateOf<MobileShellPanels.Header?>(null)
    private var sharedJump by mutableStateOf<MobileShellPanels.Jump?>(null)
    private var sharedSkills: ConsolePanel.Skills? = null
    private var sharedNavigation: MobileShellPanels.Navigation? = null
    private var sharedDevices: MobileShellPanels.Form? = null
    private var sharedMCP: MobileShellPanels.Form? = null
    private var menuPlacement by mutableStateOf<MenuPlacement?>(null)
    private var webDialogOpen by mutableStateOf(false)
    private var headerCommands by mutableStateOf<List<String>>(emptyList())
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
            result.data?.getStringExtra("error")?.let { message ->
                AlertDialog.Builder(this)
                    .setTitle(R.string.unable_to_sign_in)
                    .setMessage(message)
                    .setPositiveButton(R.string.ok, null)
                    .show()
            }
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
            userAgentString += " SeekMoonAndroid/${BuildConfig.VERSION_NAME} SeekMoonNativeNav/1 SeekMoonMobileShell/2"
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false)

        // Reserve this path for the app's frontend. API calls retain the
        // real HTTPS origin, its cookies and the shared account-token and Connect-ticket protocol.
        val release = FrontendUpdater.activate(this)
        val frontend = release?.let { WebViewAssetLoader.InternalStoragePathHandler(this, it) }
            ?: WebViewAssetLoader.AssetsPathHandler(this)
        val assets = WebViewAssetLoader.Builder()
            .setDomain(ConsoleOrigin.HOST)
            .addPathHandler(ConsoleOrigin.ASSET_PATH, frontend)
            .addPathHandler(ConsoleOrigin.FRONTEND_PATH) { path -> frontend.handle("assets/$path") }
            .build()

        val downloads = BlobDownloads(this, webView)
        bridge = ConsoleBridge(this, webView) { event ->
            runOnUiThread { handleBridgeEvent(event) }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val url = request.url
                if (request.isForMainFrame && request.method == "GET" &&
                    ConsoleOrigin.contains(url.toString()) && ConsoleOrigin.servesDocument(url.path)
                ) {
                    val document = release?.let { File(it, "index.html").inputStream() }
                        ?: this@MainActivity.assets.open("index.html")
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
                bridge.shell.navigationStarted()
                themeOverride = ""
                canvasRgb = null
                accountHistory.identify(null)
                drawerAccount = null
                sharedSidebar = null
                sharedWorkspaces = null
                clearSharedPanels()
                legacyPanel = null
                cloudHistory = null
                catalog = null
                bridge.clearPendingRefreshes()
                workspacesRefreshing = false
                resetTransientOverlays()
                if (bridgeInstalled && ConsoleOrigin.contains(url)) {
                    showLoading(url)
                }
            }

            override fun onPageCommitVisible(view: WebView, url: String) {
                bridge.shell.documentCommitted()
            }

            override fun onPageFinished(view: WebView, url: String) {
                CookieManager.getInstance().flush()
                rememberPage(url)
                if (!bridgeInstalled) {
                    finishLoading()
                }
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
    }

    @Composable
    private fun ConsoleShellContent() {
        val activeTheme = when (val panel = activePanel) {
            is ConsolePanel.Settings -> if (panel.navigationToken == null) panel.page.theme else themeOverride
            is ConsolePanel.Skills -> if (panel.token == null) panel.page.theme else themeOverride
            null -> themeOverride
        }
        val darkTheme = isConsoleDarkTheme(activeTheme)
        val windowBgColor = canvasRgb?.let { rgb ->
            Color(red = rgb[0] / 255f, green = rgb[1] / 255f, blue = rgb[2] / 255f)
        }

        SideEffect {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            controller.isAppearanceLightStatusBars = !darkTheme
            controller.isAppearanceLightNavigationBars = !darkTheme
        }

        MoonBitTheme(darkTheme = darkTheme) {
            val backgroundColor = windowBgColor ?: MaterialTheme.colorScheme.background
            Surface(
                modifier = Modifier.fillMaxSize(),
                color = backgroundColor,
            ) {
                Box(modifier = Modifier.fillMaxSize()) {
                    // Persistent WebView inset cleanly for system bars, display cutouts, and smooth IME animations.
                    val webInsets = WindowInsets.systemBars
                        .union(WindowInsets.displayCutout)
                        .union(WindowInsets.ime)
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .windowInsetsPadding(webInsets),
                    ) {
                        val nativeToolbar = catalog?.owner != null && !welcomeVisible && activePanel == null && presentation == "none"
                        val topInset = when (val panel = activePanel) {
                            is ConsolePanel.Skills -> if (panel.token == null) 0.dp else if (panel.page.tabs.isEmpty()) 56.dp else 104.dp
                            is ConsolePanel.Settings -> if (panel.navigationToken != null && panel.page.showsWebContent) 56.dp else 0.dp
                            null -> if (nativeToolbar) 52.dp else 0.dp
                        }
                        AndroidView(
                            factory = { webView },
                            modifier = Modifier.fillMaxSize().padding(top = topInset),
                        )

                        val menu = menuPlacement
                        val currentCatalog = catalog
                        if ((nativeToolbar || menu != null) && !webDialogOpen &&
                            currentCatalog != null &&
                            !welcomeVisible && presentation == "none" &&
                            activePanel == null &&
                            !drawerOpen &&
                            !workspacesOpen &&
                            !loadingCoverVisible
                        ) {
                            val buttonSize = 44f
                            val offsetX = if (nativeToolbar || menu == null) 8f else maxOf(0f, menu.x - (buttonSize - menu.size) / 2f)
                            val offsetY = if (nativeToolbar || menu == null) 4f else maxOf(0f, menu.y - (buttonSize - menu.size) / 2f)
                            FloatingMenuButton(
                                commands = headerCommands,
                                onClick = { openNavigation() },
                                onCommand = { id -> performAction("header", id) },
                                modifier = Modifier.offset(x = offsetX.dp, y = offsetY.dp),
                            )
                        }
                        val jump = sharedJump
                        val header = sharedHeader
                        if ((header != null || jump != null) && presentation == "none" && !drawerOpen && !workspacesOpen &&
                            activePanel == null && !welcomeVisible && !loadingCoverVisible) {
                            Row(modifier = Modifier.align(Alignment.TopEnd).padding(end = 8.dp)) {
                                if (jump != null) TextButton(onClick = {
                                    if (sharedJump == jump && presentation == "none") {
                                        bridge.shell.command(MobileCommand.jumpToLatest(jump.token))
                                    }
                                }) { Text(jump.label) }
                                if (header != null && header.actions.isNotEmpty()) ChatActionsMenu(header.actions) { id ->
                                    if (sharedHeader == header && presentation == "none") {
                                        bridge.shell.command(MobileCommand.control(ControlDomain.CHAT_HEADER, header.token, id))
                                    }
                                }
                            }
                        }
                    }

                    // Native Settings or Skills overlays.
                    when (val panel = activePanel) {
                        is ConsolePanel.Settings -> {
                            ConsoleSettingsOverlay(
                                page = panel.page,
                                darkTheme = darkTheme,
                                onOverview = { settingsAction(panel, "back") },
                                onAction = { id -> settingsAction(panel, id) },
                                modifier = Modifier.align(Alignment.TopStart),
                            )
                        }
                        is ConsolePanel.Skills -> {
                            ConsoleSkillsBarOverlay(
                                page = panel.page,
                                onAction = { id -> skillsAction(panel, id) },
                                modifier = Modifier.align(Alignment.TopStart),
                            )
                        }
                        null -> Unit
                    }

                    // Full-screen Remote Workspaces browser.
                    val currentCatalog = catalog
                    AnimatedVisibility(
                        visible = workspacesOpen && currentCatalog != null && !welcomeVisible,
                        enter = fadeIn(),
                        exit = fadeOut(),
                    ) {
                        if (currentCatalog != null) {
                            RemoteWorkspacesScreen(
                                remote = currentCatalog.remote,
                                refreshing = workspacesRefreshing,
                                darkTheme = darkTheme,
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

                    // Native slide-over Sidebar Drawer with scrim and swipe-to-close.
                    AnimatedVisibility(
                        visible = drawerOpen && currentCatalog != null && !welcomeVisible,
                        enter = fadeIn(),
                        exit = fadeOut(),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(Color.Black.copy(alpha = 0.36f))
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = null,
                                    onClick = { drawerOpen = false },
                                ),
                        )
                    }

                    AnimatedVisibility(
                        visible = drawerOpen && currentCatalog != null && !welcomeVisible,
                        enter = slideInHorizontally(initialOffsetX = { -it }),
                        exit = slideOutHorizontally(targetOffsetX = { -it }),
                    ) {
                        if (currentCatalog != null) {
                            var dragOffsetX by remember { mutableFloatStateOf(0f) }
                            val dismissThresholdPx = with(LocalDensity.current) { 88.dp.toPx() }
                            SidebarDrawerPanel(
                                catalog = currentCatalog,
                                recentChats = cloudHistory ?: currentCatalog.chats,
                                onOpenChat = ::openRecentChat,
                                onAction = { action, id -> performAction(action, id, currentCatalog) },
                                onOpenWorkspaces = {
                                    drawerOpen = false
                                    workspacesOpen = true
                                },
                                onClose = { drawerOpen = false },
                                modifier = Modifier
                                    .offset { IntOffset(dragOffsetX.roundToInt(), 0) }
                                    .pointerInput(Unit) {
                                        detectHorizontalDragGestures(
                                            onDragEnd = {
                                                if (dragOffsetX <= -dismissThresholdPx) {
                                                    drawerOpen = false
                                                }
                                                dragOffsetX = 0f
                                            },
                                            onDragCancel = { dragOffsetX = 0f },
                                            onHorizontalDrag = { _, dragAmount ->
                                                dragOffsetX = (dragOffsetX + dragAmount).coerceAtMost(0f)
                                            },
                                        )
                                    },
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
            is ConsoleBridgeEvent.Update -> {
                webDialogOpen = event.covered
                if (!bridge.shell.owns("appearance")) {
                    themeOverride = event.theme
                    canvasRgb = event.canvasRgb
                }
                if (!bridge.shell.owns("chatHeader")) headerCommands = event.commands
                if (!bridge.shell.owns("sidebar")) {
                    menuPlacement = event.menu
                    catalog = event.catalog
                }
                if (catalog == null) {
                    drawerOpen = false
                    workspacesOpen = false
                }
            }
            is ConsoleBridgeEvent.CloudHistory -> cloudHistory = event.chats
            is ConsoleBridgeEvent.OpenDrawer -> {
                if (bridge.shell.owns("sidebar")) return
                if (event.catalog != null) {
                    catalog = event.catalog
                    openNavigation()
                } else {
                    bridge.performNavAction("webSidebar")
                }
            }
            is ConsoleBridgeEvent.Panel -> {
                legacyPanel = when (val panel = event.panel) {
                    is ConsolePanel.Skills -> panel.takeUnless { bridge.shell.owns("skills") }
                    is ConsolePanel.Settings -> panel.takeUnless { bridge.shell.owns("settingsNavigation") }
                    null -> null
                }
                updateSharedPanel()
            }
            is ConsoleBridgeEvent.RefreshDone -> Unit
            is ConsoleBridgeEvent.ShellConnected -> {
                if ("appearance" in event.domains) {
                    themeOverride = ""
                    canvasRgb = null
                }
                if ("cloudHistory" in event.domains) cloudHistory = emptyList()
                if ("sidebar" in event.domains) {
                    catalog = null
                    menuPlacement = null
                }
                if ("presentation" in event.domains) {
                    clearSharedPanels()
                    activePanel = null
                }
                if ("chatHeader" in event.domains) headerCommands = emptyList()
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
                        legacyPanel = null
                        resetTransientOverlays()
                        updateSharedPanel()
                    }
                    if (bridge.shell.owns("cloudHistory")) cloudHistory = accountHistory.chats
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
                "chatHeader" -> sharedHeader = MobileShellPanels.header(scopedControls(event.data))
                "transcript" -> sharedJump = MobileShellPanels.jump(scopedControls(event.data))
            }
            is ConsoleBridgeEvent.ShellEvent -> {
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
        sharedSkills = null
        sharedNavigation = null
        sharedDevices = null
        sharedMCP = null
    }

    private fun scopedControls(data: JSONObject?) = data?.takeIf { sharedPresentation?.matches(it) == true }

    private fun updateSharedPanel() {
        if (!bridge.shell.owns("presentation")) {
            activePanel = legacyPanel
            return
        }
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
            "web" -> legacyPanel
            else -> null
        }
    }

    private fun skillsAction(panel: ConsolePanel.Skills, id: String) {
        if (activePanel != panel) return
        if (panel.token != null) {
            bridge.shell.command(MobileCommand.control(ControlDomain.SKILLS, panel.token, id))
        } else bridge.performSkillsAction(id)
    }

    private fun settingsAction(panel: ConsolePanel.Settings, id: String) {
        if (activePanel != panel) return
        if (panel.navigationToken == null) {
            if (id == "back") bridge.openSettingsOverview() else bridge.performSettingsAction(id)
        } else if (id == "back" || id == "close" || panel.page.sections.any { it.id == id }) {
            bridge.shell.command(MobileCommand.control(ControlDomain.SETTINGS_NAVIGATION, panel.navigationToken, id))
        } else if (panel.formDomain != null && panel.formToken != null) {
            bridge.shell.command(MobileCommand.control(panel.formDomain, panel.formToken, id))
        }
    }

    private fun updateSharedCatalog() {
        if (!bridge.shell.owns("sidebar")) return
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
                legacyPanel = null
                catalog = null
                cloudHistory = emptyList()
                finishLoading()
            }
            else -> finishLoading()
        }
    }

    private fun openNavigation() {
        if (webDialogOpen) return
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
        if (bridge.shell.owns("cloudHistory") && accountHistory.chats.none { it.id == id }) return
        hideKeyboard()
        bridge.openRecentChat(id) { handled -> finishNavigation(handled, close = true) }
    }

    private fun performAction(action: String, id: String?, source: ConsoleCatalog? = catalog) {
        hideKeyboard()
        if (bridge.shell.owns("sidebar") && action != "header") {
            val current = source ?: return
            val owner = current.owner ?: return
            if (owner != drawerAccount || owner != catalog?.owner) return
            val name = if (action == "tool") id else action
            if (name == null || current.tools.none { it.id == name && it.enabled }) return
            bridge.shell.command(MobileCommand.sidebar(owner, name)) { handled ->
                finishNavigation(handled, close = name != "retry")
            }
            return
        }
        bridge.performNavAction(action, id) { handled ->
            finishNavigation(handled, close = action != "more" && action != "retry" && action != "header")
        }
    }

    private fun workspaceAction(project: CatalogProject, action: WorkspaceAction) {
        if (!bridge.shell.owns("workspaces")) {
            when (action) {
                WorkspaceAction.NewConversation -> performAction("newWork", project.id)
                is WorkspaceAction.OpenConversation -> performAction("chat", action.session)
                WorkspaceAction.ShowMore -> performAction("more", project.id)
            }
            return
        }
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
        if (bridge.shell.owns("workspaces")) {
            val current = sharedWorkspaces ?: return
            if (current.owner != drawerAccount || !current.remote.canRefresh) return
            workspacesRefreshing = true
            bridge.shell.command(MobileCommand.refreshDevices(current.owner)) {
                workspacesRefreshing = false
            }
            return
        }
        workspacesRefreshing = true
        bridge.refreshWorkspaces {
            runOnUiThread { workspacesRefreshing = false }
        }
    }

    private fun launchSignIn(method: SignInMethod?) {
        val intent = Intent(this, SignInActivity::class.java).apply {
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
        menuPlacement = null
        webDialogOpen = false
    }

    private fun handleBack() {
        when (val panel = activePanel) {
            is ConsolePanel.Settings -> {
                val picker = panel.page.picker
                when {
                    picker != null -> settingsAction(panel, picker.close)
                    !panel.page.overview -> settingsAction(panel, "back")
                    else -> settingsAction(panel, panel.page.close)
                }
                return
            }
            is ConsolePanel.Skills -> {
                skillsAction(panel, panel.page.close.id)
                return
            }
            null -> Unit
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
                if (!handled) navigateBack()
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
        frontendUpdater.onStart()
    }

    override fun onStop() {
        rememberPage(webView.url)
        updater.onStop()
        frontendUpdater.onStop()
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
        bridge.clearPendingRefreshes()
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
