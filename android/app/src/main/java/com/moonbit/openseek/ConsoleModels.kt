package com.moonbit.openseek

import org.json.JSONArray
import org.json.JSONObject

internal data class AccountIdentity(
    val name: String,
    val avatar: String?,
)

internal data class CatalogChat(
    val id: String,
    val title: String,
    val current: Boolean,
    val channel: String?,
    val canOpen: Boolean = true,
)

internal sealed interface RecentChatId : java.io.Serializable {
    data class Cloud(val account: String, val session: String) : RecentChatId
    data class Legacy(val elementId: String) : RecentChatId
}

internal data class RecentChat(
    val id: RecentChatId,
    val title: String,
    val current: Boolean,
)

internal data class CatalogProject(
    val id: String,
    val title: String,
    val channel: String,
    val current: Boolean,
    val canCreate: Boolean,
    val hasMore: Boolean,
    val chats: List<CatalogChat>,
    val owner: MobileAccount? = null,
)

internal data class ProjectNotice(
    val kind: Kind,
    val text: String,
) {
    enum class Kind { INCOMPATIBLE, LOADING, FAILED }
}

internal data class CatalogDevice(
    val id: String,
    val name: String,
    val hostname: String?,
    val online: Boolean,
    val projectNotice: ProjectNotice?,
)

internal data class CatalogRemote(
    val devices: List<CatalogDevice>,
    val projects: List<CatalogProject>,
    val loading: Boolean,
    val error: String?,
    val canRefresh: Boolean = true,
) {
    fun displayName(device: CatalogDevice): String {
        val peers = devices.filter { it.id != device.id && it.name == device.name }
        if (peers.isEmpty()) return device.name
        val host = device.hostname
        if (!host.isNullOrEmpty() && host != device.name && peers.none { it.hostname == host }) {
            return "${device.name} · $host"
        }
        return "${device.name} · ${device.id.removePrefix("remote.")}"
    }
}

internal data class CatalogTool(
    val id: String,
    val title: String,
    val enabled: Boolean,
)

internal data class ConsoleCatalog(
    val chats: List<RecentChat>,
    val tools: List<CatalogTool>,
    val remote: CatalogRemote,
    val canCreate: Boolean,
    val canImport: Boolean,
    val canRetry: Boolean,
    val inWorkspace: Boolean,
    val notice: String,
    val account: String,
    val avatar: String?,
    val owner: MobileAccount? = null,
)

internal data class SettingsControl(
    val id: String,
    val sourceId: String,
    val label: String,
    val kind: String,
    val selected: Boolean,
    val disabled: Boolean,
    val danger: Boolean,
)

internal data class SettingsStatus(
    val text: String,
    val kind: Kind,
) {
    enum class Kind { STATUS, SUCCESS, ERROR, CODE }
}

internal data class SettingsRow(
    val id: String,
    val title: String,
    val detail: String,
    val values: List<String>,
    val avatar: String?,
    val statuses: List<SettingsStatus> = emptyList(),
    val controls: List<SettingsControl>,
)

internal data class SettingsChoices(
    val title: String,
    val close: String,
    val options: List<SettingsControl>,
)

internal data class ConsoleSettings(
    val title: String,
    val section: String,
    val close: String,
    val theme: String,
    val overview: Boolean,
    val hosted: Boolean,
    val identity: AccountIdentity,
    val canvasRgb: List<Int>?,
    val sections: List<SettingsControl>,
    val actions: List<SettingsControl>,
    val rows: List<SettingsRow>,
    val alerts: List<String>,
    val picker: SettingsChoices?,
    val heading: String? = null,
) {
    val showsWebContent: Boolean get() = hosted && !overview

    val accountPreferences: List<SettingsRow>
        get() {
            if (hosted) return emptyList()
            val tabId = when (section) {
                "settings-panel-general" -> "settings-tab-general"
                "settings-panel-account" -> "settings-tab-account"
                else -> return emptyList()
            }
            val accountTab = sections.firstOrNull { it.sourceId == tabId } ?: return emptyList()
            if (rows.firstOrNull()?.title != accountTab.label) return emptyList()
            return rows.drop(1).filter { row ->
                row.controls.any { it.kind == "toggle" } ||
                    (row.controls.isEmpty() && row.detail.isNotEmpty() && row.values.isNotEmpty())
            }
        }
}

