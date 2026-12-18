package com.moonbit.openseek

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class ShellStateTest {
    private val fixture = javaClass.getResourceAsStream("/protocol.json")!!.bufferedReader().use { JSONObject(it.readText()) }
    private fun data(name: String) = JSONObject(fixture.getJSONObject(name).getJSONObject("data").toString())
    private val commands = mutableListOf<JSONObject>()
    private val replies = ArrayDeque<(Boolean) -> Unit>()
    private val diagnostics = mutableListOf<Pair<String, String>>()
    private val urls = mutableListOf<String>()
    private val loads = mutableListOf<String>()
    private val remembered = mutableListOf<String>()
    private val shell: ShellState = ShellState(
        send = { command, done ->
            commands.add(command.encode("doc", "request"))
            if (done != null) replies.addLast(done)
        },
        settingsTitle = "Settings", openUrl = urls::add, loadUrl = loads::add, rememberPage = remembered::add,
        hideKeyboard = {}, itemUnavailable = { fail("unexpected rejected navigation") },
        diagnostic = { domain, reason -> diagnostics.add(domain to reason) },
    )
    // The compact sample omits the picker descriptions supplied by native_controls.
    private fun editorControls() = data("composerControls").apply {
        val picker = getJSONArray("items").getJSONObject(0).put("detail", "")
        picker.getJSONArray("options").getJSONObject(0).put("detail", JSONObject.NULL)
    }
    private fun connect(document: String = "doc", domains: Set<String> = MobileShellSession.CAPABILITIES) =
        shell.onBridgeEvent(document, ConsoleBridgeEvent.ShellConnected(domains))
    private fun state(domain: String, value: JSONObject? = data(domain), document: String = "doc") =
        shell.onBridgeEvent(document, ConsoleBridgeEvent.ShellState(domain, value))
    private fun event(domain: String, value: JSONObject) = shell.onBridgeEvent("doc", ConsoleBridgeEvent.ShellEvent(domain, value))
    private fun present(kind: String, page: String? = null, id: String = kind, scope: String = "7") =
        state("presentation", JSONObject().put("kind", kind).put("page", page).put("presentationId", id).put("accountScope", scope))
    private fun scoped(name: String) = data(name).put("presentationId", shell.presentation!!.id)
    private fun command(domain: String, action: String, token: String? = null) {
        val cmd = commands.last()
        assertEquals(domain, cmd.text("domain"))
        assertEquals(action, cmd.text("action"))
        if (token != null) assertEquals(token, cmd.getJSONObject("data").text("token"))
    }

    @Before fun start() {
        connect()
        state("account")
        state("presentation", data("conversation"))
    }

    @Test fun drawerCombinesOnlyMatchingAccountsAndRefreshesTheActiveWorkspace() {
        state("appearance")
        assertEquals("dark", shell.appearance?.mode)
        state("cloudHistory", data("history"))
        assertEquals(2, shell.cloudHistory.size)
        state("sidebar")
        event("sidebar", data("openSidebar").put("scope", "old"))
        assertFalse(shell.drawerOpen)
        event("sidebar", data("openSidebar"))
        assertTrue(shell.drawerOpen)
        shell.openRecentChat(shell.cloudHistory.first().id)
        command("cloudHistory", "open")
        replies.removeFirst()(true)
        assertFalse(shell.drawerOpen)
        shell.sidebarAction(shell.catalog!!, "settings")
        command("sidebar", "settings")
        replies.removeFirst()(true)
        state("workspaces")
        event("sidebar", data("openSidebar"))
        assertTrue(shell.workspacesOpen)
        shell.refreshWorkspaces()
        assertTrue(shell.workspacesRefreshing)
        command("workspaces", "refreshDevices")
        replies.removeFirst()(true)
        assertFalse(shell.workspacesRefreshing)
        shell.workspaceAction(shell.catalog!!.remote.projects.single(), WorkspaceAction.ShowMore)
        command("workspaces", "showMore")
        replies.removeFirst()(true)
        assertTrue(shell.handleNativeBack())
        assertFalse(shell.workspacesOpen)
        shell.wideLayout = true
        assertTrue(shell.showSidebar)
        assertFalse(shell.handleNativeBack())
        shell.wideSidebarOpen = false
        assertFalse(shell.showSidebar)
        shell.wideLayout = false
        shell.drawerOpen = true
        assertTrue(shell.handleNativeBack())
        assertFalse(shell.drawerOpen)
    }

    @Test fun conversationRoutesHeaderJumpEditorFocusQuoteAndExclusiveReadOnlyBar() {
        state("chatHeader")
        state("transcript", data("jump"))
        shell.control(ControlDomain.CHAT_HEADER, shell.header!!.token, "export")
        command("chatHeader", "export", "menu")
        shell.jumpToLatest(shell.jump!!)
        command("transcript", "jumpToLatest", "transcript")
        state("composer")
        state("composerControls", editorControls())
        state("composerControls", editorControls().put("editorToken", "retired"))
        assertEquals("panel-1", shell.composerControls.forEditor("editor-1")?.token)
        fun focus(token: String) = event("composer", JSONObject().put("event", "focus").put("token", token))
        focus("old")
        assertNull(shell.focusToken)
        focus("editor-1")
        assertEquals("editor-1", shell.focusToken)
        shell.consumeFocus("editor-1")
        assertNull(shell.focusToken)
        fun bar() = resolveBottomBar(shell.composer.editor, shell.chatBanner, shell.chatVisible)
        assertTrue(bar() is ComposerBottomBar.Editable)
        shell.quote("a\nb")
        command("inlineSurfaces", "quote")
        state("chatBanner", JSONObject("""{"presentationId":"conversation-1","token":"banner","kind":"archived",
            "title":"Archive","detail":"Read only","action":{"id":"restore","label":"Restore","enabled":true,"kind":"button"}}"""))
        assertTrue(bar() is ComposerBottomBar.ReadOnly)
        assertFalse(shell.canQuote)
        shell.control(ControlDomain.CHAT_BANNER, "banner", "restore")
        command("chatBanner", "restore", "banner")
        state("chatBanner", null)
        assertTrue(bar() is ComposerBottomBar.Editable)
        present("settings", "overview")
        assertEquals(ComposerBottomBar.Hidden, bar())
        assertNull(shell.header)
        assertNull(shell.jump)
    }

    @Test fun questionDraftAndNotificationsSurviveTokenUpdatesAndBackNeverSkips() {
        state("questions")
        state("notifications")
        val questions = shell.questionSession
        questions.openSheet()
        questions.editAnswer("draft")
        command("questions", "answer", "questions-1")
        state("questions", data("questions").put("token", "next"))
        state("recovery", scoped("recovery"))
        state("recovery", scoped("recovery").put("token", "retry-2"))
        assertEquals("draft", questions.draftAnswer)
        assertTrue(questions.sheetOpen)
        assertEquals("notifications-1", shell.notifications?.token)
        questions.perform("primary")
        state("contextMenu")
        event("inlineSurfaces", JSONObject("""{"event":"openMedia","src":"https://example.org/image","alt":"Image"}"""))
        assertEquals(MediaViewerItem("https://example.org/image", "Image"), shell.mediaViewer)
        assertTrue(shell.handleNativeBack())
        assertNull(shell.mediaViewer)
        assertTrue(shell.handleNativeBack())
        command("contextMenu", "cancel", "contextMenu-1")
        state("contextMenu", null)
        assertTrue(shell.handleNativeBack())
        assertFalse(questions.sheetOpen)
        replies.removeFirst()(true)
        assertEquals(listOf("answer", "cancel"), commands.map { it.text("action") })
        shell.control(ControlDomain.NOTIFICATIONS, "notifications-1", "toast:0")
        command("notifications", "toast:0", "notifications-1")
        shell.perform(shell.recovery!!.token, "retry")
        command("recovery", "retry", "retry-2")
        assertFalse(shell.webInteractive)
        state("recovery", null)
        assertTrue(shell.webInteractive)
    }

    @Test fun editsTrackTheLatestTokenButStaleTapsFailuresAndRetiredQueuesCannotReplay() {
        present("transfers", "import", "import")
        state("transfers")
        shell.edit("transfer-1", "link", "a")
        shell.edit("transfer-1", "link", "ab")
        shell.perform("transfer-1", "import")
        state("transfers", data("transfers").put("token", "t2"))
        assertEquals(1, commands.size)
        replies.removeFirst()(true)
        command("transfers", "link", "t2")
        assertEquals("ab", commands.last().getJSONObject("data").text("value"))
        replies.removeFirst()(false)
        assertEquals(1, shell.editFailureCount)
        shell.perform("transfer-1", "import")
        assertEquals(2, commands.size)
        shell.edit("t2", "link", "")
        shell.perform("t2", "import")
        present("schedules", "edit", "schedules")
        state("schedules")
        replies.removeFirst()(true)
        assertEquals(3, commands.size)
        assertEquals(0, shell.editFailureCount)
        assertTrue(shell.handleNativeBack())
        command("schedules", "close", "schedules-1")
        present("transfers", "import", "import-2")
        state("transfers", scoped("transfers"))
        shell.edit("transfer-1", "link", "a")
        shell.perform("transfer-1", "import")
        state("transfers", null)
        replies.removeLast()(true)
        assertEquals(5, commands.size)
    }

    @Test fun fullScreenAndDialogFormsRouteTheirOwnDismissals() {
        for ((kind, page) in listOf("schedules" to "list", "deviceDialogs" to "add", "deviceDialogs" to "remove",
            "projectPicker" to null, "apiSetup" to null, "transfers" to "file", "transfers" to "github")) {
            present(kind, page)
            state(kind, scoped(kind).put("items", data("schedules").getJSONArray("items")))
            assertTrue(shell.handleNativeBack())
            command(kind, "close", data(kind).text("token"))
        }
        present("apiSetup")
        val disabled = scoped("schedules")
        disabled.getJSONArray("items").getJSONObject(0).getJSONObject("close").put("enabled", false)
        state("apiSetup", disabled)
        val count = commands.size
        assertTrue(shell.handleNativeBack())
        assertEquals(count, commands.size)
    }

    @Test fun settingsNavigationIsSeparateFromEachActiveFormAndAuthorizationIsScoped() {
        fun settings(page: String) {
            present("settings", page, "settings-$page")
            val nav = scoped("settingsNavigation").put("page", page)
            nav.getJSONArray("sections").put(JSONObject().put("id", page).put("label", page))
            state("settingsNavigation", nav)
        }
        settings("overview")
        assertTrue(shell.handleNativeBack())
        command("settingsNavigation", "close")
        for (page in listOf("general", "engine", "data")) {
            val domain = "settings" + page.replaceFirstChar { it.uppercase() }
            settings(page)
            state(domain, scoped(domain))
            assertEquals(data(domain).text("token"), shell.formPage?.token)
            assertEquals(shell.formPage?.token, shell.settings?.formToken)
            assertFalse(shell.settings!!.page.showsWebContent)
            assertEquals(domain, shell.settings?.formDomain?.wire)
            assertTrue(shell.handleNativeBack())
            command("settingsNavigation", "back")
        }
        settings("appearance")
        state("settingsAppearance", scoped("settingsAppearance"))
        shell.control(ControlDomain.SETTINGS_APPEARANCE, shell.settingsAppearance!!.token, "theme:dark")
        command("settingsAppearance", "theme:dark", "appearance-1")
        settings("remote")
        state("settingsDevices", scoped("settingsDevices"))
        assertNull(shell.settingsAppearance)
        shell.settingsAction(shell.settings!!, "add")
        command("settingsDevices", "add", "devices-1")
        settings("connectors")
        state("settingsMCP", scoped("settingsMCP"))
        shell.settingsAction(shell.settings!!, "authorize")
        command("settingsMCP", "authorize", "mcp-1")
        fun auth(token: String, url: String) = event("settingsMCP", JSONObject().put("event", "openAuthorization")
            .put("token", token).put("url", url))
        auth("wrong", "https://example.org/")
        for (bad in listOf("javascript:alert(1)", "https:///empty", "file:///notes", "not a URL")) auth("mcp-1", bad)
        auth("mcp-1", "https://example.org/auth")
        settings("overview")
        auth("mcp-1", "https://example.org/late")
        assertEquals(listOf("https://example.org/auth"), urls)
    }

    @Test fun skillsToolbarAndContentUseDistinctTokensAndDetailGoesBack() {
        present("skills", "list")
        state("skills", scoped("skills"))
        state("skillsContent", scoped("skillsContent"))
        shell.edit(shell.formToken!!, "query", "weather")
        command("skillsContent", "query", "content-1")
        assertTrue(shell.handleNativeBack())
        command("skills", "close", "skills-1")
        present("skills", "detail", "detail")
        assertNull(shell.formPage)
        state("skills", scoped("skills").put("list", JSONObject.NULL).put("token", "detail-token"))
        assertTrue(shell.handleNativeBack())
        command("skills", "back", "detail-token")
    }

    @Test fun overviewWorkspaceAndInlineSurfaceCommandsAreBoundToTheirPresentation() {
        present("overview")
        state("overview", scoped("schedules"))
        assertNotNull(shell.overview)
        assertTrue(shell.handleNativeBack())
        command("overview", "close")
        val close = """{"kind":"button","label":"Close","id":"dismiss","enabled":true}"""
        present("workspacePanel", "files")
        state("workspacePanel", JSONObject("""{"presentationId":"workspacePanel","token":"workspace","title":"Files",
            "close":$close,"tabs":[],"launcher":[],"content":[],"viewer":null,"confirmation":null}"""))
        assertNull(shell.overview)
        assertEquals("Files", shell.workspacePanel?.title)
        assertTrue(shell.handleNativeBack())
        command("workspacePanel", "dismiss", "workspace")
        present("inlineSurfaces", "projectMenu")
        state("inlineSurfaces", JSONObject("""{"presentationId":"inlineSurfaces","kind":"projectMenu","token":"inline",
            "title":"Choose","close":$close,"projects":[],"query":"","addProject":null}"""))
        assertTrue(shell.inlineSurface is InlineSurfaceState.ProjectMenu)
        assertTrue(shell.handleNativeBack())
        command("inlineSurfaces", "dismiss", "inline")
        present("none")
        assertNull(shell.inlineSurface)
        assertNull(shell.workspacePanel)
        assertFalse(shell.handleNativeBack())
    }

    @Test fun documentAccountScopeAndPresentationChangesRevokeOldControls() {
        state("composer")
        state("composerControls", editorControls())
        state("notifications")
        state("sidebar")
        state("cloudHistory", data("history"))
        state("contextMenu")
        state("questions")
        state("chatHeader")
        state("chatHeader", data("chatHeader").put("presentationId", "other").put("token", "stale"))
        assertEquals("menu", shell.header?.token)
        present("transfers", "export", "new", scope = "8")
        assertEquals(PresentationTarget.None, shell.target)
        state("transfers", data("transfers").put("presentationId", "new"))
        state("account", data("account").put("scope", "8"))
        assertEquals(PresentationTarget.Transfers(TransferPage.EXPORT), shell.target)
        assertEquals("transfer-1", shell.formToken)
        assertNull(shell.notifications)
        assertNull(shell.contextMenu)
        assertNull(shell.questionSession.panel)
        assertNull(shell.composer.editor)
        assertNull(shell.composerControls.forEditor("editor-1"))
        assertNull(shell.catalog)
        assertTrue(shell.cloudHistory.isEmpty())
        state("account", null)
        assertNull(shell.presentation)
        assertNull(shell.formPage)
        shell.onPageStarted()
        assertNull(shell.documentId)
        connect("new-doc")
        state("account")
        state("presentation", data("conversation"))
        state("composer")
        assertNull(shell.presentation)
        assertNull(shell.composer.editor)
        assertFalse(shell.handleNativeBack())
    }

    @Test fun lateMenuCompletionAndUnmatchedAccountSnapshotsCannotEscapeTheirOwner() {
        state("contextMenu")
        val copied = mutableListOf<String>()
        shell.contextMenuController.chooseCopy(shell.contextMenu!!, shell::contextCommand, copied::add)
        present("settings", "overview")
        replies.removeFirst()(true)
        assertTrue(copied.isEmpty())
        assertNull(shell.contextMenu)
        present("transfers", "import", "import", scope = "other")
        state("transfers")
        state("account", null)
        assertNull(shell.presentation)
        assertNull(shell.formPage)
    }

    @Test fun decodeFailureIsNotAbsenceAndUnexpectedWebRecoversOnlyForTranscriptOnly() {
        present("transfers", "file")
        state("transfers", scoped("transfers").put("items", "bad"))
        assertEquals("transfers", shell.decodeFailureDomain)
        assertEquals(HostRecoveryReason.DECODE_FAILURE, shell.hostRecovery?.reason)
        present("web")
        assertNull(shell.decodeFailureDomain)
        assertEquals(HostRecoveryState(HostRecoveryReason.UNEXPECTED_WEB, true), shell.hostRecovery)
        assertEquals("presentation" to "unexpected_web", diagnostics.last())
        assertFalse(shell.webInteractive)
        shell.onPageStarted()
        connect(domains = setOf("presentation"))
        present("web")
        assertNull(shell.hostRecovery)
        assertTrue(shell.webInteractive)
        shell.renderProcessGone()
        assertNull(shell.documentId)
        assertEquals(HostRecoveryState(HostRecoveryReason.RENDER_PROCESS_GONE, true), shell.hostRecovery)
        shell.onPageStarted()
        shell.showBridgeUnavailable()
        assertEquals(HostRecoveryState(HostRecoveryReason.WEBVIEW_UPDATE, false), shell.hostRecovery)
    }

    @Test fun pageLifecycleKeepsMainFrameErrorsAndRecoversUnavailableSavedRoute() {
        state("page")
        shell.slowLoading()
        assertTrue(shell.launchCover.slow)
        shell.showLoadError(ConsoleOrigin.HOME_URL, "HTTP 500")
        state("page", data("page").put("state", "ready"))
        assertTrue(shell.loadingCoverVisible)
        assertEquals("HTTP 500", shell.launchCover.errorMessage)
        shell.onPageStarted()
        connect()
        shell.restoringPage = ConsoleOrigin.HOME_URL + "/chat"
        state("page", data("page").put("href", shell.restoringPage).put("state", "unavailable").put("reason", "gone"))
        assertEquals(listOf(ConsoleOrigin.HOME_URL), loads)
        assertEquals(ConsoleOrigin.HOME_URL, remembered.last())
        state("page", data("page").put("state", "signIn"))
        assertTrue(shell.welcomeVisible)
        assertFalse(shell.loadingCoverVisible)
        state("page", data("crashed"))
        assertEquals(HostRecoveryReason.CRASHED, shell.hostRecovery?.reason)
    }
}
