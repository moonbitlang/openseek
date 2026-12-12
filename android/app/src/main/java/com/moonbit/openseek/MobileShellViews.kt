package com.moonbit.openseek

import org.json.JSONObject

internal data class MobileAccount(val id: String, val scope: String) {
    fun commandData() = JSONObject().put("account", id).put("scope", scope)

    companion object {
        fun decode(data: JSONObject?, idKey: String = "id"): MobileAccount? = runCatching {
            val obj = requireNotNull(data)
            MobileAccount(obj.id(idKey), obj.id("scope"))
        }.getOrNull()
    }
}

internal object MobileShellViews {
    data class Appearance(val mode: String, val canvas: List<Int>)

    fun appearance(data: JSONObject?): Appearance? {
        val mode = data?.opt("mode") as? String ?: return null
        if (mode !in setOf("system", "light", "dark")) return null
        val rgb = data.optJSONArray("canvas") ?: return null
        if (rgb.length() != 3) return null
        return Appearance(mode, List(3) { i -> (rgb.opt(i) as? Int)?.takeIf { it in 0..255 } ?: return null })
    }

    val emptyRemote = CatalogRemote(emptyList(), emptyList(), false, null, canRefresh = false)

    fun sidebar(data: JSONObject?): ConsoleCatalog? = runCatching {
        val obj = requireNotNull(data)
        val identity = obj.getJSONObject("identity")
        val actions = obj.objects("actions") { CatalogTool(it.id(), it.text("title"), true) }
        require(actions.distinctBy { it.id }.size == actions.size)
        ConsoleCatalog(
            chats = emptyList(), tools = actions, remote = emptyRemote,
            canCreate = actions.any { it.id == "newCloud" }, canImport = actions.any { it.id == "importCloud" },
            canRetry = actions.any { it.id == "retry" }, inWorkspace = false, notice = obj.nullableText("notice").orEmpty(),
            account = identity.text("login"), avatar = identity.nullableText("avatar"), owner = requireNotNull(MobileAccount.decode(obj, "account")),
        )
    }.getOrNull()

    data class Workspaces(val owner: MobileAccount, val remote: CatalogRemote, val inWorkspace: Boolean)

    fun workspaces(data: JSONObject?): Workspaces? = runCatching {
        val obj = requireNotNull(data)
        val owner = requireNotNull(MobileAccount.decode(obj, "account"))
        val devices = obj.objects("devices") { row ->
            val notice = row.optionalObject("projectNotice")?.let {
                val kind = when (it.text("kind")) {
                    "incompatible" -> ProjectNotice.Kind.INCOMPATIBLE
                    "loading" -> ProjectNotice.Kind.LOADING
                    "failed" -> ProjectNotice.Kind.FAILED
                    else -> error("Unknown device notice")
                }
                ProjectNotice(kind, it.text("text"))
            }
            CatalogDevice(row.id(), row.text("name"), row.nullableText("hostname"), row.bool("online"), notice)
        }
        val projects = obj.objects("projects") { row ->
            val id = row.getJSONObject("id")
            require(id.id("account") == owner.id)
            val channel = id.id("channel")
            val actions = row.actionIds()
            val chats = row.objects("chats") { chat ->
                CatalogChat(chat.id("session"), chat.text("title"), chat.bool("current"), channel, "openConversation" in chat.actionIds())
            }
            require(chats.distinctBy { it.id }.size == chats.size)
            CatalogProject(id.text("root"), row.text("title"), channel, row.bool("current"),
                "newConversation" in actions, "showMore" in actions, chats, owner)
        }
        require(devices.distinctBy { it.id }.size == devices.size)
        require(projects.distinctBy { it.channel to it.id }.size == projects.size)
        Workspaces(owner, CatalogRemote(devices, projects, obj.bool("loading"), obj.nullableText("error"),
            "refreshDevices" in obj.actionIds()), obj.bool("inWorkspace"))
    }.getOrNull()
}

internal fun JSONObject.text(key: String) = get(key) as String
internal fun JSONObject.id(key: String = "id") = text(key).also { require(it.isNotEmpty()) }
internal fun JSONObject.bool(key: String) = get(key) as Boolean
private fun JSONObject.actionIds(): Set<String> {
    val array = getJSONArray("actions")
    return buildSet {
        for (index in 0 until array.length()) add(array.get(index) as String)
    }
}
internal fun JSONObject.nullableText(key: String): String? = when (val value = get(key)) {
    JSONObject.NULL -> null
    else -> value as String
}
internal fun JSONObject.optionalObject(key: String): JSONObject? = when (val value = get(key)) {
    JSONObject.NULL -> null
    else -> value as JSONObject
}
internal fun <T> JSONObject.objects(key: String, transform: (JSONObject) -> T): List<T> {
    val array = getJSONArray(key)
    return List(array.length()) { transform(array.getJSONObject(it)) }
}