internal data class SkillsAction(
    val id: String,
    val label: String,
    val disabled: Boolean,
    val selected: Boolean,
)

internal data class ConsoleSkillsPage(
    val title: String,
    val theme: String,
    val close: SkillsAction,
    val refresh: SkillsAction?,
    val tabs: List<SkillsAction>,
    val detail: Boolean,
)

internal data class MenuPlacement(
    val x: Float,
    val y: Float,
    val size: Float,
)

internal sealed interface ConsolePanel {
    data class Settings(
        val page: ConsoleSettings, val navigationToken: String? = null,
        val formDomain: ControlDomain? = null, val formToken: String? = null,
    ) : ConsolePanel
    data class Skills(val page: ConsoleSkillsPage, val token: String? = null) : ConsolePanel
}

internal sealed interface ConsoleBridgeEvent {
    data class Loading(val href: String, val inline: Boolean) : ConsoleBridgeEvent
    data class Ready(val href: String, val chat: Boolean, val unavailable: String?) : ConsoleBridgeEvent
    data class Login(val visible: Boolean) : ConsoleBridgeEvent
    data class Update(
        val catalog: ConsoleCatalog?,
        val menu: MenuPlacement?,
        val theme: String,
        val canvasRgb: List<Int>?,
        val commands: List<String>,
        val covered: Boolean = false,
    ) : ConsoleBridgeEvent
    data class CloudHistory(val chats: List<RecentChat>) : ConsoleBridgeEvent
    data class OpenDrawer(val catalog: ConsoleCatalog?) : ConsoleBridgeEvent
    data class Panel(val panel: ConsolePanel?) : ConsoleBridgeEvent
    data class RefreshDone(val token: String) : ConsoleBridgeEvent
    data class ShellConnected(val domains: Set<String>) : ConsoleBridgeEvent
    data class ShellState(val domain: String, val data: JSONObject?) : ConsoleBridgeEvent
    data class ShellEvent(val domain: String, val data: JSONObject) : ConsoleBridgeEvent
}

internal object ConsoleBridgeParser {
    fun parseCloudHistory(raw: String): ConsoleBridgeEvent.CloudHistory? = runCatching {
        ConsoleBridgeEvent.CloudHistory(cloudChats(JSONArray(raw)))
    }.getOrNull()

