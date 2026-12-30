package com.moonbit.openseek

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.net.URI
import java.net.URISyntaxException
import org.json.JSONObject

internal enum class HostRecoveryReason { WEBVIEW_UPDATE, RENDER_PROCESS_GONE, UNEXPECTED_WEB, DECODE_FAILURE, CRASHED }
internal data class HostRecoveryState(val reason: HostRecoveryReason, val canOpenCloud: Boolean)

/** UI-thread owner of the verified document's snapshots. Platform effects stay in the activity. */
internal class ShellState(
    private val send: (MobileCommand, ((Boolean) -> Unit)?) -> Unit,
    private val settingsTitle: String,
    private val openUrl: (String) -> Unit,
    private val loadUrl: (String) -> Unit,
    private val rememberPage: (String) -> Unit,
    private val hideKeyboard: () -> Unit,
    private val itemUnavailable: () -> Unit,
    private val diagnostic: (String, String) -> Unit,
) {
    // Count transitions, not just final values, while waiting for an asynchronous web Back.
    var navigationGeneration = 0L
        private set
    private inner class NavigationState<T>(initial: T) {
        private var current by mutableStateOf(initial)
        operator fun getValue(owner: ShellState, property: kotlin.reflect.KProperty<*>) = current
        operator fun setValue(owner: ShellState, property: kotlin.reflect.KProperty<*>, value: T) {
            if (current != value) {
                navigationGeneration++
                current = value
            }
        }
    }

    var documentId by mutableStateOf<String?>(null)
        private set
    private var domains by mutableStateOf(emptySet<String>())
    fun ownsDomain(domain: String) = domain in domains
    var appearance by mutableStateOf<MobileShellViews.Appearance?>(null)
        private set
    var isLaunching = true
    var launchCover by mutableStateOf(LaunchCoverModel(isLaunching = true))
        private set
    var loadingCoverVisible by NavigationState(false)
        private set
    var loadGeneration by mutableIntStateOf(0)
        private set
    var failedPage: String? = null
        private set
    var restoringPage: String? = null
    var unavailablePage: String? = null
        private set
    var signInErrorMessage by mutableStateOf<String?>(null)
    var welcomeVisible by NavigationState(false)
    var hostRecovery by NavigationState<HostRecoveryState?>(null)
        private set
    var decodeFailureDomain by mutableStateOf<String?>(null)
        private set

    private val accountHistory = MobileAccountHistory()
    private var account: MobileAccount? = null
    private var sidebar: ConsoleCatalog? = null
    private var workspaces: MobileShellViews.Workspaces? = null
    var catalog by mutableStateOf<ConsoleCatalog?>(null)
        private set
    var history by mutableStateOf<AccountHistory?>(null)
        private set
    val cloudHistory get() = history?.chats.orEmpty()
    var drawerOpen by NavigationState(false)
    var wideSidebarOpen by mutableStateOf(true)
    var wideLayout by mutableStateOf(false)
    var paging by mutableStateOf(false)
    var workspacesOpen by NavigationState(false)
    var workspacesRefreshing by mutableStateOf(false)
        private set

    var presentation by NavigationState<MobileShellPanels.Presentation?>(null)
        private set
    val target get() = presentation?.target
    // Presentation can be published before Account in the same frontend update.
    private var waitingPresentation: MobileShellPanels.Presentation? = null
    private val waitingControls = mutableMapOf<String, JSONObject>()
    var header by mutableStateOf<MobileShellPanels.Header?>(null)
        private set
    var jump by mutableStateOf<MobileShellPanels.Jump?>(null)
        private set
    val composer = ComposerSession(send)
    val composerControls = ComposerControls()
    var focusToken by mutableStateOf<String?>(null)
        private set
    var chatBanner by mutableStateOf<ChatBannerState?>(null)
        private set
    var mediaViewer by NavigationState<MediaViewerItem?>(null)
    var contextMenu by NavigationState<ContextMenuPanel?>(null)
        private set
    var contextMenuController = ContextMenuController()
        private set
    var notifications by mutableStateOf<NotificationsPanel?>(null)
        private set
    val questionSession = QuestionSession { token, id, value, done ->
        send(MobileCommand.control(ControlDomain.QUESTIONS, token, id, value), done)
    }
    var skills by mutableStateOf<ConsolePanel.Skills?>(null)
        private set
    private var navigation by mutableStateOf<MobileShellPanels.Navigation?>(null)
    private var settingsRows by mutableStateOf<MobileShellPanels.Form?>(null)
    var settingsAppearance by mutableStateOf<SettingsAppearancePage?>(null)
        private set
    val settings: ConsolePanel.Settings? get() = navigation?.let { nav ->
        MobileShellPanels.settings(
            nav, settingsRows, formDomain, AccountIdentity(catalog?.account.orEmpty(), catalog?.avatar), settingsTitle,
            formToken = settingsRows?.token ?: settingsAppearance?.token ?: formPage?.token,
        )
    }
    var workspacePanel by NavigationState<WorkspacePanelState?>(null)
        private set
    var documentToolbar by mutableStateOf<ConsoleDocumentState?>(null)
        private set
    var documentEditFailureCount by mutableIntStateOf(0)
        private set
    var inlineSurface by mutableStateOf<InlineSurfaceState?>(null)
        private set
    var formPage by mutableStateOf<FormPage?>(null)
        private set
    val overview get() = formPage.takeIf { target == PresentationTarget.Overview }
    val recovery get() = formPage.takeIf { target == PresentationTarget.None }
    var editFailureCount by mutableIntStateOf(0)
        private set

    // Only one foreground tool owns an edit queue. Its token can change after every keystroke.
    private val formDomain: ControlDomain? get() = when (val page = target) {
        is PresentationTarget.Skills -> ControlDomain.SKILLS_CONTENT
        is PresentationTarget.Settings -> when (page.page) {
            "general" -> ControlDomain.SETTINGS_GENERAL
            "appearance" -> ControlDomain.SETTINGS_APPEARANCE
            "engine" -> ControlDomain.SETTINGS_ENGINE
            "data" -> ControlDomain.SETTINGS_DATA
            "remote" -> ControlDomain.SETTINGS_DEVICES
            "connectors" -> ControlDomain.SETTINGS_MCP
            else -> null
        }
        is PresentationTarget.Transfers -> ControlDomain.TRANSFERS
        is PresentationTarget.Schedules -> ControlDomain.SCHEDULES
        PresentationTarget.ApiSetup -> ControlDomain.API_SETUP
        is PresentationTarget.DeviceDialogs -> ControlDomain.DEVICE_DIALOGS
        PresentationTarget.ProjectPicker -> ControlDomain.PROJECT_PICKER
        PresentationTarget.Overview -> ControlDomain.OVERVIEW
        is PresentationTarget.WorkspacePanel -> ControlDomain.WORKSPACE_PANEL
        is PresentationTarget.InlineSurfaces -> ControlDomain.INLINE_SURFACES
        PresentationTarget.None -> ControlDomain.RECOVERY
        PresentationTarget.Web, null -> null
    }
    val formToken get() = formPage?.token ?: workspacePanel?.token ?: inlineSurface?.token
    private val activeFormQueue = FormCommandQueue(
        currentToken = { formToken },
        send = { token, id, value, done ->
            send(MobileCommand.control(requireNotNull(formDomain), token, id, value), done)
        },
        onEditFailure = { editFailureCount++ },
    )
    private val documentToolbarQueue = FormCommandQueue(
        currentToken = { documentToolbar?.token },
        send = { token, id, value, done ->
            send(MobileCommand.control(ControlDomain.DOCUMENT_TOOLBAR, token, id, value), done)
        },
        onEditFailure = { documentEditFailureCount++ },
    )

    val webWorkspace get() = (target as? PresentationTarget.WorkspacePanel)?.tab?.webContent == true
    val workspaceConfirmation get() = workspacePanel?.confirmation?.takeUnless {
        (target as? PresentationTarget.WorkspacePanel)?.webOverlay == true
    }
    val covered get() = workspacesOpen || welcomeVisible || loadingCoverVisible || hostRecovery != null ||
        (target != null && target != PresentationTarget.None && target != PresentationTarget.Web && !webWorkspace)
    val drawerAllowed get() = catalog != null && target == PresentationTarget.None && !covered &&
        contextMenu == null && mediaViewer == null && !questionSession.sheetOpen
    val showSidebar get() = wideLayout && wideSidebarOpen && catalog != null && target == PresentationTarget.None && !covered
    val chatVisible get() = target == PresentationTarget.None && !covered && (!drawerOpen || paging)
    val webInteractive get() = !covered && !drawerOpen && recovery == null && contextMenu == null &&
        mediaViewer == null && !questionSession.sheetOpen && workspaceConfirmation == null
    val canQuote get() = webInteractive && target == PresentationTarget.None && ownsDomain("inlineSurfaces") &&
        composer.editor?.covered == false && chatBanner == null

    fun onPageStarted() {
        navigationGeneration++
        documentId = null
        domains = emptySet()
        appearance = null
        welcomeVisible = false
        signInErrorMessage = null
        clearAccount()
        account = null
        accountHistory.identify(null)
        waitingPresentation = null
        waitingControls.clear()
        loadingCoverVisible = false
        launchCover = LaunchCoverModel(isLaunching)
        failedPage = null
        unavailablePage = null
        paging = false
    }

    private fun clearAccount() {
        clearPresentation()
        composer.update(null)
        composerControls.clear()
        sidebar = null
        workspaces = null
        catalog = null
        history = null
        workspacesRefreshing = false
        workspacesOpen = false
        drawerOpen = false
        wideSidebarOpen = true
        hostRecovery = null
    }

    private fun clearPresentation() {
        activeFormQueue.reset()
        documentToolbarQueue.reset()
        editFailureCount = 0
        documentEditFailureCount = 0
        presentation = null
        header = null
        jump = null
        focusToken = null
        chatBanner = null
        skills = null
        navigation = null
        settingsRows = null
        settingsAppearance = null
        formPage = null
        workspacePanel = null
        documentToolbar = null
        inlineSurface = null
        mediaViewer = null
        contextMenu = null
        notifications = null
        contextMenuController = ContextMenuController()
        questionSession.update(null)
        decodeFailureDomain = null
        when (hostRecovery?.reason) {
            HostRecoveryReason.UNEXPECTED_WEB, HostRecoveryReason.DECODE_FAILURE -> hostRecovery = null
            else -> Unit
        }
    }

    fun showBridgeUnavailable() {
        hostRecovery = HostRecoveryState(HostRecoveryReason.WEBVIEW_UPDATE, canOpenCloud = false)
    }

    fun renderProcessGone() {
        onPageStarted()
        hostRecovery = HostRecoveryState(HostRecoveryReason.RENDER_PROCESS_GONE, canOpenCloud = true)
    }

    fun onBridgeEvent(document: String, event: ConsoleBridgeEvent) {
        if (documentId != document && event !is ConsoleBridgeEvent.ShellConnected) return
        when (event) {
            is ConsoleBridgeEvent.ShellConnected -> {
                if (documentId != null && documentId != document) onPageStarted()
                documentId = document
                domains = event.domains
                if (!ownsDomain("page")) finishLoading()
            }
            is ConsoleBridgeEvent.ShellState -> if (ownsDomain(event.domain)) update(event.domain, event.data)
            is ConsoleBridgeEvent.ShellEvent -> if (ownsDomain(event.domain)) handleEvent(event.domain, event.data)
            is ConsoleBridgeEvent.Loading -> loading(event.href, event.inline)
            is ConsoleBridgeEvent.Ready -> ready(event)
            is ConsoleBridgeEvent.Login -> showLogin(event.visible)
        }
    }

    private fun update(domain: String, data: JSONObject?) {
        when (domain) {
            "appearance" -> appearance = MobileShellViews.appearance(data)
            "page" -> {
                val page = MobileShellPage.decode(data)
                checkDecoded(domain, data, page)
                showPage(page)
            }
            "account" -> identify(MobileAccount.decode(data))
            "cloudHistory" -> {
                val selected = cloudHistory.firstOrNull { it.current }?.id
                accountHistory.present(AccountHistory.decode(data))
                history = accountHistory.current
                if (selected != null && history?.account == selected.account &&
                    cloudHistory.none { it.id == selected || it.current }) drawerOpen = false
            }
            "sidebar" -> {
                sidebar = MobileShellViews.sidebar(data)
                updateCatalog()
            }
            "workspaces" -> {
                workspaces = MobileShellViews.workspaces(data)
                updateCatalog()
            }
            "presentation" -> {
                val next = MobileShellPanels.presentation(data)
                waitingControls.clear()
                waitingPresentation = next?.takeIf { account != null && it.accountScope != account?.scope }
                if (waitingPresentation == null) {
                    present(next)
                    checkDecoded(domain, data, next)
                }
            }
            // Editor snapshots have their own owner; they carry no presentationId.
            "composer" -> {
                composer.update(data)
                val token = composer.editor?.token
                if (token != focusToken || composer.editor?.covered == true) focusToken = null
                if (token == null || composerControls.forEditor(token) == null) composerControls.clear()
                checkDecoded(domain, data, composer.editor)
            }
            "composerControls" -> {
                val editor = composer.editor ?: return
                if (data != null && data.opt("editorToken") != editor.token) return
                composerControls.update(data)
                checkDecoded(domain, data, composerControls.forEditor(editor.token))
            }
            else -> {
                when {
                    data == null -> {
                        waitingControls.remove(domain)
                        updateControls(domain, null)
                    }
                    waitingPresentation?.matches(data) == true -> waitingControls[domain] = data
                    presentation?.matches(data) == true -> updateControls(domain, data)
                }
            }
        }
    }

    private fun identify(next: MobileAccount?) {
        if (account != next) {
            if (account != null || (presentation != null && presentation?.accountScope != next?.scope)) clearAccount()
            if (account?.id == next?.id) accountHistory.identify(null)
            account = next
            val waiting = waitingPresentation
            if (waiting != null && next?.scope == waiting.accountScope) {
                present(waiting)
                waitingControls.forEach { (domain, snapshot) -> updateControls(domain, snapshot) }
            }
            waitingPresentation = null
            waitingControls.clear()
        }
        accountHistory.identify(next?.id)
        history = accountHistory.current
        updateCatalog()
    }

    private fun present(next: MobileShellPanels.Presentation?) {
        if (next == presentation) return
        val wasWebWorkspace = webWorkspace
        clearPresentation()
        presentation = next
        if (wasWebWorkspace && !webWorkspace) hideKeyboard()
        if (target != PresentationTarget.None) {
            drawerOpen = false
            workspacesOpen = false
        }
        if (target == PresentationTarget.Web && ownsDomain("transcriptOnly")) {
            hostRecovery = HostRecoveryState(HostRecoveryReason.UNEXPECTED_WEB, canOpenCloud = true)
            diagnostic("presentation", "unexpected_web")
        }
    }

    private fun checkDecoded(domain: String, data: JSONObject?, decoded: Any?) {
        if (data != null && decoded == null) {
            decodeFailureDomain = domain
            hostRecovery = HostRecoveryState(HostRecoveryReason.DECODE_FAILURE, canOpenCloud = true)
            diagnostic(domain, "decode_failure")
        } else if (decodeFailureDomain == domain) {
            decodeFailureDomain = null
            hostRecovery = null
        }
    }

    private fun updateControls(domain: String, data: JSONObject?) {
        val page = target ?: return
        val decoded = when (domain) {
            "notifications" -> NotificationsPanel.decode(data).also { notifications = it }
            "documentToolbar" -> {
                val allowed = page == PresentationTarget.None ||
                    (page is PresentationTarget.WorkspacePanel &&
                        (page.tab == WorkspaceTabKind.FILE || page.tab == WorkspaceTabKind.DIFF) &&
                        !page.webOverlay)
                if (!allowed) return
                ConsoleDocumentState.decode(data).also { next ->
                    if (next == null || next.file != documentToolbar?.file ||
                        next.tools?.version != documentToolbar?.tools?.version) {
                        documentToolbarQueue.reset()
                    }
                    documentToolbar = next
                }
            }
            "contextMenu" -> {
                if (page != PresentationTarget.None && !webWorkspace) return
                ContextMenuPanel.decode(data).also { contextMenu = it }
            }
            "skills" -> {
                if (page !is PresentationTarget.Skills) return
                MobileShellPanels.skills(data)?.takeIf { it.page.detail == page.detail }.also { skills = it }
            }
            "settingsNavigation" -> {
                if (page !is PresentationTarget.Settings) return
                MobileShellPanels.navigation(data)?.takeIf { it.page == page.page }.also { navigation = it }
            }
            formDomain?.wire -> {
                val snapshot = when (domain) {
                    "settingsDevices" -> MobileShellPanels.devices(data).also { settingsRows = it }
                    "settingsMCP" -> MobileShellPanels.connectors(data).also { settingsRows = it }
                    "settingsAppearance" -> SettingsAppearancePage.decode(data).also { settingsAppearance = it }
                    "workspacePanel" -> WorkspacePanelState.decode(data).also { workspacePanel = it }
                    "inlineSurfaces" -> {
                        val kind = (page as PresentationTarget.InlineSurfaces).kind
                        InlineSurfaceState.decode(data)?.takeIf { kind == null || kind == data?.opt("kind") }
                            .also { inlineSurface = it }
                    }
                    else -> FormPage.decode(data).also { formPage = it }
                }
                if (snapshot == null) activeFormQueue.reset()
                snapshot
            }
            else -> {
                if (page != PresentationTarget.None) return
                when (domain) {
                    "chatHeader" -> MobileShellPanels.header(data).also { header = it }
                    "transcript" -> MobileShellPanels.jump(data).also { jump = it }
                    "questions" -> QuestionPanel.decode(data).also(questionSession::update)
                    "chatBanner" -> decodeSurfaceSnapshot(data) { ChatBannerState.decode(this) }.also {
                        chatBanner = it
                        if (it != null) focusToken = null
                    }
                    else -> return
                }
            }
        }
        checkDecoded(domain, data, decoded)
    }

    private fun handleEvent(domain: String, data: JSONObject) {
        if (data.has("presentationId") && presentation?.matches(data) != true) return
        val event = data.opt("event")
        when (domain) {
            "composer" -> if (event == "focus" && !drawerOpen && !workspacesOpen &&
                target == PresentationTarget.None && chatBanner == null && composer.editor?.covered == false &&
                composer.editor?.token == data.opt("token")) focusToken = composer.editor?.token
            "composerPickers" -> if (event == "open" && webInteractive && target == PresentationTarget.None &&
                chatBanner == null && composer.editor?.covered == false) {
                val token = data.opt("editorToken") as? String ?: return
                val id = data.opt("id") as? String ?: return
                if (token == composer.editor?.token) composerControls.forEditor(token)?.requestPicker(id)
            }
            "sidebar" -> if (event == "open" && catalog != null && MobileAccount.decode(data, "account") == account) {
                openNavigation()
            }
            "settingsMCP" -> if (event == "openAuthorization" && navigation != null &&
                formDomain == ControlDomain.SETTINGS_MCP && settingsRows != null && settingsRows?.token == data.opt("token")) {
                (data.opt("url") as? String)?.let(::openLink)
            }
            "inlineSurfaces" -> if (event == "openMedia" &&
                (target == PresentationTarget.None || target is PresentationTarget.InlineSurfaces)) {
                val src = data.opt("src") as? String ?: return
                val alt = data.opt("alt") as? String ?: return
                if (src.startsWith("data:image/") || isWebUrl(src)) mediaViewer = MediaViewerItem(src, alt)
            }
        }
    }

    private fun isWebUrl(url: String): Boolean = try {
        val uri = URI(url)
        (uri.scheme.equals("https", true) || uri.scheme.equals("http", true)) && !uri.host.isNullOrEmpty()
    } catch (_: URISyntaxException) {
        false
    }

    fun openLink(url: String) { if (isWebUrl(url)) openUrl(url) }

    fun consumeFocus(token: String) { if (focusToken == token) focusToken = null }

    fun quote(text: String) { if (canQuote) send(MobileCommand.inlineQuote(text), null) }

    fun jumpToLatest(source: MobileShellPanels.Jump) {
        if (jump == source) send(MobileCommand.jumpToLatest(source.token), null)
    }

    fun control(domain: ControlDomain, token: String, id: String) {
        val current = when (domain) {
            ControlDomain.CHAT_HEADER -> header?.token
            ControlDomain.CHAT_BANNER -> chatBanner?.token
            ControlDomain.NOTIFICATIONS -> notifications?.token
            ControlDomain.SKILLS -> skills?.token
            ControlDomain.SETTINGS_NAVIGATION -> navigation?.token
            ControlDomain.SETTINGS_APPEARANCE -> settingsAppearance?.token
            ControlDomain.SETTINGS_DEVICES, ControlDomain.SETTINGS_MCP -> settingsRows?.token.takeIf { formDomain == domain }
            else -> null
        }
        if (token == current) send(MobileCommand.control(domain, token, id), null)
    }

    fun settingsAction(panel: ConsolePanel.Settings, id: String) {
        if (id == "back" || id == "close" || panel.page.sections.any { it.id == id }) {
            control(ControlDomain.SETTINGS_NAVIGATION, panel.navigationToken, id)
        } else if (panel.formDomain != null && panel.formToken != null) {
            control(panel.formDomain, panel.formToken, id)
        }
    }

    fun contextCommand(token: String, id: String, done: (Boolean) -> Unit) {
        if (contextMenu?.token != token) return done(false)
        val controller = contextMenuController
        send(MobileCommand.control(ControlDomain.CONTEXT_MENU, token, id)) { ok ->
            done(ok && controller === contextMenuController)
        }
    }

    fun edit(token: String, id: String, value: String) {
        if (formToken == token) activeFormQueue.edit(id, value)
    }

    fun perform(token: String, id: String) {
        if (formToken == token) activeFormQueue.perform(id)
    }

    fun documentEdit(token: String, id: String, value: String) {
        if (documentToolbar?.token == token) documentToolbarQueue.edit(id, value)
    }

    fun documentPerform(token: String, id: String) {
        if (documentToolbar?.token == token) documentToolbarQueue.perform(id)
    }

    private fun updateCatalog() {
        val current = workspaces?.takeIf { it.owner == account }
        catalog = sidebar?.takeIf { it.owner == account }?.copy(
            remote = current?.remote ?: MobileShellViews.emptyRemote, inWorkspace = current?.inWorkspace == true,
        )
        if (catalog == null) drawerOpen = false
        if (catalog == null || current == null) workspacesOpen = false
    }

    fun openNavigation() {
        if (target != PresentationTarget.None) return
        val current = catalog ?: return
        hideKeyboard()
        if (current.inWorkspace) {
            drawerOpen = false
            workspacesOpen = true
        } else {
            workspacesOpen = false
            if (wideLayout) wideSidebarOpen = true else drawerOpen = true
        }
    }

    fun openRecentChat(id: RecentChatId) {
        if (cloudHistory.any { it.id == id }) navigate(MobileCommand.open(id), close = true)
    }

    fun historyAction(id: RecentChatId, action: HistoryAction) {
        val current = history ?: return
        if (action == HistoryAction.Undo) {
            if (current.undo != id) return
        } else if (current.chats.none { it.id == id && it.editable }) return
        send(MobileCommand.history(id, action), null)
    }

    fun sidebarAction(source: ConsoleCatalog, name: String) {
        if (source.owner != catalog?.owner || source.tools.none { it.id == name && it.enabled }) return
        navigate(MobileCommand.sidebar(source.owner, name), close = name != "retry")
    }

    fun workspaceAction(project: CatalogProject, action: WorkspaceAction) {
        if (project.owner != account) return
        navigate(MobileCommand.workspace(project, action) ?: return, close = action != WorkspaceAction.ShowMore)
    }

    private fun navigate(command: MobileCommand, close: Boolean) {
        hideKeyboard()
        val owner = account
        val document = documentId
        send(command) { handled ->
            if (document != documentId || owner != account) return@send
            if (handled && close) {
                drawerOpen = false
                workspacesOpen = false
            } else if (!handled && (drawerOpen || workspacesOpen || showSidebar)) itemUnavailable()
        }
    }

    fun refreshWorkspaces() {
        val current = workspaces ?: return
        if (workspacesRefreshing || current.owner != account || !current.remote.canRefresh) return
        workspacesRefreshing = true
        val document = documentId
        send(MobileCommand.refreshDevices(current.owner)) {
            if (document == documentId && current.owner == account) workspacesRefreshing = false
        }
    }

    /** Only system IME handling precedes this. A disabled dismissal still owns Back. */
    fun handleNativeBack(): Boolean {
        val menu = contextMenu
        val surface = inlineSurface
        val panel = workspacePanel
        val destination = target
        val library = skills
        val preferences = settings
        when {
            mediaViewer != null -> mediaViewer = null
            menu != null -> contextMenuController.dismiss(menu, ::contextCommand)
            questionSession.sheetOpen -> questionSession.collapseSheet()
            surface != null -> {
                val close = when (surface) {
                    is InlineSurfaceState.ArtifactFollowup -> surface.cancel
                    is InlineSurfaceState.Subagent -> surface.close
                    is InlineSurfaceState.ReviewChanges -> surface.close
                }
                if (close.enabled) perform(surface.token, close.id)
            }
            destination is PresentationTarget.Transfers || destination is PresentationTarget.DeviceDialogs ||
                destination == PresentationTarget.ApiSetup || destination == PresentationTarget.ProjectPicker -> dismissForm()
            destination == PresentationTarget.Schedules(SchedulesPage.EDIT) -> dismissForm()
            library?.page?.detail == true -> control(ControlDomain.SKILLS, library.token, library.page.close.id)
            preferences?.page?.overview == false -> settingsAction(preferences, "back")
            workspaceConfirmation != null -> Unit
            webWorkspace -> return false
            panel != null -> closeWorkspacePanel()
            destination == PresentationTarget.Overview || destination == PresentationTarget.Schedules(SchedulesPage.LIST) -> dismissForm()
            library != null -> control(ControlDomain.SKILLS, library.token, library.page.close.id)
            preferences != null -> settingsAction(preferences, preferences.page.close)
            workspacesOpen -> workspacesOpen = false
            drawerOpen && !wideLayout -> drawerOpen = false
            else -> return false
        }
        return true
    }

    fun closeWorkspacePanel() {
        val panel = workspacePanel ?: return
        if (panel.close.enabled) perform(panel.token, panel.close.id)
    }

    private fun dismissForm() {
        val page = formPage ?: return
        val close = page.navigation?.close
        if (close?.enabled == true) perform(page.token, close.id)
        else if (close == null && target != PresentationTarget.ApiSetup) perform(page.token, "close")
    }

    fun showLoading(url: String) {
        failedPage = if (ConsoleOrigin.isPage(url)) url else ConsoleOrigin.HOME_URL
        launchCover = LaunchCoverModel(isLaunching)
        loadingCoverVisible = true
        loadGeneration++
    }

    fun slowLoading() {
        if (loadingCoverVisible && launchCover.errorMessage == null) launchCover = launchCover.copy(slow = true)
    }

    fun showLoadError(url: String, message: String) {
        drawerOpen = false
        workspacesOpen = false
        if (ConsoleOrigin.isPage(url)) failedPage = url
        isLaunching = false
        launchCover = LaunchCoverModel(isLaunching = false, errorMessage = message)
        loadingCoverVisible = true
    }

    private fun finishLoading() {
        if (loadingCoverVisible && launchCover.errorMessage != null) return
        loadingCoverVisible = false
        isLaunching = false
    }

    private fun loading(href: String, inline: Boolean) {
        if (inline && !isLaunching) loadingCoverVisible = false else showLoading(href)
    }

    private fun showLogin(visible: Boolean) {
        welcomeVisible = visible
        if (visible) {
            drawerOpen = false
            workspacesOpen = false
            finishLoading()
        }
    }

    private fun showPage(page: MobileShellPage?) {
        showLogin(page?.state == "signIn")
        when (page?.state) {
            "loading" -> loading(page.href, page.inline)
            "ready", "chat", "unavailable" -> ready(ConsoleBridgeEvent.Ready(page.href, page.state == "chat", page.reason))
            "signIn" -> Unit
            "crashed" -> {
                clearAccount()
                finishLoading()
                hostRecovery = HostRecoveryState(HostRecoveryReason.CRASHED, canOpenCloud = true)
            }
            else -> finishLoading()
        }
    }

    private fun ready(event: ConsoleBridgeEvent.Ready) {
        if (loadingCoverVisible && launchCover.errorMessage != null) return
        rememberPage(event.href)
        val restored = restoringPage != null && ConsoleOrigin.restorableUrl(event.href) == restoringPage
        if (event.unavailable != null) {
            unavailablePage = ConsoleOrigin.restorableUrl(event.href)
            rememberPage(ConsoleOrigin.HOME_URL)
            restoringPage = null
            if (restored) {
                showLoading(ConsoleOrigin.HOME_URL)
                loadUrl(ConsoleOrigin.HOME_URL)
            } else showLoadError(event.href, event.unavailable)
        } else {
            if (event.chat || !restored) restoringPage = null
            unavailablePage = null
            finishLoading()
        }
    }
}
