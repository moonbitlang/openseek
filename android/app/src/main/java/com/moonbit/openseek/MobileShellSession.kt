package com.moonbit.openseek

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

internal data class MobileShellPage(val href: String, val state: String, val inline: Boolean, val reason: String?) {
    companion object {
        fun decode(data: JSONObject?): MobileShellPage? = runCatching {
            val obj = requireNotNull(data)
            val href = obj.get("href") as String
            require(ConsoleOrigin.contains(href))
            val state = obj.get("state") as String
            require(state in setOf("loading", "ready", "chat", "signIn", "unavailable", "crashed"))
            val inline = state == "loading" && obj.get("inline") as Boolean
            val reason = if (state == "unavailable") obj.get("reason") as String else null
            MobileShellPage(href, state, inline, reason)
        }.getOrNull()
    }
}

internal data class AccountHistory(
    val account: String?, val chats: List<RecentChat>, val labels: HistoryLabels?, val undo: RecentChatId?,
) {
    companion object {
        fun decode(data: JSONObject?): AccountHistory? = runCatching {
            val obj = requireNotNull(data)
            val account = when (val value = obj.get("account")) {
                JSONObject.NULL -> null
                else -> (value as String).also { require(it.isNotEmpty()) }
            }
            fun chatId(id: JSONObject): RecentChatId {
                val owner = id.get("account") as String
                val session = id.get("session") as String
                require(owner == account && session.isNotEmpty())
                return RecentChatId(owner, session)
            }
            val labels = obj.optJSONObject("labels")?.run {
                HistoryLabels(
                    get("pin") as String, get("unpin") as String, get("rename") as String,
                    get("archive") as String, get("delete") as String, get("cancel") as String,
                    get("save") as String, get("deleteTitle") as String, get("deleteBody") as String,
                    get("archived") as String, get("undo") as String,
                )
            }
            val chats = obj.getJSONArray("chats")
            val rows = List(chats.length()) { index ->
                val row = chats.getJSONObject(index)
                val title = row.get("title") as String
                RecentChat(
                    chatId(row.getJSONObject("id")),
                    title,
                    row.get("current") as Boolean,
                    displayTitle = row.opt("displayTitle") as? String ?: title,
                    projectId = row.opt("projectId") as? String,
                    projectName = row.opt("projectName") as? String,
                    independent = row.opt("independent") == true,
                    pinned = row.opt("pinned") == true,
                    editable = row.opt("editable") == true,
                    removable = row.opt("removable") == true,
                )
            }
            require(rows.map { it.id }.distinct().size == rows.size)
            AccountHistory(account, rows, labels, obj.optJSONObject("undo")?.let(::chatId))
        }.getOrNull()
    }
}

/** Account and history are independent snapshots. The drawer only sees matching rows. */
internal class MobileAccountHistory {
    var account: String? = null
        private set
    var current: AccountHistory? = null
        private set
    val chats get() = current?.chats.orEmpty()
    private var waiting: AccountHistory? = null

    fun identify(id: String?) {
        if (id != account || id == null) {
            current = waiting?.takeIf { id != null && it.account == id }
            waiting = null
        }
        account = id
    }

    fun present(snapshot: AccountHistory?) {
        when {
            snapshot?.account == null -> {
                current = null
                waiting = null
            }
            snapshot.account == account -> current = snapshot
            else -> waiting = snapshot
        }
    }
}

/** All callbacks run on the WebView UI thread. Keep each hello and its state
 * together until the committed document's JS dispatcher confirms its ID. */
