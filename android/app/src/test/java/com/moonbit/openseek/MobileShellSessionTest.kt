package com.moonbit.openseek

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class MobileShellSessionTest {
    private val fixture = javaClass.getResourceAsStream("/protocol.json")!!.bufferedReader().use {
        JSONObject(it.readText())
    }
    private fun sample(name: String) = fixture.getJSONObject(name).toString()
    private fun data(name: String) = fixture.getJSONObject(name).getJSONObject("data")

    private val openChat = MobileCommand.open(RecentChatId("account-a", "22222222-2222-4222-8222-222222222222"))
    private val timeouts = mutableSetOf<Runnable>()

    private fun scheduleTimeout(expire: Runnable): Runnable {
        timeouts.add(expire)
        return Runnable { timeouts.remove(expire) }
    }

    @Test fun commandsMatchTheSharedWireExamples() {
        fun check(key: String, command: MobileCommand?) {
            val sample = fixture.getJSONObject(key)
            val encoded = requireNotNull(command).encode(sample.id("documentId"), sample.id("requestId"))
            assertTrue(key, sample.similar(encoded))
        }
        val history = requireNotNull(AccountHistory.decode(data("history")))
        val chat = history.chats.single { !it.current }
        check("open", MobileCommand.open(chat.id))
        val catalog = requireNotNull(MobileShellViews.workspaces(data("workspaces")))
        val project = catalog.remote.projects.single()
        val visible = project.chats.first { it.canOpen }
        check("openWorkspace", MobileCommand.workspace(project, WorkspaceAction.OpenConversation(visible.id)))
        assertNull(MobileCommand.workspace(project.copy(owner = null), WorkspaceAction.NewConversation))
        check("newWorkspace", MobileCommand.workspace(project, WorkspaceAction.NewConversation))
        check("moreWorkspace", MobileCommand.workspace(project, WorkspaceAction.ShowMore))
        check("refreshWorkspace", MobileCommand.refreshDevices(catalog.owner))
        val sidebar = requireNotNull(MobileShellViews.sidebar(data("sidebar")))
        val settings = sidebar.tools.single { it.id == "settings" }
        check("openSettings", MobileCommand.sidebar(requireNotNull(sidebar.owner), settings.id))
        val skills = requireNotNull(MobileShellPanels.skills(data("skills")))
        val tab = skills.page.tabs.single { !it.selected }
        check("selectTab", MobileCommand.control(ControlDomain.SKILLS, requireNotNull(skills.token), tab.id))
        val nav = requireNotNull(MobileShellPanels.navigation(data("settingsNavigation")))
        val remote = nav.sections.single { it.id == "remote" }
        check("openDevices", MobileCommand.control(ControlDomain.SETTINGS_NAVIGATION, nav.token, remote.id))
        val devices = requireNotNull(MobileShellPanels.devices(data("settingsDevices")))
        val remove = devices.rows.single().controls.single { !it.disabled }
        check("removeDevice", MobileCommand.control(ControlDomain.SETTINGS_DEVICES, devices.token, remove.id))
        val mcp = requireNotNull(MobileShellPanels.connectors(data("settingsMCP")))
        val link = mcp.rows.single().controls.single { it.kind == "link" && !it.disabled }
        check("authorize", MobileCommand.control(ControlDomain.SETTINGS_MCP, mcp.token, link.id))
        val header = requireNotNull(MobileShellPanels.header(data("chatHeader")))
        check("export", MobileCommand.control(ControlDomain.CHAT_HEADER, header.token, header.actions.single().id))
        check("jumpToLatest", MobileCommand.jumpToLatest(requireNotNull(MobileShellPanels.jump(data("jump"))).token))
    }

    @Test fun appearanceDecodesTheSharedCanvasAndRejectsInvalidChannels() {
        val data = data("appearance")
        assertEquals(MobileShellViews.Appearance("dark", listOf(25, 25, 25)), MobileShellViews.appearance(data))
        assertNull(MobileShellViews.appearance(data.put("canvas", org.json.JSONArray("[25,256,0]"))))
    }

    @Test fun controlsBelongToThePresentationThatPublishedThem() {
        val conversation = requireNotNull(MobileShellPanels.presentation(data("conversation")))
        val settings = requireNotNull(MobileShellPanels.presentation(data("settingsOverview")))
        val jump = data("jump")
        assertTrue(conversation.matches(jump))
        assertFalse(settings.matches(jump))
        assertEquals("Jump to latest", MobileShellPanels.jump(jump)?.label)
        assertEquals("export", MobileShellPanels.header(data("chatHeader"))?.actions?.single()?.id)
        assertNull(MobileShellPanels.presentation(JSONObject().put("kind", "none")))
    }

    @Test fun sharedDrawerAndPanelActionsKeepTheirOwnersAndAvailability() {
        val sidebar = requireNotNull(MobileShellViews.sidebar(data("sidebar")))
        assertEquals(MobileAccount.decode(data("account")), sidebar.owner)
        assertTrue(sidebar.tools.any { it.id == "newCloud" })
        assertTrue(sidebar.tools.map { it.id }.containsAll(listOf("settings", "skills")))
        val skills = requireNotNull(MobileShellPanels.skills(data("skills"))).page
        assertEquals("discover", skills.tabs.single { it.selected }.id)
        assertFalse(requireNotNull(skills.refresh).disabled)

        val navigation = requireNotNull(MobileShellPanels.navigation(data("settingsNavigation")))
        val overview = requireNotNull(MobileShellPanels.presentation(data("settingsOverview")))
        assertTrue(overview.matches(data("settingsNavigation")))
        assertFalse(overview.matches(data("settingsDevices")))
        assertTrue(navigation.sections.map { it.id }.containsAll(listOf("connectors", "remote")))
        val device = requireNotNull(MobileShellPanels.devices(data("settingsDevices"))).rows.single()
        assertEquals("remove:" + device.id, device.controls.single().id)
        val form = requireNotNull(MobileShellPanels.connectors(data("settingsMCP")))
        assertTrue(form.controls.single().disabled)
        val row = form.rows.single()
        assertEquals(SettingsStatus.Kind.CODE, row.statuses.single().kind)
        assertEquals("link", row.controls.single { it.id == "authorize" }.kind)
    }

    @Test fun androidOfferAndNegotiationFollowDownloadAvailability() {
        val expected = setOf(
            "appearance", "page", "account", "cloudHistory", "sidebar", "workspaces", "presentation",
            "skills", "skillsContent", "schedules", "transfers", "apiSetup", "deviceDialogs", "projectPicker",
            "settingsNavigation", "settingsGeneral", "settingsData", "settingsEngine", "settingsAppearance",
            "settingsDevices", "settingsMCP", "chatHeader", "transcript", "composer", "composerControls",
            "questions", "notifications", "contextMenu", "recovery", "exportSave", "chatBanner", "overview",
            "workspacePanel", "inlineSurfaces", "documentToolbar", "transcriptOnly",
        )
        assertEquals(36, expected.size)
        assertEquals(expected, MobileShellSession.CAPABILITIES)
        for (supported in listOf(true, false)) {
            val offered = MobileShellSession.capabilities(supported)
            assertEquals(if (supported) expected else expected - "exportSave", offered)
            val script = MobileShellSession.descriptor(supported)
            val host = JSONObject(script.substringAfter("seekMoonMobileShellHost = ").removeSuffix(";"))
            assertEquals(offered, host.getJSONArray("capabilities").toList().toSet())
            val session = MobileShellSession({ _, reply -> reply(true) }, { _, _ -> }, {}, ::scheduleTimeout, offered)
            session.documentCommitted()
            fun hello(names: Set<String>) = session.receive(JSONObject(sample("hello"))
                .put("capabilities", org.json.JSONArray(names)).toString())
            for (excluded in setOf("terminal", "composerCloudOnly", "hostedSurfaces") + (expected - offered)) {
                hello(offered + excluded)
                assertNull(session.documentId)
            }
            hello(offered)
            assertEquals("doc-a", session.documentId)
            assertEquals(supported, session.owns("exportSave"))
            session.navigationStarted()
            assertNull(session.documentId)
        }
    }

    @Test fun presentationKindsOnlyAcceptTheirOwnPages() {
        fun target(kind: String, page: String? = null) = MobileShellPanels.presentation(
            data("conversation").put("kind", kind).put("page", page),
        )?.target
        assertEquals(PresentationTarget.None, target("none"))
        assertEquals(PresentationTarget.Web, target("web"))
        assertEquals(PresentationTarget.Settings("remote"), target("settings", "remote"))
        assertEquals(PresentationTarget.Skills(true), target("skills", "detail"))
        assertEquals(PresentationTarget.Skills(false), target("skills", "list"))
        for (page in TransferPage.entries) assertEquals(PresentationTarget.Transfers(page), target("transfers", page.name.lowercase()))
        for (page in DeviceDialogPage.entries) assertEquals(PresentationTarget.DeviceDialogs(page), target("deviceDialogs", page.name.lowercase()))
        for (page in SchedulesPage.entries) assertEquals(PresentationTarget.Schedules(page), target("schedules", page.name.lowercase()))
        assertEquals(PresentationTarget.ApiSetup, target("apiSetup"))
        assertEquals(PresentationTarget.ProjectPicker, target("projectPicker"))
        assertEquals(PresentationTarget.Overview, target("overview"))
        assertEquals(PresentationTarget.WorkspacePanel(WorkspaceTabKind.CHANGES), target("workspacePanel", "changes"))
        assertEquals(PresentationTarget.InlineSurfaces("reviewChanges"), target("inlineSurfaces", "reviewChanges"))
        assertEquals(PresentationTarget.WorkspacePanel(null), target("workspacePanel"))
        assertEquals(PresentationTarget.InlineSurfaces(null), target("inlineSurfaces"))
        assertNull(target("terminal"))
        for (kind in listOf("skills", "settings", "deviceDialogs", "schedules", "transfers")) assertNull(target(kind))
        for (kind in listOf("none", "web", "overview", "projectPicker", "apiSetup", "skills", "settings", "deviceDialogs",
            "schedules", "transfers", "workspacePanel", "inlineSurfaces")) assertNull(target(kind, "unknown"))
    }

    @Test fun controlQuoteAndSaveResultUseTheV2Envelope() {
        fun check(command: MobileCommand, domain: String, action: String, data: String) {
            val wire = command.encode("doc", "command")
            assertEquals(domain, wire.getString("domain"))
            assertEquals(action, wire.getString("action"))
            assertTrue(JSONObject(data).similar(wire.getJSONObject("data")))
        }
        check(MobileCommand.control(ControlDomain.TRANSFERS, "t", "link", ""), "transfers", "link",
            """{"token":"t","value":""}""")
        check(MobileCommand.inlineQuote("line\n二"), "inlineSurfaces", "quote", """{"text":"line\n二"}""")
        fun save(outcome: ExportSaveOutcome, expected: String) =
            check(MobileCommand.exportSaveResult("job", outcome), "exportSave", "saveResult", expected)
        save(ExportSaveOutcome.Saved("a.html"), """{"requestId":"job","status":"saved","displayName":"a.html"}""")
        save(ExportSaveOutcome.Saved(null), """{"requestId":"job","status":"saved"}""")
        save(ExportSaveOutcome.Cancelled, """{"requestId":"job","status":"cancelled"}""")
        save(ExportSaveOutcome.Failed("write"), """{"requestId":"job","status":"failed","reason":"write"}""")
    }

    @Test fun onlyTheMatchingFinalResultSettlesARequest() {
        val sent = mutableListOf<JSONObject>()
        val admissions = mutableListOf<(Boolean) -> Unit>()
        val outcomes = mutableListOf<Boolean>()
        val shell = MobileShellSession({ _, reply -> reply(true) }, { message, admit ->
            sent.add(message)
            admissions.add(admit)
        }, {}, ::scheduleTimeout)
        shell.documentCommitted()
        shell.receive(sample("hello"))
        fun open() = shell.command(openChat, outcomes::add)
        fun reply(name: String) = JSONObject(sample(name)).put("requestId", sent.last().getString("requestId"))
        open()
        shell.receive(reply("accepted").toString())
        shell.receive(reply("completed").put("documentId", "old").toString())
        shell.receive(reply("completed").put("requestId", "other").toString())
        assertTrue(outcomes.isEmpty())
        shell.receive(reply("failed").toString())
        shell.receive(reply("completed").toString())
        admissions.single()(false)
        assertEquals(listOf(false), outcomes)
        assertTrue(timeouts.isEmpty())

        open()
        admissions.last()(true)
        shell.receive(reply("accepted").toString())
        timeouts.single().run()
        shell.receive(reply("completed").toString())
        assertEquals(listOf(false, false), outcomes)
        assertEquals(2, sent.size)

        open()
        shell.navigationStarted()
        shell.receive(reply("completed").toString())
        admissions.last()(true)
        assertEquals(listOf(false, false, false), outcomes)
        assertTrue(timeouts.isEmpty())
    }

    @Test fun newScopeRetiresRequestsEvenWhenTheLoginIdIsUnchanged() {
        val completed = mutableListOf<Boolean>()
        val session = MobileShellSession({ _, reply -> reply(true) }, { _, admit -> admit(true) }, {}, ::scheduleTimeout)
        session.documentCommitted()
        session.receive(sample("hello"))
        session.receive(sample("account"))
        session.command(openChat, completed::add)
        session.receive(sample("account"))
        assertTrue(completed.isEmpty())
        session.receive(JSONObject(sample("account")).put("data", data("account").put("scope", "8")).toString())
        assertEquals(listOf(false), completed)
        assertTrue(timeouts.isEmpty())
    }

    @Test fun invalidCapabilitiesCannotClaimTheShellDocument() {
        val invalid = fixture.getJSONObject("invalidHelloCapabilities")
        for (name in invalid.keys()) {
            val events = mutableListOf<ConsoleBridgeEvent>()
            val shell = MobileShellSession({ _, reply -> reply(true) }, { _, _ -> }, events::add, ::scheduleTimeout)
            shell.documentCommitted()
            shell.receive(JSONObject(sample("hello")).put("capabilities", invalid.get(name)).toString())
            assertTrue(name, events.isEmpty())
            shell.receive(sample("hello"))
            assertEquals(name, ConsoleBridgeEvent.ShellConnected(setOf("page", "account", "cloudHistory")), events.single())
        }
    }

    @Test fun negotiatedDocumentOwnsItsDomainsAndItsCommandResults() {
        val checks = mutableListOf<(Boolean) -> Unit>()
        val sent = mutableListOf<JSONObject>()
        val events = mutableListOf<ConsoleBridgeEvent>()
        val shell = MobileShellSession({ _, check -> checks.add(check) }, { msg, reply ->
            sent.add(msg)
            reply(true)
        }, events::add, ::scheduleTimeout)
        shell.documentCommitted()
        shell.receive(sample("hello"))
        shell.receive(sample("account"))
        shell.receive(sample("sidebar"))
        shell.receive(sample("openSidebar"))
        shell.receive(sample("history"))
        assertTrue(events.isEmpty())
        checks.single()(true)
        assertTrue(events.none { it is ConsoleBridgeEvent.ShellEvent })
        assertEquals(listOf("account", "cloudHistory"), events.filterIsInstance<ConsoleBridgeEvent.ShellState>().map { it.domain })
        val outcomes = mutableListOf<Boolean>()
        shell.command(openChat, outcomes::add)
        val request = sent.single()
        assertTrue(request.similar(JSONObject(sample("open")).put("requestId", request.getString("requestId"))))
        fun reply(name: String) = JSONObject(sample(name)).put("requestId", request.getString("requestId"))
        shell.receive(reply("completed").put("domain", "page").toString())
        shell.receive(reply("accepted").toString())
        assertTrue(outcomes.isEmpty())
        shell.receive(reply("completed").toString())
        shell.receive(reply("rejected").toString())
        assertEquals(listOf(true), outcomes)

        shell.command(openChat, outcomes::add)
        shell.receive(sample("crashed"))
        assertTrue(shell.crashed)
        val last = events.size
        shell.receive(sample("hello"))
        shell.receive(sample("page"))
        assertEquals(last, events.size)
        assertEquals(listOf(true, false), outcomes)

        shell.navigationStarted()
        shell.documentCommitted()
        shell.receive(sample("hello"))
        shell.navigationStarted()
        shell.receive(sample("hello"))
        checks.last()(true)
        shell.receive(sample("history"))
        assertFalse(shell.owns("cloudHistory"))
        assertEquals(last, events.size)
        shell.documentCommitted()
        checks.last()(true)
        assertTrue(shell.owns("cloudHistory"))
        assertEquals("cloudHistory", (events.last() as ConsoleBridgeEvent.ShellState).domain)
    }

    @Test fun sameUrlReloadWaitsForTheCommittedDocumentAndKeepsItsEarlyState() {
        val events = mutableListOf<ConsoleBridgeEvent>()
        var liveDocument = fixture.getJSONObject("hello").getString("documentId")
        val shell = MobileShellSession({ id, reply -> reply(id == liveDocument) }, { _, _ -> }, events::add, ::scheduleTimeout)

        shell.documentCommitted()
        shell.receive(sample("hello"))
        assertTrue(shell.owns("page"))
        shell.navigationStarted()
        events.clear()
        // The outgoing document can still answer JS calls after navigation starts.
        shell.receive(sample("hello"))
        shell.receive(sample("crashed"))
        assertTrue(events.isEmpty())

        liveDocument = "replacement"
        shell.receive(JSONObject(sample("hello")).put("documentId", liveDocument).toString())
        val ready = JSONObject(sample("page")).put("documentId", liveDocument)
        ready.getJSONObject("data").put("state", "ready")
        shell.receive(ready.toString())
        assertTrue(events.isEmpty())

        shell.documentCommitted()
        assertTrue(shell.owns("page"))
        assertFalse(shell.crashed)
        val page = events.filterIsInstance<ConsoleBridgeEvent.ShellState>().single()
        assertEquals("ready", page.data?.getString("state"))
    }

    @Test fun accountChangesMayArriveOnEitherSideOfTheHistorySnapshot() {
        val current = MobileAccountHistory()
        val first = AccountHistory.decode(fixture.getJSONObject("history").getJSONObject("data"))!!
        val second = AccountHistory.decode(JSONObject(firstAccountChanged()))!!
        current.present(first)
        assertTrue(current.chats.isEmpty())
        current.identify(first.account)
        assertEquals(2, current.chats.size)
        assertEquals(2, current.chats.map { it.id }.distinct().size)
        assertEquals(1, current.chats.map { it.title }.distinct().size)
        current.present(second)
        current.identify(second.account)
        current.present(first)
        assertEquals(second.chats, current.chats)
        val invalid = fixture.getJSONObject("history").getJSONObject("data").put("account", "different")
        current.present(AccountHistory.decode(invalid))
        assertTrue(current.chats.isEmpty())
        current.identify(null)
        current.present(AccountHistory.decode(fixture.getJSONObject("emptyHistory").getJSONObject("data")))
        assertTrue(current.chats.isEmpty())
    }

    @Test fun workspaceControlsUseActionsFromTheDisplayedProjectAndConversation() {
        val catalog = fixture.getJSONObject("workspaces").getJSONObject("data")
        val workspaces = requireNotNull(MobileShellViews.workspaces(catalog))
        assertEquals(MobileAccount.decode(data("account")), workspaces.owner)
        val remote = workspaces.remote
        assertTrue(remote.canRefresh)
        val project = remote.projects.single()
        assertTrue(project.canCreate)
        assertTrue(project.hasMore)
        assertEquals(remote.devices.single().id, project.channel)
        assertTrue(project.chats.all { it.canOpen && it.channel == project.channel })
        val row = catalog.getJSONArray("projects").getJSONObject(0)
        row.put("actions", org.json.JSONArray())
        assertFalse(MobileShellViews.workspaces(catalog)!!.remote.projects.single().canCreate)
        row.remove("actions")
        assertNull(MobileShellViews.workspaces(catalog))
    }

    private fun firstAccountChanged() = fixture.getJSONObject("history").getJSONObject("data")
        .toString().replace("account-a", "account-b")
}
