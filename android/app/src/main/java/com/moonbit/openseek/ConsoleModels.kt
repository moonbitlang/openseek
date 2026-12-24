package com.moonbit.openseek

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
    val worktree: String? = null,
)

internal data class RecentChatId(val account: String, val session: String) : java.io.Serializable

internal data class RecentChat(
    val id: RecentChatId,
    val title: String,
    val current: Boolean,
    val projectId: String? = null,
    val projectName: String? = null,
    val independent: Boolean = false,
    val pinned: Boolean = false,
    val editable: Boolean = false,
    val removable: Boolean = false,
    val worktree: String? = null,
) {
    val displayTitle: String get() = worktree?.let { "$title · $it" } ?: title
}

internal data class HistoryLabels(
    val pin: String, val unpin: String, val rename: String, val archive: String, val delete: String,
    val cancel: String, val save: String, val deleteTitle: String, val deleteBody: String,
    val archived: String, val undo: String,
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
    val tools: List<CatalogTool>,
    val remote: CatalogRemote,
    val canRetry: Boolean,
    val inWorkspace: Boolean,
    val notice: String,
    val account: String,
    val avatar: String?,
    val owner: MobileAccount,
)

internal data class SettingsControl(
    val id: String,
    val label: String,
    val kind: String = "button",
    val disabled: Boolean = false,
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
    val statuses: List<SettingsStatus> = emptyList(),
    val controls: List<SettingsControl>,
)

internal data class ConsoleSettings(
    val title: String,
    val close: String,
    val overview: Boolean,
    val hosted: Boolean,
    val identity: AccountIdentity,
    val sections: List<SettingsControl>,
    val actions: List<SettingsControl>,
    val rows: List<SettingsRow>,
    val alerts: List<String>,
    val heading: String? = null,
) {
    val showsWebContent: Boolean get() = hosted && !overview
}

internal data class SkillsAction(
    val id: String,
    val label: String,
    val disabled: Boolean,
    val selected: Boolean,
)

internal data class ConsoleSkillsPage(
    val title: String,
    val close: SkillsAction,
    val refresh: SkillsAction?,
    val tabs: List<SkillsAction>,
    val detail: Boolean,
)

internal sealed interface ConsolePanel {
    data class Settings(
        val page: ConsoleSettings, val navigationToken: String,
        val formDomain: ControlDomain?, val formToken: String?,
    ) : ConsolePanel
    data class Skills(val page: ConsoleSkillsPage, val token: String) : ConsolePanel
}

internal sealed interface ConsoleBridgeEvent {
    data class Loading(val href: String, val inline: Boolean) : ConsoleBridgeEvent
    data class Ready(val href: String, val chat: Boolean, val unavailable: String?) : ConsoleBridgeEvent
    data class Login(val visible: Boolean) : ConsoleBridgeEvent
    data class ShellConnected(val domains: Set<String>) : ConsoleBridgeEvent
    data class ShellState(val domain: String, val data: JSONObject?) : ConsoleBridgeEvent
    data class ShellEvent(val domain: String, val data: JSONObject) : ConsoleBridgeEvent
}
