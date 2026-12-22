package com.moonbit.openseek

import org.json.JSONObject

internal sealed class HistoryAction(val wire: String) {
    data object Pin : HistoryAction("pin")
    data object Unpin : HistoryAction("unpin")
    data class Rename(val title: String) : HistoryAction("rename")
    data object Archive : HistoryAction("archive")
    data object Delete : HistoryAction("delete")
    data object Undo : HistoryAction("undo")
}

internal sealed interface WorkspaceAction {
    data object NewConversation : WorkspaceAction
    data class OpenConversation(val session: String) : WorkspaceAction
    data object ShowMore : WorkspaceAction
}

internal enum class ControlDomain(val wire: String) {
    CHAT_HEADER("chatHeader"), SKILLS("skills"), SKILLS_CONTENT("skillsContent"),
    SETTINGS_NAVIGATION("settingsNavigation"), SETTINGS_GENERAL("settingsGeneral"),
    SETTINGS_APPEARANCE("settingsAppearance"), SETTINGS_ENGINE("settingsEngine"), SETTINGS_DATA("settingsData"),
    SETTINGS_DEVICES("settingsDevices"), SETTINGS_MCP("settingsMCP"), TRANSFERS("transfers"),
    SCHEDULES("schedules"), API_SETUP("apiSetup"), DEVICE_DIALOGS("deviceDialogs"), PROJECT_PICKER("projectPicker"),
    QUESTIONS("questions"), NOTIFICATIONS("notifications"), CONTEXT_MENU("contextMenu"), RECOVERY("recovery"),
    CHAT_BANNER("chatBanner"), OVERVIEW("overview"), WORKSPACE_PANEL("workspacePanel"), INLINE_SURFACES("inlineSurfaces"),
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

        private fun RecentChatId.commandData() = JSONObject().put("account", account).put("session", session)

        fun open(id: RecentChatId) = MobileCommand("cloudHistory", "open", id.commandData())

        fun history(id: RecentChatId, action: HistoryAction) = MobileCommand(
            "cloudHistory", action.wire, id.commandData().apply {
                if (action is HistoryAction.Rename) put("title", action.title)
            },
        )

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

        fun control(domain: ControlDomain, token: String, id: String, value: String? = null) =
            MobileCommand(domain.wire, id, JSONObject().put("token", token).apply {
                if (value != null) put("value", value)
            })

        fun exportSaveResult(requestId: String, outcome: ExportSaveOutcome): MobileCommand {
            val data = JSONObject().put("requestId", requestId)
            when (outcome) {
                is ExportSaveOutcome.Saved -> {
                    data.put("status", "saved")
                    if (!outcome.displayName.isNullOrBlank()) data.put("displayName", outcome.displayName)
                }
                ExportSaveOutcome.Cancelled -> data.put("status", "cancelled")
                is ExportSaveOutcome.Failed -> data.put("status", "failed").put("reason", outcome.reason)
            }
            return MobileCommand("exportSave", "saveResult", data)
        }

        fun inlineQuote(text: String) = MobileCommand("inlineSurfaces", "quote", JSONObject().put("text", text))

        fun jumpToLatest(token: String) = MobileCommand("transcript", "jumpToLatest", JSONObject().put("token", token))
    }
}
