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
import android.view.View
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
import android.widget.FrameLayout
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import androidx.viewpager2.widget.ViewPager2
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
    private lateinit var webView: TranscriptWebView
    private lateinit var bridge: ConsoleBridge
    private var bridgeInstalled = false
    private var fileResult: ValueCallback<Array<Uri>>? = null
    private val updater = AppUpdater(this)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val statePrefs by lazy { getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE) }

    // Count transitions, not just final values: opening then closing a drawer also
    // invalidates an outstanding Back even though the screen looks the same again.
    private var navigationGeneration = 0L
    private var backRequestId = 0L
    private var pendingBack: Long? = null
    private var imeOnScreen: () -> Boolean = { false }

    private inner class NavigationState<T>(initial: T) {
        private var current by mutableStateOf(initial)
        operator fun getValue(owner: MainActivity, property: kotlin.reflect.KProperty<*>): T = current
        operator fun setValue(owner: MainActivity, property: kotlin.reflect.KProperty<*>, value: T) {
            if (current != value) {
                navigationGeneration++
                current = value
            }
        }
    }

    // Reactive shell UI state rendered by Compose over the persistent WebView.
    private var isLaunching = true
    private var loadingCoverVisible by NavigationState(false)
    private var launchCover by mutableStateOf(LaunchCoverModel(isLaunching = true))
    private val loadErrorMessage get() = if (loadingCoverVisible) launchCover.errorMessage else null
    private var signInErrorMessage by mutableStateOf<String?>(null)
    private var welcomeVisible by NavigationState(false)
    private var catalog by mutableStateOf<ConsoleCatalog?>(null)
    private var cloudHistory by mutableStateOf<List<RecentChat>>(emptyList())
    private val accountHistory = MobileAccountHistory()
    private var sharedSidebar: ConsoleCatalog? = null
    private var drawerAccount: MobileAccount? = null
    private var sharedWorkspaces: MobileShellViews.Workspaces? = null
    private var sharedPresentation by NavigationState<MobileShellPanels.Presentation?>(null)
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
    private var activePanel by NavigationState<ConsolePanel?>(null)
    private var paging by mutableStateOf(false)
    private var overlayHeight by mutableStateOf(0)
    private var drawerOpen by NavigationState(false)
    private var workspacesOpen by NavigationState(false)
    private var workspacesRefreshing by mutableStateOf(false)

    private var failedPage: String? = null
    private var restoringPage: String? = null
    private var unavailablePage: String? = null

    private val slowLoadRunnable = Runnable {
        if (loadingCoverVisible && loadErrorMessage == null) {
            launchCover = launchCover.copy(slow = true)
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

        webView = TranscriptWebView(this)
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
                navigationGeneration++
                pendingBack = null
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

        installShell()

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

    private val drawerAllowed get() = catalog != null && !welcomeVisible && !loadingCoverVisible &&
        !workspacesOpen && activePanel == null && presentation == "none"

    @OptIn(ExperimentalLayoutApi::class)
    private fun shellContent(id: Int, content: @Composable (Boolean, Color) -> Unit) = ComposeView(this).apply {
        this.id = id
        // Do not consume insets before sibling pages/overlays see them on Android 10 and below.
        consumeWindowInsets = false
        setContent {
            val dark = isConsoleDarkTheme(themeOverride)
            MoonBitTheme(darkTheme = dark) {
                val canvas = canvasRgb?.let { Color(it[0], it[1], it[2]) } ?: MaterialTheme.colorScheme.background
                content(dark, canvas)
            }
        }
    }

    private fun installShell() {
        val root = FrameLayout(this)
        val sidebar = FrameLayout(this).apply {
            addView(shellContent(R.id.sidebar_content) { _, _ -> SidebarContent() })
        }
        val chat = FrameLayout(this).apply {
            addView(webView)
            addView(shellContent(R.id.chat_controls) { dark, canvas -> ChatControls(dark, canvas) })
        }
        val pager = ViewPager2(this).apply {
            orientation = ViewPager2.ORIENTATION_HORIZONTAL
            offscreenPageLimit = 1
            isUserInputEnabled = drawerAllowed
            adapter = ShellPages(sidebar, chat)
            setCurrentItem(1, false)
            registerOnPageChangeCallback(object : ViewPager2.OnPageChangeCallback() {
                override fun onPageSelected(position: Int) {
                    drawerOpen = position == 0
                    if (drawerOpen) hideKeyboard()
                }

                override fun onPageScrollStateChanged(state: Int) {
                    paging = state != ViewPager2.SCROLL_STATE_IDLE
                    if (state == ViewPager2.SCROLL_STATE_DRAGGING) hideKeyboard()
                }
            })
        }
        root.addView(pager)
        var wasInWorkspaces = false
        root.addView(shellContent(R.id.shell_overlays) { dark, canvas ->
            val allowed = drawerAllowed
            val target = if (drawerOpen) 0 else 1
            val inWorkspaces = workspacesOpen
            val covered = overlayCoversChat
            SideEffect {
                root.setBackgroundColor(canvas.toArgb())
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.isAppearanceLightStatusBars = !dark
                controller.isAppearanceLightNavigationBars = !dark
                pager.importantForAccessibility = if (covered) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                    else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
                pager.isUserInputEnabled = allowed
                // Change the underlay before the first exit frame, never during entry.
                if (!inWorkspaces && pager.currentItem != target) {
                    pager.setCurrentItem(target, !wasInWorkspaces && !covered)
                }
                wasInWorkspaces = inWorkspaces
            }
            ShellOverlays()
        })
        setContentView(root)
    }

    @Composable
    private fun SidebarContent() {
        val currentCatalog = catalog ?: return
        if (welcomeVisible) return
        SidebarDrawerPanel(
            open = drawerOpen && drawerAllowed,
            catalog = currentCatalog,
            recentChats = cloudHistory,
            onOpenChat = ::openRecentChat,
            onAction = { performAction(it, currentCatalog) },
            onNewCloudChat = { repository -> performNewCloud(repository, currentCatalog) },
            onOpenWorkspaces = {
                hideKeyboard()
                workspacesOpen = true
            },
            onClose = { drawerOpen = false },
        )
    }

    private val overlayCoversChat: Boolean
        get() = workspacesOpen || welcomeVisible || loadingCoverVisible ||
            (activePanel as? ConsolePanel.Settings)?.page?.showsWebContent == false

    @OptIn(ExperimentalLayoutApi::class)
    @Composable
    private fun ChatControls(darkTheme: Boolean, backgroundColor: Color) {
        val currentCatalog = catalog
        val panelSnapshot = activePanel
        val mainContentCovered = (drawerOpen && !paging) || overlayCoversChat

        val showComposer = composer.editor?.covered == false && presentation == "none" &&
            !mainContentCovered
        val ime = WindowInsets.ime
        val density = LocalDensity.current
        SideEffect { imeOnScreen = { ime.getBottom(density) > 0 } }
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
            val header = sharedHeader
            val headerActions = header?.actions.orEmpty()
            val nativeToolbar = currentCatalog?.owner != null
            val showChatHeader = (nativeToolbar || headerActions.isNotEmpty()) &&
                !welcomeVisible && panelSnapshot == null && presentation == "none"
            var headerHeight by remember { mutableStateOf(0) }
            val topInset = when {
                showChatHeader -> headerHeight
                panelSnapshot is ConsolePanel.Skills -> overlayHeight
                panelSnapshot is ConsolePanel.Settings && panelSnapshot.page.showsWebContent -> overlayHeight
                else -> 0
            }
            if (!overlayCoversChat) SideEffect { webView.barHeight = topInset }

            val jump = sharedJump
            var lastJumpLabel by remember { mutableStateOf("") }
            if (jump != null) lastJumpLabel = jump.label
            val showJump = jump != null && presentation == "none" &&
                !mainContentCovered && activePanel == null
            Box(
                Modifier.matchParentSize().padding(top = with(density) { topInset.toDp() })
                    .imePadding().clipToBounds(),
                contentAlignment = Alignment.BottomCenter,
            ) {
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
                    actions = headerActions,
                    onAction = { id ->
                        if (header != null && sharedHeader == header && presentation == "none") {
                            bridge.shell.command(MobileCommand.control(ControlDomain.CHAT_HEADER, header.token, id))
                        }
                    },
                    modifier = Modifier.align(Alignment.TopStart).onSizeChanged { headerHeight = it.height },
                )
            }
        }
    }

    @Composable
    private fun ShellOverlays() {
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

        val currentCatalog = catalog
        val measureBar = Modifier.onSizeChanged { overlayHeight = it.height }
        Box(Modifier.fillMaxSize()) {
            // Native Settings or Skills overlays.
            when (val panel = activePanel) {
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
                        onClose = {
                            drawerOpen = false
                            workspacesOpen = false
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
                    model = launchCover,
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

    private fun handleBridgeEvent(event: ConsoleBridgeEvent) {
        when (event) {
            is ConsoleBridgeEvent.Loading -> {
                if (event.inline && !isLaunching) {
                    loadingCoverVisible = false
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

    private fun performNewCloud(repository: String?, source: ConsoleCatalog) {
        val owner = source.owner
        if (owner != drawerAccount || owner != catalog?.owner) return
        if (source.tools.none { it.id == "newCloud" && it.enabled }) return
        hideKeyboard()
        bridge.shell.command(MobileCommand.sidebar(owner, "newCloud", repository = repository)) { handled ->
            finishNavigation(handled, close = true)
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
        launchCover = LaunchCoverModel(isLaunching)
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
        // Keep the last displayed model alive through AnimatedVisibility's exit.
        loadingCoverVisible = false
        isLaunching = false
    }

    private fun showLoadError(url: String?, message: String) {
        mainHandler.removeCallbacks(slowLoadRunnable)
        resetTransientOverlays()
        if (ConsoleOrigin.isPage(url)) failedPage = url
        isLaunching = false
        launchCover = LaunchCoverModel(isLaunching = false, errorMessage = message)
        loadingCoverVisible = true
    }

    private fun resetTransientOverlays() {
        drawerOpen = false
        workspacesOpen = false
        activePanel = null
    }

    private fun handleBack() {
        // MIUI can forward the same Back after the IME has started hiding. The
        // target is already hidden then, but the animated inset is still nonzero.
        if (imeOnScreen()) {
            hideKeyboard()
            return
        }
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
            if (pendingBack != null) return
            val generation = navigationGeneration
            val request = ++backRequestId
            pendingBack = request
            bridge.dispatchWebBack { handled ->
                if (pendingBack != request) return@dispatchWebBack
                pendingBack = null
                if (handled || generation != navigationGeneration || isFinishing || isDestroyed) return@dispatchWebBack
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
        (webView.parent as? ViewGroup)?.removeView(webView)
        webView.destroy()
        super.onDestroy()
    }

    private companion object {
        const val STATE_PREFS = "console_state"
        const val KEY_LAST_PAGE = "last_page"
        const val SLOW_LOAD_TIMEOUT_MS = 12_000L
    }
}
