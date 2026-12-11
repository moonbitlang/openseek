package com.moonbit.openseek

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class MobileShellSessionTest {
    private val fixture = javaClass.getResourceAsStream("/protocol.json")!!.bufferedReader().use {
        JSONObject(it.readText())
    }
    private fun sample(name: String) = fixture.getJSONObject(name).toString()

    @Test fun negotiatedDocumentOwnsItsDomainsAndItsCommandResults() {
        val checks = mutableListOf<(Boolean) -> Unit>()
        val sent = mutableListOf<JSONObject>()
        val events = mutableListOf<ConsoleBridgeEvent>()
        val shell = MobileShellSession({ _, check -> checks.add(check) }, { msg, reply ->
            sent.add(msg)
            reply(true)
        }, events::add)
        shell.receive(sample("hello"))
        shell.receive(sample("account"))
        shell.receive(sample("history"))
        assertTrue(events.isEmpty())
        checks.single()(true)
        assertEquals(listOf("account", "cloudHistory"), events.filterIsInstance<ConsoleBridgeEvent.ShellState>().map { it.domain })
        val open = fixture.getJSONObject("open")
        val outcomes = mutableListOf<Boolean>()
        shell.command(open.getString("domain"), open.getString("action"), open.getJSONObject("data"), outcomes::add)
        val request = sent.single()
        assertEquals(open.getString("documentId"), request.getString("documentId"))
        assertEquals(open.getJSONObject("data").toString(), request.getJSONObject("data").toString())
        fun reply(name: String) = JSONObject(sample(name)).put("requestId", request.getString("requestId"))
        shell.receive(reply("completed").put("domain", "page").toString())
        shell.receive(reply("accepted").toString())
        assertTrue(outcomes.isEmpty())
        shell.receive(reply("completed").toString())
        shell.receive(reply("rejected").toString())
        assertEquals(listOf(true), outcomes)

        shell.command("cloudHistory", "open", open.getJSONObject("data"), outcomes::add)
        shell.receive(sample("crashed"))
        assertTrue(shell.crashed)
        val last = events.size
        shell.receive(sample("hello"))
        shell.receive(sample("page"))
        assertEquals(last, events.size)
        assertEquals(listOf(true, false), outcomes)

        shell.replaceDocument()
        shell.receive(sample("hello"))
        shell.replaceDocument()
        checks.last()(true)
        shell.receive(sample("history"))
        assertFalse(shell.owns("cloudHistory"))
        assertEquals(last, events.size)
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

    private fun firstAccountChanged() = fixture.getJSONObject("history").getJSONObject("data")
        .toString().replace("account-a", "account-b")
}
