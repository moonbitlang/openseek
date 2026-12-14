package com.moonbit.openseek

import org.json.JSONObject

internal object MobileShellPanels {
    data class Presentation(val id: String, val accountScope: String, val kind: String, val page: String?) {
        fun matches(data: JSONObject?) = data?.opt("presentationId") == id
    }

    fun presentation(data: JSONObject?): Presentation? = runCatching {
        val obj = requireNotNull(data)
        val kind = obj.id("kind")
        val page = if (obj.has("page")) obj.nullableText("page") else null
        require(when (kind) {
            "none", "web" -> page == null
            "skills" -> page == "list" || page == "detail"
            "settings" -> !page.isNullOrEmpty()
            else -> false
        })
        Presentation(obj.id("presentationId"), obj.id("accountScope"), kind, page)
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
        ConsolePanel.Skills(ConsoleSkillsPage(obj.text("title"), "system", close, refresh, tabs, list == null), obj.id("token"))
    }.getOrNull()

    fun navigation(data: JSONObject?): Navigation? = runCatching {
        val obj = requireNotNull(data)
        val sections = obj.objects("sections") {
            val id = it.id()
            SettingsControl(id, id, it.text("label"), "button", false, false, false)
        }
        val page = obj.id("page")
        require(page == "overview" || sections.any { it.id == page })
        Navigation(obj.id("token"), page, sections)
    }.getOrNull()

    private fun button(obj: JSONObject) = SettingsControl(
        obj.id(), "", obj.text("label"), obj.optString("kind", "button"), false, !obj.bool("enabled"), false,
    )

    fun devices(data: JSONObject?): Form? = runCatching {
        val obj = requireNotNull(data)
        val devices = obj.objects("devices") {
            SettingsRow(it.id(), it.text("name"), it.text("status"), emptyList(), null,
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
                emptyList(), null, statuses, row.objects("controls", ::button))
        }
        Form(obj.id("token"), rows, listOf(button(form.getJSONObject("refresh"))), heading = form.text("heading"))
    }.getOrNull()

    fun settings(nav: Navigation, form: Form?, domain: ControlDomain?, identity: AccountIdentity, title: String): ConsolePanel.Settings {
        val page = ConsoleSettings(
            title = nav.sections.firstOrNull { it.id == nav.page }?.label ?: title,
            section = nav.page, close = "close", theme = "system", overview = nav.page == "overview",
            hosted = domain == null, identity = identity, canvasRgb = null, sections = nav.sections,
            actions = form?.controls.orEmpty(), rows = form?.rows.orEmpty(), alerts = form?.notices.orEmpty(),
            picker = null, heading = form?.heading,
        )
        return ConsolePanel.Settings(page, nav.token, domain, form?.token)
    }
}
