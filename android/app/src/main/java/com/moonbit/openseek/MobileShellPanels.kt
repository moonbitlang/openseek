package com.moonbit.openseek

import org.json.JSONObject

internal sealed interface PresentationTarget {
    data object None : PresentationTarget
    data object Web : PresentationTarget
    data class Skills(val detail: Boolean) : PresentationTarget
    data class Settings(val page: String) : PresentationTarget
    data class Transfers(val page: TransferPage) : PresentationTarget
    data class Schedules(val page: SchedulesPage) : PresentationTarget
    data object ApiSetup : PresentationTarget
    data class DeviceDialogs(val page: DeviceDialogPage) : PresentationTarget
    data object ProjectPicker : PresentationTarget
    data object Overview : PresentationTarget
    data class WorkspacePanel(val tab: WorkspaceTabKind?, val webOverlay: Boolean = false) : PresentationTarget
    data class InlineSurfaces(val kind: String?) : PresentationTarget
}

internal object MobileShellPanels {
    data class Presentation(val id: String, val accountScope: String, val target: PresentationTarget) {
        fun matches(data: JSONObject?) = data?.opt("presentationId") == id
    }

    fun presentation(data: JSONObject?): Presentation? = runCatching {
        val obj = requireNotNull(data)
        val kind = obj.id("kind")
        val page = if (obj.has("page")) obj.nullableText("page") else null
        require(page != "")
        val target = when (kind) {
            "skills" -> PresentationTarget.Skills(when (page) {
                "list" -> false
                "detail" -> true
                else -> error("Invalid skills page")
            })
            "settings" -> {
                require(page != null && page in setOf("overview", "general", "appearance", "engine", "data", "remote", "connectors"))
                PresentationTarget.Settings(page)
            }
            "transfers" -> PresentationTarget.Transfers(when (page) {
                "export" -> TransferPage.EXPORT
                "file" -> TransferPage.FILE
                "import" -> TransferPage.IMPORT
                "github" -> TransferPage.GITHUB
                else -> error("Invalid transfers page")
            })
            "schedules" -> PresentationTarget.Schedules(when (page) {
                "list" -> SchedulesPage.LIST
                "edit" -> SchedulesPage.EDIT
                else -> error("Invalid schedules page")
            })
            "deviceDialogs" -> PresentationTarget.DeviceDialogs(when (page) {
                "add" -> DeviceDialogPage.ADD
                "remove" -> DeviceDialogPage.REMOVE
                else -> error("Invalid deviceDialogs page")
            })
            "workspacePanel" -> PresentationTarget.WorkspacePanel(
                page?.let(WorkspaceTabKind::decode), obj.has("webOverlay") && obj.bool("webOverlay"),
            )
            "inlineSurfaces" -> {
                require(page == null || page in setOf("subagent", "artifactFollowup", "reviewChanges"))
                PresentationTarget.InlineSurfaces(page)
            }
            else -> {
                require(page == null)
                when (kind) {
                    "none" -> PresentationTarget.None
                    "web" -> PresentationTarget.Web
                    "apiSetup" -> PresentationTarget.ApiSetup
                    "projectPicker" -> PresentationTarget.ProjectPicker
                    "overview" -> PresentationTarget.Overview
                    else -> error("Unknown presentation kind")
                }
            }
        }
        Presentation(obj.id("presentationId"), obj.id("accountScope"), target)
    }.getOrNull()

    data class Header(val token: String, val actions: List<CatalogTool>)
    data class Jump(val token: String, val label: String)
    data class Navigation(val token: String, val page: String, val sections: List<SettingsControl>)
    data class Form(
        val token: String, val rows: List<SettingsRow>, val controls: List<SettingsControl>,
        val notices: List<String> = emptyList(), val heading: String? = null,
    )

    fun header(data: JSONObject?): Header? = runCatching {
        val obj = requireNotNull(data)
        Header(obj.id("token"), obj.objects("actions") { CatalogTool(it.id(), it.text("title"), true) })
    }.getOrNull()

