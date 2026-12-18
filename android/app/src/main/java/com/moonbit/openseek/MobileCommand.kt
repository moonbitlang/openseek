package com.moonbit.openseek

import org.json.JSONObject

internal sealed interface WorkspaceAction {
    data object NewConversation : WorkspaceAction
    data class OpenConversation(val session: String) : WorkspaceAction
    data object ShowMore : WorkspaceAction
}

internal enum class ControlDomain(val wire: String) {
    CHAT_HEADER("chatHeader"), SKILLS("skills"), SETTINGS_NAVIGATION("settingsNavigation"),
    SETTINGS_DEVICES("settingsDevices"), SETTINGS_MCP("settingsMCP")
}

internal class MobileCommand private constructor(
    val domain: String,
    private val action: String,
    private val data: JSONObject,
) {
    fun encode(documentId: String, requestId: String): JSONObject =
        JSONObject().put("version", 2).put("documentId", documentId).put("type", "command")
            .put("domain", domain).put("action", action).put("data", data).put("requestId", requestId)

    companion object {
        private fun MobileAccount.commandData() = JSONObject().put("account", id).put("scope", scope)

        fun open(id: RecentChatId) = MobileCommand("cloudHistory", "open",
            JSONObject().put("account", id.account).put("session", id.session))

        fun sidebar(owner: MobileAccount, id: String, repository: String? = null) =
            MobileCommand(
                "sidebar",
                id,
                owner.commandData().apply {
                    if (!repository.isNullOrEmpty()) put("repository", repository)
                },
            )

        fun refreshDevices(owner: MobileAccount) = MobileCommand("workspaces", "refreshDevices", owner.commandData())

        fun workspace(project: CatalogProject, action: WorkspaceAction): MobileCommand? {
            val owner = project.owner ?: return null
            val data = owner.commandData().put("channel", project.channel).put("root", project.id)
            return when (action) {
                WorkspaceAction.NewConversation -> MobileCommand("workspaces", "newConversation", data)
                is WorkspaceAction.OpenConversation -> MobileCommand("workspaces", "openConversation", data.put("session", action.session))
                WorkspaceAction.ShowMore -> MobileCommand("workspaces", "showMore", data)
            }
        }

        fun composer(action: String, data: JSONObject) = MobileCommand("composer", action, data)

        fun control(domain: ControlDomain, token: String, id: String) =
            MobileCommand(domain.wire, id, JSONObject().put("token", token))

        fun jumpToLatest(token: String) = MobileCommand("transcript", "jumpToLatest", JSONObject().put("token", token))
    }
}
