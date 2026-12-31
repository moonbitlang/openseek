package com.moonbit.openseek

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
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
import androidx.activity.compose.BackHandler
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.*
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.core.view.WindowCompat
import androidx.lifecycle.lifecycleScope
import androidx.viewpager2.widget.ViewPager2
import androidx.webkit.WebViewAssetLoader
import kotlinx.coroutines.delay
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

/** Remote client only. The persistent WebView owns the document, not the native navigation stack. */
class MainActivity : ComponentActivity() {
    private lateinit var webView: TranscriptWebView
    private lateinit var bridge: ConsoleBridge
    private lateinit var downloads: BlobDownloads
    private lateinit var deviceLocation: DeviceLocationBridge
    private lateinit var shell: ShellState
    private var fileResult: ValueCallback<Array<Uri>>? = null
    private val updater = AppUpdater(this)
    private val statePrefs by lazy { getSharedPreferences(STATE_PREFS, Context.MODE_PRIVATE) }
    private var backRequestId = 0L
    private var pendingBack: Long? = null
    private var imeOnScreen: () -> Boolean = { false }
    private var workspaceBarHeight by mutableIntStateOf(0)
    private val rendererGone get() = shell.hostRecovery?.reason == HostRecoveryReason.RENDER_PROCESS_GONE

    private val signIn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (rendererGone) return@registerForActivityResult
        val account = result.data?.getStringExtra("account")
        if (result.resultCode == Activity.RESULT_OK && account != null && ConsoleOrigin.contains(webView.url)) {
            // Refresh the frontend's destination without ever putting the account in a URL.
            shell.welcomeVisible = false
            shell.showLoading(webView.url ?: ConsoleOrigin.HOME_URL)
            webView.evaluateJavascript(
                "localStorage.setItem('seekmoon.account.v1', ${JSONObject.quote(account)});location.reload();", null,
            )
        } else {
            // Release the frontend's pending sign-in after cancellation or denial.
            if (!shell.welcomeVisible && ConsoleOrigin.contains(webView.url)) webView.reload()
            shell.signInErrorMessage = result.data?.getStringExtra("error")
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
            userAgentString += " SeekMoonAndroid/${BuildConfig.VERSION_NAME} SeekMoonMobileShell/2"
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false)

        shell = ShellState(
            send = { command, done -> bridge.shell.command(command, done) },
            settingsTitle = getString(R.string.settings),
            openUrl = { openExternal(it.toUri()) }, loadUrl = webView::loadUrl, rememberPage = ::rememberPage,
            hideKeyboard = ::hideKeyboard, itemUnavailable = { toast(R.string.item_unavailable) },
            diagnostic = { domain, reason -> Log.w("MobileShell", "$domain: $reason") },
        )
        bridge = ConsoleBridge(webView, lifecycleScope) { event ->
            bridge.shell.documentId?.let { shell.onBridgeEvent(it, event) }
        }
        downloads = BlobDownloads(this, webView, activeDocumentId = { bridge.shell.documentId },
            onExportSaveResult = { reqId, _, outcome, onSettled ->
                bridge.shell.command(MobileCommand.exportSaveResult(reqId, outcome)) { ok -> onSettled(ok) }
            },
        )
        downloads.install()
        val bridgeInstalled = bridge.install(downloads.isSupported)
        deviceLocation = DeviceLocationBridge(this, webView)
        deviceLocation.install()
        webView.webViewClient = documentClient()
        webView.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(
                view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams,
            ): Boolean {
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
        installShell()
        if (!bridgeInstalled) {
            shell.showBridgeUnavailable()
        } else if (savedInstanceState == null || webView.restoreState(savedInstanceState) == null) {
            val savedRoute = ConsoleOrigin.restorableUrl(statePrefs.getString(KEY_LAST_PAGE, null))
            shell.restoringPage = savedRoute?.takeUnless { it == ConsoleOrigin.HOME_URL }
            load(savedRoute ?: ConsoleOrigin.ENTRY_URL)
        } else {
            shell.isLaunching = false
        }
        updater.restoreState(savedInstanceState)
    }