    fun jump(data: JSONObject?): Jump? = runCatching {
        val obj = requireNotNull(data)
        Jump(obj.id("token"), obj.text("label"))
    }.getOrNull()

    fun skills(data: JSONObject?): ConsolePanel.Skills? = runCatching {
        val obj = requireNotNull(data)
        val list = obj.optionalObject("list")
        val tabs = list?.objects("tabs") {
            val count = if (it.isNull("count")) null else it.get("count") as Int
            val label = it.text("label") + (count?.let { n -> " ($n)" } ?: "")
            SkillsAction(it.id(), label, false, it.bool("selected"))
        }.orEmpty()
        val close = SkillsAction(if (list == null) "back" else "close", obj.text("dismiss"), false, false)
        val refresh = list?.let { SkillsAction("refresh", it.text("refresh"), !it.bool("canRefresh"), false) }
        ConsolePanel.Skills(ConsoleSkillsPage(obj.text("title"), close, refresh, tabs, list == null), obj.id("token"))
    }.getOrNull()

    fun navigation(data: JSONObject?): Navigation? = runCatching {
        val obj = requireNotNull(data)
        val sections = obj.objects("sections") {
            SettingsControl(it.id(), it.text("label"))
        }
        val page = obj.id("page")
        require(page == "overview" || sections.any { it.id == page })
        Navigation(obj.id("token"), page, sections)
    }.getOrNull()

    private fun button(obj: JSONObject) = SettingsControl(
        obj.id(), obj.text("label"), obj.optString("kind", "button"), !obj.bool("enabled"),
    )

    fun devices(data: JSONObject?): Form? = runCatching {
        val obj = requireNotNull(data)
        val devices = obj.objects("devices") {
            SettingsRow(it.id(), it.text("name"), it.text("status"),
                controls = listOfNotNull(it.optionalObject("remove")?.let(::button)))
        }
        val alerts = obj.getJSONArray("alerts")
        val notices = List(alerts.length()) { alerts.get(it) as String } + listOfNotNull(obj.nullableText("empty"))
        Form(obj.id("token"), devices, listOfNotNull(obj.optionalObject("add")?.let(::button),
            button(obj.getJSONObject("refresh"))), notices)
    }.getOrNull()

    fun connectors(data: JSONObject?): Form? = runCatching {
        val obj = requireNotNull(data)
        val form = obj.getJSONObject("form")
        val rows = form.objects("rows") { row ->
            val statuses = row.objects("statuses") {
                val kind = when (it.text("kind")) {
                    "status" -> SettingsStatus.Kind.STATUS
                    "code" -> SettingsStatus.Kind.CODE
                    "success" -> SettingsStatus.Kind.SUCCESS
                    "error" -> SettingsStatus.Kind.ERROR
                    else -> error("Unknown connector status")
                }
                SettingsStatus(it.text("text"), kind)
            }
            SettingsRow(row.id(), row.text("title"), row.nullableText("detail").orEmpty(),
                statuses, row.objects("controls", ::button))
        }
        Form(obj.id("token"), rows, listOf(button(form.getJSONObject("refresh"))), heading = form.text("heading"))
    }.getOrNull()

    fun settings(
        nav: Navigation, form: Form?, domain: ControlDomain?, identity: AccountIdentity, title: String,
        formToken: String? = form?.token,
    ): ConsolePanel.Settings {
        val page = ConsoleSettings(
            title = nav.sections.firstOrNull { it.id == nav.page }?.label ?: title,
            close = "close", overview = nav.page == "overview",
            hosted = formToken == null && nav.page != "overview", identity = identity, sections = nav.sections,
            actions = form?.controls.orEmpty(), rows = form?.rows.orEmpty(), alerts = form?.notices.orEmpty(),
            heading = form?.heading,
        )
        return ConsolePanel.Settings(page, nav.token, domain, formToken)
    }
}