internal class MobileShellSession(
    private val verifyDocument: (String, (Boolean) -> Unit) -> Unit,
    private val send: (JSONObject, (Boolean) -> Unit) -> Unit,
    private val update: (ConsoleBridgeEvent) -> Unit,
    private val scheduleTimeout: (Runnable) -> Runnable,
    private val offeredCapabilities: Set<String> = CAPABILITIES,
) {
    private data class Candidate(val domains: Set<String>, val queued: MutableList<JSONObject> = mutableListOf())
    private class Request(val domain: String, val cancelTimeout: Runnable, val done: (Boolean) -> Unit) {
        fun finish(success: Boolean) {
            cancelTimeout.run()
            done(success)
        }
    }
    private val candidates = mutableMapOf<String, Candidate>()
    private val requests = mutableMapOf<String, Request>()
    private var committed = false
    private var document: String? = null
    val documentId: String? get() = document
    private var domains: Set<String> = emptySet()
    private var account: MobileAccount? = null
    var crashed = false
        private set

    fun owns(domain: String) = domain in domains

    fun navigationStarted() {
        committed = false
        document = null
        domains = emptySet()
        candidates.clear()
        crashed = false
        account = null
        cancelRequests()
    }

    fun documentCommitted() {
        if (committed) return
        committed = true
        for ((id, candidate) in candidates.toMap()) verifyCandidate(id, candidate)
    }

    private fun verifyCandidate(id: String, candidate: Candidate) {
        verifyDocument(id) { current ->
            if (candidates[id] !== candidate) return@verifyDocument
            candidates.remove(id)
            if (!current || document != null) return@verifyDocument
            document = id
            domains = candidate.domains
            candidates.clear()
            update(ConsoleBridgeEvent.ShellConnected(domains))
            candidate.queued.forEach(::apply)
        }
    }

    private fun cancelRequests() {
        val retired = requests.values.toList()
        requests.clear()
        retired.forEach { it.finish(false) }
    }

    fun receive(raw: String) {
        val message = runCatching { JSONObject(raw) }.getOrNull() ?: return
        if (message.opt("version") != 2 || crashed) return
        val id = (message.opt("documentId") as? String)?.takeIf { it.isNotEmpty() } ?: return
        if (message.opt("type") == "hello") {
            if (document != null || id in candidates || !ConsoleOrigin.isShellDocument(message.opt("href") as? String)) return
            val offered = message.optJSONArray("capabilities") ?: return
            val supported = buildSet {
                for (index in 0 until offered.length()) {
                    val name = offered.opt(index) as? String ?: return
                    if (name !in offeredCapabilities || !add(name)) return
                }
            }
            if (supported.isEmpty()) return
            val candidate = Candidate(supported)
            candidates[id] = candidate
            if (committed) verifyCandidate(id, candidate)
        } else if (id == document) {
            apply(message)
        } else {
            candidates[id]?.queued?.add(message)
        }
    }

    private fun apply(message: JSONObject) {
        val domain = message.opt("domain") as? String ?: return
        if (!owns(domain) || crashed) return
        when (message.opt("type")) {
            "state" -> {
                val data = message.optJSONObject("data")
                if (domain == "account") {
                    val next = MobileAccount.decode(data)
                    if (account != next) cancelRequests()
                    account = next
                }
                if (domain == "page" && MobileShellPage.decode(data)?.state == "crashed") {
                    crashed = true
                    cancelRequests()
                }
                update(ConsoleBridgeEvent.ShellState(domain, data))
            }
            "event" -> message.optJSONObject("data")?.let { update(ConsoleBridgeEvent.ShellEvent(domain, it)) }
            "result" -> {
                val id = message.opt("requestId") as? String ?: return
                if (requests[id]?.domain != domain) return
                when (message.opt("status")) {
                    "completed" -> requests.remove(id)?.finish(true)
                    "failed", "rejected" -> requests.remove(id)?.finish(false)
                    "accepted" -> Unit
                }
            }
        }
    }

    fun command(input: MobileCommand, done: ((Boolean) -> Unit)? = null) {
        val domain = input.domain
        val current = document
        if (current == null || crashed || !owns(domain)) {
            done?.invoke(false)
            return
        }
        val id = UUID.randomUUID().toString()
        // Missing results leave the outcome unknown. Expire the waiter without replaying the command.
        if (done != null) {
            val cancel = scheduleTimeout(Runnable { requests.remove(id)?.finish(false) })
            requests[id] = Request(domain, cancel, done)
        }
        send(input.encode(current, id)) { admitted ->
            if (!admitted) requests.remove(id)?.finish(false)
        }
    }

    companion object {
        val CAPABILITIES = setOf(
            "appearance", "page", "account", "cloudHistory", "sidebar", "workspaces", "presentation",
            "skills", "skillsContent", "schedules", "transfers", "apiSetup", "deviceDialogs", "projectPicker",
            "settingsNavigation", "settingsGeneral", "settingsData", "settingsEngine", "settingsAppearance",
            "settingsDevices", "settingsMCP", "chatHeader", "transcript", "composer", "composerControls",
            "questions", "notifications", "contextMenu", "recovery", "exportSave", "chatBanner", "overview",
            "workspacePanel", "inlineSurfaces", "transcriptOnly",
        )

        fun capabilities(downloadsSupported: Boolean): Set<String> =
            if (downloadsSupported) CAPABILITIES else CAPABILITIES - "exportSave"

        fun descriptor(downloadsSupported: Boolean = true): String {
            val host = JSONObject().put("version", 2).put("capabilities", JSONArray(capabilities(downloadsSupported)))
            return "if (window === window.top && (/^\\/(cloud(?:\\/|$)|device\\/)/.test(location.pathname) || " +
                "location.pathname === '/console/android/index.html')) window.seekMoonMobileShellHost = $host;"
        }
    }
}