    private fun documentClient(): WebViewClient {
        val frontend = WebViewAssetLoader.AssetsPathHandler(this)
        val loader = WebViewAssetLoader.Builder()
            .setDomain(ConsoleOrigin.HOST)
            .addPathHandler(ConsoleOrigin.ASSET_PATH, frontend)
            .addPathHandler(ConsoleOrigin.FRONTEND_PATH) { path -> frontend.handle("assets/$path") }
            .build()
        return object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val url = request.url
                if (request.isForMainFrame && request.method == "GET" &&
                    ConsoleOrigin.contains(url.toString()) && ConsoleOrigin.servesDocument(url.path)
                ) {
                    return WebResourceResponse("text/html", "utf-8", assets.open("index.html"))
                }
                return loader.shouldInterceptRequest(url)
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
                    openExternal(uri)
                }
                return true
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                pendingBack = null
                downloads.documentReplaced()
                deviceLocation.documentReplaced()
                shell.onPageStarted()
                bridge.shell.navigationStarted()
                if (ConsoleOrigin.contains(url)) shell.showLoading(url)
            }

            override fun onPageCommitVisible(view: WebView, url: String) = bridge.shell.documentCommitted()

            override fun onPageFinished(view: WebView, url: String) {
                CookieManager.getInstance().flush()
                rememberPage(url)
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame && !isFinishing) {
                    shell.showLoadError(request.url.toString(), "HTTP ${response.statusCode}")
                }
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && !isFinishing) {
                    shell.showLoadError(request.url.toString(), error.description.toString())
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                pendingBack = null
                shell.renderProcessGone()
                destroyDocument()
                return true
            }
        }
    }

    @OptIn(ExperimentalLayoutApi::class)
    private fun shellContent(id: Int, content: @Composable (Boolean, Color) -> Unit) = ComposeView(this).apply {
        this.id = id
        // Insets must reach both pages and the overlays on Android 10 and below.
        consumeWindowInsets = false
        setContent {
            val dark = isConsoleDarkTheme(shell.appearance?.mode.orEmpty())
            MoonBitTheme(darkTheme = dark) {
                val canvas = shell.appearance?.canvas?.let { Color(it[0], it[1], it[2]) } ?: MaterialTheme.colorScheme.background
                content(dark, canvas)
            }
        }
    }

    private fun installShell() {
        val root = FrameLayout(this)
        val sidebar = FrameLayout(this).apply {
            addView(shellContent(R.id.sidebar_content) { _, _ -> if (!shell.wideLayout) SidebarContent() })
        }
        val chat = FrameLayout(this).apply {
            addView(webView)
            addView(shellContent(R.id.chat_controls) { dark, canvas -> ChatControls(dark, canvas) })
        }
        val pager = ViewPager2(this).apply {
            orientation = ViewPager2.ORIENTATION_HORIZONTAL
            offscreenPageLimit = 1
            isUserInputEnabled = false
            adapter = ShellPages(sidebar, chat)
            setCurrentItem(1, false)
            registerOnPageChangeCallback(object : ViewPager2.OnPageChangeCallback() {
                override fun onPageSelected(position: Int) {
                    shell.drawerOpen = position == 0 && !shell.wideLayout
                    if (shell.drawerOpen) hideKeyboard()
                }

                override fun onPageScrollStateChanged(state: Int) {
                    shell.paging = state != ViewPager2.SCROLL_STATE_IDLE
                    if (state == ViewPager2.SCROLL_STATE_DRAGGING) hideKeyboard()
                }
            })
        }
        root.addView(pager)
        var wasInWorkspaces = false
        root.addView(shellContent(R.id.shell_overlays) { dark, canvas ->
            val wideLayout = LocalConfiguration.current.screenWidthDp >= 600
            val swipe = !wideLayout && shell.drawerAllowed
            val target = if (!wideLayout && shell.drawerOpen) 0 else 1
            val inWorkspaces = shell.workspacesOpen
            val covered = shell.covered
            val webWorkspace = shell.webWorkspace
            val interactive = shell.webInteractive
            val canQuote = shell.canQuote
            val quote = remember(shell.documentId, shell.presentation, shell.composer.editor?.token) { shell::quote }
            val ime = WindowInsets.ime
            val density = LocalDensity.current
            SideEffect {
                imeOnScreen = { ime.getBottom(density) > 0 }
                shell.wideLayout = wideLayout
                if (wideLayout) shell.drawerOpen = false
                root.setBackgroundColor(canvas.toArgb())
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.isAppearanceLightStatusBars = !dark
                controller.isAppearanceLightNavigationBars = !dark
                pager.importantForAccessibility = if (covered) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                    else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
                sidebar.visibility = if (webWorkspace) View.INVISIBLE else View.VISIBLE
                pager.isUserInputEnabled = swipe
                if (!inWorkspaces && pager.currentItem != target) {
                    pager.setCurrentItem(target, !wideLayout && !wasInWorkspaces && !covered && !webWorkspace)
                }
                wasInWorkspaces = inWorkspaces
                if (!rendererGone) {
                    webView.setWebInteractive(interactive)
                    webView.quoteEnabled = canQuote
                    webView.onQuoteSelection = quote
                }
            }
            CompositionLocalProvider(LocalFormEditFailure provides shell.editFailureCount) {
                ShellOverlays(wideLayout)
            }
            // Register after full-screen forms so the IME and transient UI always go first.
            BackHandler { handleBack() }
        })
        setContentView(root)
    }

    @Composable
    private fun SidebarContent(modifier: Modifier = Modifier) {
        val catalog = shell.catalog ?: return
        if (shell.welcomeVisible) return
        key(catalog.owner) {
            SidebarDrawerPanel(
                open = shell.showSidebar || (shell.drawerOpen && shell.drawerAllowed),
                catalog = catalog, history = shell.history,
                onOpenChat = shell::openRecentChat, onHistoryAction = shell::historyAction,
                onAction = { shell.sidebarAction(catalog, it) },
                onOpenWorkspaces = {
                    hideKeyboard()
                    shell.workspacesOpen = true
                },
                onClose = { if (shell.wideLayout) shell.wideSidebarOpen = false else shell.drawerOpen = false },
                modifier = modifier,
            )
        }
    }

    @OptIn(ExperimentalLayoutApi::class)
    @Composable
    private fun ChatControls(darkTheme: Boolean, backgroundColor: Color) {
        val currentCatalog = shell.catalog
        val visible = shell.chatVisible && shell.recovery == null
        val bottomBar = resolveBottomBar(shell.composer.editor, shell.chatBanner, visible)
        val editable = bottomBar is ComposerBottomBar.Editable
        val composerIme = editable && WindowInsets.isImeVisible
        LaunchedEffect(shell.documentId, composerIme) {
            if (!rendererGone && shell.documentId != null && ConsoleOrigin.contains(webView.url)) {
                webView.evaluateJavascript(
                    "document.documentElement.toggleAttribute('data-composer-ime', $composerIme);" +
                        "requestAnimationFrame(()=>{const t=document.getElementById('transcript');" +
                        "if(t)t.dispatchEvent(new Event('scroll'));});", null,
                )
            }
        }
        val density = LocalDensity.current
        val safe = WindowInsets.systemBars.union(WindowInsets.displayCutout)
        val keyboard = WindowInsets.ime.exclude(safe)
        val source = WindowInsets.imeAnimationSource.exclude(safe)
        val target = WindowInsets.imeAnimationTarget.exclude(safe)
        var controlsHeight by remember { mutableIntStateOf(0) }
        LaunchedEffect(shell.documentId, editable, density, keyboard, source, target) {
            if (shell.documentId == null) return@LaunchedEffect
            snapshotFlow {
                val height = if (editable) keyboard.getBottom(density) else 0
                if (height == 0) return@snapshotFlow 0f
                // Fade out the controls' share of the offset with the IME, not its visibility flag.
                val start = source.getBottom(density)
                val end = target.getBottom(density)
                val full = if (minOf(start, end) == 0) maxOf(start, end, height) else height
                height + controlsHeight * (height.toFloat() / full)
            }.collect { overlap ->
                if (!rendererGone && ConsoleOrigin.contains(webView.url)) {
                    webView.evaluateJavascript(
                        "document.documentElement.style.setProperty('--empty-chat-y', (-$overlap / (2 * devicePixelRatio)) + 'px');",
                        null,
                    )
                }
            }
        }
        val sidebarWidth = if (shell.showSidebar) 300.dp else 0.dp
        val header = shell.header
        val actions = header?.actions.orEmpty()
        val showHeader = shell.target == PresentationTarget.None && (currentCatalog != null || actions.isNotEmpty())
        var headerHeight by remember { mutableIntStateOf(0) }
        val webWorkspace = shell.webWorkspace
        val hasDocumentToolbar = shell.documentToolbar?.takeIf { webWorkspace } != null
        LaunchedEffect(shell.documentId, hasDocumentToolbar) {
            val docId = shell.documentId
            if (!rendererGone && docId != null && ConsoleOrigin.contains(webView.url)) {
                val quotedId = JSONObject.quote(docId)
                val script = if (hasDocumentToolbar) {
                    "if(window.consoleMobileShellV2?.documentId===$quotedId){" +
                        "cancelAnimationFrame(document.documentElement.clearDocumentToolbar);" +
                        "document.documentElement.dataset.documentToolbar='compact';}"
                } else {
                    "if(window.consoleMobileShellV2?.documentId===$quotedId){" +
                        "document.documentElement.clearDocumentToolbar=requestAnimationFrame(()=>{" +
                        "delete document.documentElement.dataset.documentToolbar;});}"
                }
                webView.evaluateJavascript(script, null)
            }
        }
        val top = when {
            webWorkspace -> workspaceBarHeight
            showHeader -> headerHeight
            else -> 0
        }
        val imeInset = if (webWorkspace) keyboard.getBottom(density) else 0
        SideEffect {
            if (!rendererGone) {
                webView.sidebarInsetPx = with(density) { sidebarWidth.roundToPx() }
                webView.barHeight = top
                webView.imeInsetPx = imeInset
            }
        }
        if (webWorkspace) return
        Box(Modifier.fillMaxSize()) {
            if (shell.showSidebar) SidebarContent(Modifier.width(sidebarWidth).align(Alignment.TopStart))
            Box(
                Modifier.fillMaxSize().padding(start = sidebarWidth)
                    .windowInsetsPadding(safe)
                    .then(if (shell.chatVisible) Modifier else Modifier.clearAndSetSemantics {}),
            ) {
                Box(Modifier.matchParentSize().padding(top = with(density) { top.toDp() }).imePadding().clipToBounds(),
                    contentAlignment = Alignment.BottomCenter) {
                    shell.recovery?.let { page ->
                        ConsoleRecoveryOverlay(FormRecovery(page, requireNotNull(shell.presentation).id,
                            { shell.perform(page.token, it) }, shell::openLink))
                    }
                    Column(Modifier.fillMaxWidth().onSizeChanged { controlsHeight = it.height },
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        val jump = shell.jump
                        AnimatedVisibility(
                            visible = visible && jump != null, enter = fadeIn(tween(150)), exit = fadeOut(tween(120)),
                            modifier = Modifier.zIndex(1f),
                        ) {
                            if (jump != null) JumpToLatestButton(
                                label = jump.label, onClick = { shell.jumpToLatest(jump) },
                                modifier = Modifier.padding(bottom = if (bottomBar == ComposerBottomBar.Hidden) 76.dp else 4.dp),
                            )
                        }
                        if (visible) QuestionFloatingBar(shell.questionSession, Modifier.padding(horizontal = 12.dp))
                        ConsoleComposer(
                            bottomBar = bottomBar, session = shell.composer, controls = shell.composerControls,
                            darkTheme = darkTheme, canvasColor = backgroundColor,
                            focusToken = shell.focusToken, consumeFocus = shell::consumeFocus,
                            onBannerAction = { token, id -> shell.control(ControlDomain.CHAT_BANNER, token, id) },
                            onOpenUrl = shell::openLink,
                        )
                    }
                }
                if (showHeader) {
                    val title = shell.cloudHistory.firstOrNull { it.current }?.title
                        ?: currentCatalog?.remote?.projects?.asSequence()?.flatMap { it.chats.asSequence() }
                            ?.firstOrNull { it.current }?.title ?: stringResource(R.string.app_name)
                    ChatTopBar(
                        title = title, backgroundColor = backgroundColor, showNavigation = currentCatalog != null,
                        onOpenNavigation = {
                            if (shell.wideLayout) shell.wideSidebarOpen = !shell.wideSidebarOpen else shell.openNavigation()
                        },
                        actions = actions,
                        onAction = { id -> header?.let { shell.control(ControlDomain.CHAT_HEADER, it.token, id) } },
                        modifier = Modifier.align(Alignment.TopStart).onSizeChanged { headerHeight = it.height },
                    )
                }
            }
        }
    }

    @Composable
    private fun BoxScope.Destination(wideLayout: Boolean) {
        val presentation = shell.presentation ?: return
        val page = shell.formPage
        val token = shell.formToken
        val edit: (String, String) -> Unit = { id, value ->
            if (token != null && shell.presentation === presentation) shell.edit(token, id, value)
        }
        val action: (String) -> Unit = { id ->
            if (token != null && shell.presentation === presentation) shell.perform(token, id)
        }
        val instance = presentation.id
        key(shell.documentId, instance) {
            when (val target = presentation.target) {
                is PresentationTarget.Settings -> shell.settings?.let { panel ->
                    ConsoleSettingsOverlay(
                        page = panel.page, onOverview = { shell.settingsAction(panel, "back") },
                        onAction = { shell.settingsAction(panel, it) }, formPage = page,
                        appearancePage = shell.settingsAppearance, instanceKey = instance,
                        onFormEdit = edit, onFormAction = action,
                        onAppearanceSelect = { snapshot, id -> shell.control(ControlDomain.SETTINGS_APPEARANCE, snapshot, id) },
                        onOpenUrl = shell::openLink, wideLayout = wideLayout,
                    )
                }
                is PresentationTarget.Skills -> shell.skills?.let { panel ->
                    ConsoleSkillsBarOverlay(
                        page = panel.page, onAction = { shell.control(ControlDomain.SKILLS, panel.token, it) },
                        content = page, instanceKey = instance, onContentEdit = edit, onContentAction = action,
                        onOpenUrl = shell::openLink, nativeBody = true,
                    )
                }
                is PresentationTarget.Transfers -> if (page != null) ConsoleTransfersOverlay(
                    target.page, page, instance, downloads.isSupported, edit, action, shell::openLink,
                )
                is PresentationTarget.Schedules -> if (page != null) ConsoleSchedulesOverlay(
                    target.page, page, instance, edit, action, shell::openLink,
                )
                PresentationTarget.ApiSetup -> if (page != null) ConsoleApiSetupOverlay(page, instance, edit, action, shell::openLink)
                is PresentationTarget.DeviceDialogs -> if (page != null) ConsoleDeviceDialogsOverlay(
                    target.page, page, instance, action, shell::openLink,
                )
                PresentationTarget.ProjectPicker -> if (page != null) ConsoleProjectPickerOverlay(page, instance, edit, action, shell::openLink)
                PresentationTarget.Overview -> shell.overview?.let {
                    ConsoleOverviewOverlay(it, instance, action, shell::openLink,
                        if (wideLayout) Modifier.align(Alignment.TopEnd).width(360.dp).fillMaxHeight() else Modifier.fillMaxSize())
                }
                is PresentationTarget.WorkspacePanel -> {
                    val webBar = if (shell.webWorkspace) {
                        val safe = WindowInsets.systemBars.union(WindowInsets.displayCutout)
                        Modifier.windowInsetsPadding(safe.only(WindowInsetsSides.Top))
                            .onSizeChanged { size -> workspaceBarHeight = size.height }
                    } else null
                    val doc = shell.documentToolbar
                    if (shell.webWorkspace && doc != null && webBar != null) {
                        val docToken = doc.token
                        val docEdit: (String, String) -> Unit = { id, value ->
                            if (shell.presentation === presentation) shell.documentEdit(docToken, id, value)
                        }
                        val docAction: (String) -> Unit = { id ->
                            if (shell.presentation === presentation) shell.documentPerform(docToken, id)
                        }
                        ConsoleDocumentBarOverlay(
                            state = doc,
                            editFailures = shell.documentEditFailureCount,
                            webOverlay = target.webOverlay,
                            onEdit = docEdit,
                            onAction = docAction,
                            contentModifier = webBar,
                        )
                        ConsoleDocumentPagingOverlay(
                            state = doc,
                            webOverlay = target.webOverlay,
                            onEdit = docEdit,
                            onAction = docAction,
                            modifier = Modifier.align(Alignment.BottomCenter),
                        )
                    } else {
                        shell.workspacePanel?.let {
                            ConsoleWorkspacePanelOverlay(
                                state = it,
                                instanceKey = instance,
                                editFailures = shell.editFailureCount,
                                onEdit = edit,
                                onAction = action,
                                onOpenUrl = shell::openLink,
                                webBarModifier = webBar,
                                webOverlay = target.webOverlay,
                            )
                        }
                    }
                    shell.workspaceConfirmation?.let { dialog -> WorkspaceConfirmationDialog(dialog, action) }
                }
                is PresentationTarget.InlineSurfaces -> shell.inlineSurface?.let {
                    ConsoleInlineSurfaceOverlay(it, instance, action)
                }
                PresentationTarget.None, PresentationTarget.Web -> Unit
            }
        }
    }

    @Composable
    private fun ShellOverlays(wideLayout: Boolean) {
        val error = shell.signInErrorMessage
        val offer = updater.pendingOffer
        if (error != null) {
            ConsoleAlertDialog(
                title = stringResource(R.string.unable_to_sign_in), message = error,
                confirmLabel = stringResource(R.string.ok), onDismiss = { shell.signInErrorMessage = null },
            )
        } else if (offer != null) {
            ConsoleAlertDialog(
                title = stringResource(R.string.update_available), message = stringResource(R.string.update_message, offer.version),
                confirmLabel = stringResource(R.string.update_now), dismissLabel = stringResource(R.string.update_later),
                onDismiss = updater::dismissOffer, onConfirm = { updater.acceptOffer(offer) },
            )
        }
        val catalog = shell.catalog
        val recovery = shell.hostRecovery
        Box(Modifier.fillMaxSize()) {
            if (recovery == null && !shell.loadingCoverVisible && !shell.welcomeVisible) {
                Destination(wideLayout)
                val media = shell.mediaViewer
                when {
                    media != null -> ConsoleMediaViewerOverlay(media) { shell.mediaViewer = null }
                    shell.contextMenu != null -> ConsoleContextMenuOverlay(
                        shell.contextMenu, shell.contextMenuController, shell::contextCommand,
                    )
                    else -> QuestionSheetOverlay(shell.questionSession)
                }
            }
            AnimatedVisibility(visible = shell.workspacesOpen && catalog != null && !shell.welcomeVisible,
                enter = fadeIn(), exit = fadeOut()) {
                if (catalog != null) RemoteWorkspacesScreen(
                    remote = catalog.remote, refreshing = shell.workspacesRefreshing,
                    onRefresh = shell::refreshWorkspaces, onAction = shell::workspaceAction,
                    onShowSidebar = {
                        shell.workspacesOpen = false
                        if (wideLayout) shell.wideSidebarOpen = true else shell.drawerOpen = true
                    },
                    onClose = {
                        shell.drawerOpen = false
                        shell.workspacesOpen = false
                    },
                )
            }
            AnimatedVisibility(visible = shell.welcomeVisible, enter = fadeIn(), exit = fadeOut()) {
                WelcomeScreen(onSignIn = ::launchSignIn)
            }
            if (shell.loadingCoverVisible) LaunchedEffect(shell.loadGeneration) {
                delay(SLOW_LOAD_TIMEOUT_MS)
                shell.slowLoading()
            }
            AnimatedVisibility(visible = shell.loadingCoverVisible && !shell.welcomeVisible, enter = fadeIn(), exit = fadeOut()) {
                LaunchCover(shell.launchCover, onRetry = { load(shell.failedPage ?: ConsoleOrigin.HOME_URL) },
                    onOpenCloud = { load(ConsoleOrigin.HOME_URL) })
            }
            if (recovery != null) {
                val message = when (recovery.reason) {
                    HostRecoveryReason.WEBVIEW_UPDATE -> R.string.webview_update_required
                    HostRecoveryReason.RENDER_PROCESS_GONE -> R.string.render_process_gone
                    else -> R.string.shell_recovery_body
                }
                ConsoleRecoveryOverlay(HostRecovery(
                    title = stringResource(R.string.shell_recovery_title), message = stringResource(message),
                    onRetry = { recover(cloud = false) },
                    onOpenCloud = if (recovery.canOpenCloud) ({ recover(cloud = true) }) else null,
                ))
            }
            ConsoleNotificationsOverlay(shell.notifications, { token, id -> shell.control(ControlDomain.NOTIFICATIONS, token, id) })
            val history = shell.history
            val undo = history?.undo
            val labels = history?.labels
            if (undo != null && labels != null) key(undo) {
                val host = remember { SnackbarHostState() }
                LaunchedEffect(host) {
                    val result = host.showSnackbar(labels.archived, labels.undo, duration = SnackbarDuration.Indefinite)
                    if (result == SnackbarResult.ActionPerformed) shell.historyAction(undo, HistoryAction.Undo)
                }
                SnackbarHost(host, Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing))
            }
        }
    }

    private fun load(url: String) {
        shell.showLoading(url)
        webView.loadUrl(url)
    }

    private fun recover(cloud: Boolean) {
        if (rendererGone || shell.hostRecovery?.reason == HostRecoveryReason.WEBVIEW_UPDATE) {
            // Both platform bridges register activity results in onCreate. Recreate them with
            // the WebView, never restore a dead renderer or register launchers after STARTED.
            if (cloud) rememberPage(ConsoleOrigin.HOME_URL)
            recreate()
        } else {
            load(if (cloud) ConsoleOrigin.HOME_URL else ConsoleOrigin.restorableUrl(webView.url) ?: ConsoleOrigin.HOME_URL)
        }
    }

    private fun handleBack() {
        if (imeOnScreen()) {
            hideKeyboard()
            return
        }
        if (shell.handleNativeBack() || pendingBack != null) return
        val webWorkspace = shell.webWorkspace
        val fallback = if (webWorkspace) shell::closeWorkspacePanel else ::navigateBack
        if (!rendererGone && (webWorkspace || !bridge.shell.owns("transcriptOnly")) && ConsoleOrigin.contains(webView.url)) {
            val generation = shell.navigationGeneration
            val request = ++backRequestId
            pendingBack = request
            bridge.dispatchWebBack { handled ->
                if (pendingBack != request) return@dispatchWebBack
                pendingBack = null
                if (handled || generation != shell.navigationGeneration || isFinishing || isDestroyed) return@dispatchWebBack
                fallback()
            }
        } else fallback()
    }

    private fun navigateBack() {
        if (!rendererGone && webView.canGoBack()) webView.goBack() else moveTaskToBack(true)
    }

    private fun launchSignIn(method: SignInMethod?) {
        val intent = Intent(this, SignInActivity::class.java).apply {
            putExtra(SignInActivity.EXTRA_THEME_OVERRIDE, shell.appearance?.mode.orEmpty())
            if (method != null) putExtra(SignInActivity.EXTRA_METHOD, method.extraValue)
        }
        signIn.launch(intent)
    }

    private fun openExternal(uri: Uri) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
        } catch (_: ActivityNotFoundException) {
            toast(R.string.no_app_open_link)
        }
    }

    private fun toast(message: Int) = Toast.makeText(this, message, Toast.LENGTH_SHORT).show()

    private fun rememberPage(rawUrl: String?) {
        val restorable = ConsoleOrigin.restorableUrl(rawUrl) ?: return
        val target = if (restorable == shell.unavailablePage) ConsoleOrigin.HOME_URL else restorable
        statePrefs.edit { putString(KEY_LAST_PAGE, target) }
    }

    private fun hideKeyboard() {
        val imm = getSystemService(InputMethodManager::class.java) ?: return
        imm.hideSoftInputFromWindow(window.decorView.windowToken, 0)
        if (!rendererGone) webView.clearFocus()
    }

    override fun onStart() {
        super.onStart()
        updater.onStart()
    }

    override fun onStop() {
        if (!rendererGone) rememberPage(webView.url)
        updater.onStop()
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        updater.onResume()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        if (!rendererGone && shell.hostRecovery == null) webView.saveState(outState)
        updater.saveState(outState)
        super.onSaveInstanceState(outState)
    }

    override fun onPause() {
        CookieManager.getInstance().flush()
        super.onPause()
    }

    private fun destroyDocument() {
        bridge.close()
        downloads.documentReplaced()
        deviceLocation.documentReplaced()
        fileResult?.onReceiveValue(null)
        fileResult = null
        webView.onQuoteSelection = null
        (webView.parent as? ViewGroup)?.removeView(webView)
        webView.destroy()
    }

    override fun onDestroy() {
        if (!rendererGone) destroyDocument()
        super.onDestroy()
    }

    private companion object {
        const val STATE_PREFS = "console_state"
        const val KEY_LAST_PAGE = "last_page"
        const val SLOW_LOAD_TIMEOUT_MS = 12_000L
    }
}