    fun cloudChats(rows: JSONArray): List<RecentChat> = List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        val id = row.getJSONObject("id")
        val account = (id.get("account") as String).also { require(it.isNotEmpty()) }
        val session = (id.get("session") as String).also { require(it.isNotEmpty()) }
        RecentChat(RecentChatId.Cloud(account, session), row.get("title") as String, row.get("current") as Boolean)
    }

    fun parse(raw: String): ConsoleBridgeEvent? = runCatching {
        val obj = JSONObject(raw)
        when (obj.optString("event")) {
            "loading" -> ConsoleBridgeEvent.Loading(
                href = obj.optString("href"),
                inline = obj.optBoolean("inline", false),
            )
            "ready" -> ConsoleBridgeEvent.Ready(
                href = obj.optString("href"),
                chat = obj.optBoolean("chat", false),
                unavailable = obj.optStringOrNull("unavailable"),
            )
            "login" -> ConsoleBridgeEvent.Login(visible = obj.optBoolean("visible", false))
            "update" -> ConsoleBridgeEvent.Update(
                catalog = obj.optJSONObject("data")?.let(::parseCatalog),
                menu = obj.optJSONObject("menu")?.let(::parseMenu),
                theme = obj.optString("theme"),
                canvasRgb = obj.optJSONArray("canvas")?.let(::parseRgb),
                commands = obj.optJSONArray("commands").toStringList(),
                covered = obj.optBoolean("covered"),
            )
            "open" -> ConsoleBridgeEvent.OpenDrawer(
                catalog = obj.optJSONObject("data")?.let(::parseCatalog),
            )
            "panel" -> {
                val mode = obj.optStringOrNull("mode")
                val data = obj.optJSONObject("data")
                val panel = when {
                    mode == null || data == null -> null
                    mode == "settings" || mode == "toolbar" -> parseSettings(data)?.let(ConsolePanel::Settings)
                    mode == "list" || mode == "detail" -> parseSkills(data)?.let(ConsolePanel::Skills)
                    else -> null
                }
                ConsoleBridgeEvent.Panel(panel)
            }
            "refreshDone" -> ConsoleBridgeEvent.RefreshDone(token = obj.optString("token"))
            else -> null
        }
    }.getOrNull()

    private fun parseMenu(obj: JSONObject): MenuPlacement = MenuPlacement(
        x = obj.optDouble("x", 0.0).toFloat(),
        y = obj.optDouble("y", 0.0).toFloat(),
        size = obj.optDouble("size", 40.0).toFloat(),
    )

    private fun parseRgb(array: JSONArray): List<Int>? {
        if (array.length() < 3) return null
        return listOf(array.optInt(0), array.optInt(1), array.optInt(2))
    }

    private fun parseChat(obj: JSONObject): CatalogChat = CatalogChat(
        id = obj.getString("id"),
        title = obj.optString("title"),
        current = obj.optBoolean("current", false),
        channel = obj.optStringOrNull("channel"),
    )

    private fun parseNotice(obj: JSONObject): ProjectNotice? {
        val kind = when (obj.optString("kind")) {
            "incompatible" -> ProjectNotice.Kind.INCOMPATIBLE
            "loading" -> ProjectNotice.Kind.LOADING
            "failed" -> ProjectNotice.Kind.FAILED
            else -> return null
        }
        return ProjectNotice(kind = kind, text = obj.optString("text"))
    }

    private fun parseDevice(obj: JSONObject): CatalogDevice = CatalogDevice(
        id = obj.getString("id"),
        name = obj.optString("name"),
        hostname = obj.optStringOrNull("hostname"),
        online = obj.optBoolean("online", false),
        projectNotice = obj.optJSONObject("projectNotice")?.let(::parseNotice),
    )

    private fun parseProject(obj: JSONObject): CatalogProject = CatalogProject(
        id = obj.getString("id"),
        title = obj.optString("title"),
        channel = obj.optString("channel"),
        current = obj.optBoolean("current", false),
        canCreate = obj.optBoolean("canCreate", false),
        hasMore = obj.optBoolean("hasMore", false),
        chats = obj.optJSONArray("chats").mapObjects(::parseChat),
    )

    private fun parseCatalog(obj: JSONObject): ConsoleCatalog {
        val remoteObj = obj.optJSONObject("remote")
        val remote = CatalogRemote(
            devices = remoteObj?.optJSONArray("devices").mapObjects(::parseDevice),
            projects = remoteObj?.optJSONArray("projects").mapObjects(::parseProject),
            loading = remoteObj?.optBoolean("loading", false) ?: false,
            error = remoteObj?.optStringOrNull("error"),
        )
        return ConsoleCatalog(
            chats = obj.optJSONArray("chats").mapObjects { row ->
                RecentChat(RecentChatId.Legacy(row.getString("id")), row.optString("title"), row.optBoolean("current"))
            },
            tools = obj.optJSONArray("tools").mapObjects { tool ->
                CatalogTool(
                    id = tool.getString("id"),
                    title = tool.optString("title"),
                    enabled = tool.optBoolean("enabled", true),
                )
            },
            remote = remote,
            canCreate = obj.optBoolean("canCreate", false),
            canImport = obj.optBoolean("canImport", false),
            canRetry = obj.optBoolean("canRetry", false),
            inWorkspace = obj.optBoolean("inWorkspace", false),
            notice = obj.optString("notice"),
            account = obj.optString("account"),
            avatar = obj.optStringOrNull("avatar"),
        )
    }

    private fun parseControl(obj: JSONObject): SettingsControl = SettingsControl(
        id = obj.getString("id"),
        sourceId = obj.optString("sourceID"),
        label = obj.optString("label"),
        kind = obj.optString("kind", "button"),
        selected = obj.optBoolean("selected", false),
        disabled = obj.optBoolean("disabled", false),
        danger = obj.optBoolean("danger", false),
    )

    private fun parseSettings(obj: JSONObject): ConsoleSettings? {
        val close = obj.optStringOrNull("close") ?: return null
        val identityObj = obj.optJSONObject("identity")
        val pickerObj = obj.optJSONObject("picker")
        return ConsoleSettings(
            title = obj.optString("title"),
            section = obj.optString("section"),
            close = close,
            theme = obj.optString("theme", "system"),
            overview = obj.optBoolean("overview", false),
            hosted = obj.optBoolean("hosted", false),
            identity = AccountIdentity(
                name = identityObj?.optString("name") ?: "",
                avatar = identityObj?.optStringOrNull("avatar"),
            ),
            canvasRgb = obj.optJSONArray("canvas")?.let(::parseRgb),
            sections = obj.optJSONArray("sections").mapObjects(::parseControl),
            actions = obj.optJSONArray("actions").mapObjects(::parseControl),
            rows = obj.optJSONArray("rows").mapObjects { row ->
                SettingsRow(
                    id = row.getString("id"),
                    title = row.optString("title"),
                    detail = row.optString("detail"),
                    values = row.optJSONArray("values").toStringList(),
                    avatar = row.optStringOrNull("avatar"),
                    statuses = row.optJSONArray("statuses").mapObjects { status ->
                        val kind = when (status.optString("kind")) {
                            "code" -> SettingsStatus.Kind.CODE
                            "error" -> SettingsStatus.Kind.ERROR
                            "success" -> SettingsStatus.Kind.SUCCESS
                            else -> SettingsStatus.Kind.STATUS
                        }
                        SettingsStatus(text = status.optString("text"), kind = kind)
                    },
                    controls = row.optJSONArray("controls").mapObjects(::parseControl),
                )
            },
            alerts = obj.optJSONArray("alerts").toStringList(),
            picker = pickerObj?.let { picker ->
                SettingsChoices(
                    title = picker.optString("title"),
                    close = picker.getString("close"),
                    options = picker.optJSONArray("options").mapObjects(::parseControl),
                )
            },
            heading = obj.optStringOrNull("heading"),
        )
    }

    private fun parseSkillsAction(obj: JSONObject): SkillsAction = SkillsAction(
        id = obj.getString("id"),
        label = obj.optString("label"),
        disabled = obj.optBoolean("disabled", false),
        selected = obj.optBoolean("selected", false),
    )

    private fun parseSkills(obj: JSONObject): ConsoleSkillsPage? {
        val closeObj = obj.optJSONObject("close") ?: return null
        return ConsoleSkillsPage(
            title = obj.optString("title"),
            theme = obj.optString("theme", "system"),
            close = parseSkillsAction(closeObj),
            refresh = obj.optJSONObject("refresh")?.let(::parseSkillsAction),
            tabs = obj.optJSONArray("tabs").mapObjects(::parseSkillsAction),
            detail = obj.optBoolean("detail", false),
        )
    }

    private fun JSONObject.optStringOrNull(key: String): String? =
        if (!has(key) || isNull(key)) null else optString(key).takeIf { it.isNotEmpty() }

    private fun JSONArray?.toStringList(): List<String> {
        if (this == null) return emptyList()
        return buildList(length()) {
            for (i in 0 until length()) {
                if (!isNull(i)) add(optString(i))
            }
        }
    }

    private fun <T> JSONArray?.mapObjects(transform: (JSONObject) -> T): List<T> {
        if (this == null) return emptyList()
        return buildList(length()) {
            for (i in 0 until length()) {
                val item = optJSONObject(i) ?: continue
                runCatching { transform(item) }.getOrNull()?.let(::add)
            }
        }
    }
}
