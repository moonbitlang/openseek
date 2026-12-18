package com.moonbit.openseek

import java.nio.charset.CharacterCodingException
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class MobileFormTest {
    private fun decode(items: String) = FormPage.decode(JSONObject("""{"token":"a","items":[$items]}"""))

    @Test fun decodesOrderedItemsAndNestedControls() {
        val close = """{"kind":"button","id":"close","label":"Close","enabled":true}"""
        val delete = """{"kind":"destructive","id":"delete","label":"Delete","enabled":false}"""
        val page = requireNotNull(decode("""
            {"kind":"navigation","title":"Tools","close":$close},
            {"kind":"section","title":"Export","future":true},
            {"kind":"text","title":"Ready","detail":"Here","error":false},
            {"kind":"notice","title":"Failed","error":true},
            {"kind":"button","id":"remove","title":"Remove","detail":"","enabled":true,"danger":true},
            {"kind":"toggle","id":"shared","title":"Share","detail":"Info","enabled":false,"on":true},
            {"kind":"field","id":"secret","title":"Key","detail":"","input":"password","enabled":true,"hasValue":true},
            {"kind":"picker","id":"owner","title":"Owner","detail":"","enabled":true,
             "options":[{"id":"owner:","label":"All","selected":true}]},
            {"kind":"link","title":"Authorize","url":"https://example.org"},
            {"kind":"file","id":"file","title":"Open","enabled":true,"maxBytes":99,"tooLarge":"Too large"},
            {"kind":"share","title":"Link","copy":"Copy","value":"https://example.org/s","copied":"Copied"},
            {"kind":"archive","title":"Archive","archive":{
                "summary":["One"],"empty":null,"filter":{"id":"q","label":"Search","value":"x"},
                "groups":[{"id":"0","title":"Cloud","rows":[
                    {"id":"1","title":"Chat","badge":null,"open":null,"actions":[$delete]}]}],
                "confirmation":{"title":"Delete?","message":"Really?","cancel":$close,"confirm":$delete}}},
            {"kind":"document","title":"Guide","detail":"Body","copy":"Copy","value":"Source"}
        """))
        val cancel = FormControl("close", "Close", true, false)
        val confirm = FormControl("delete", "Delete", false, true)
        val archive = ArchiveSection(
            listOf("One"), null, ArchiveFilter("q", "Search", "x"),
            listOf(ArchiveGroup("0", "Cloud", listOf(ArchiveRow("1", "Chat", null, null, listOf(confirm))))),
            ArchiveConfirmation("Delete?", "Really?", cancel, confirm),
        )
        assertEquals("a", page.token)
        assertEquals(FormItem.Navigation("Tools", cancel), page.navigation)
        assertEquals(listOf(FormItem.Notice("Failed", true)), page.notices)
        assertEquals(listOf(
            page.navigation,
            FormItem.Section("Export"),
            FormItem.Text("Ready", "Here", false),
            page.notices.single(),
            FormItem.Button("remove", "Remove", "", true, true),
            FormItem.Toggle("shared", "Share", "Info", false, true),
            FormItem.Field("secret", "Key", "", FormFieldInput.PASSWORD, true, null, true),
            FormItem.Picker("owner", "Owner", "", true, listOf(FormOption("owner:", "All", true))),
            FormItem.Link("Authorize", "https://example.org"),
            FormItem.FileImport("file", "Open", true, 99, "Too large"),
            FormItem.Share("Link", "Copy", "https://example.org/s", "Copied"),
            FormItem.Archive("Archive", archive),
            FormItem.Document("Guide", "Body", "Copy", "Source"),
        ), page.items)
    }

    @Test fun fieldsDerivePresenceFromTextButNeverImportPasswordText() {
        for (input in FormFieldInput.entries) {
            val field = """"kind":"field","id":"f","title":"F","input":"${input.name.lowercase()}","enabled":true"""
            val item = decode("""{$field,"value":"draft","hasValue":false}""")!!.items.single() as FormItem.Field
            assertEquals(input, item.input)
            if (input == FormFieldInput.PASSWORD) {
                assertNull(item.value)
                assertFalse(item.hasValue)
                assertNull(decode("""{$field,"value":"draft"}"""))
            } else {
                assertEquals("draft", item.value)
                assertTrue(item.hasValue)
                assertFalse((decode("""{$field,"value":""}""")!!.items.single() as FormItem.Field).hasValue)
            }
        }
    }

    @Test fun malformedItemsRejectTheWholePage() {
        assertNull(FormPage.decode(null))
        assertNull(decode(""))
        val section = """{"kind":"section","title":"Group"}"""
        for (bad in listOf(
            """{"kind":"other","title":"Other"}""",
            """{"kind":"navigation","title":"Page","close":{"id":"x","label":"X","enabled":true,"kind":"link"}}""",
            """{"kind":"field","id":"f","title":"F","input":"date","enabled":true,"value":""}""",
            """{"kind":"button","title":"Save","id":"","enabled":true}""",
            """{"kind":"button","title":"Save","id":"save","enabled":"true"}""",
            """{"kind":"picker","id":"p","title":"P","enabled":true,"options":[{"label":"A","selected":true}]}""",
            """{"kind":"file","id":"file","title":"Open","enabled":true,"maxBytes":"99","tooLarge":"Large"}""",
        )) assertNull(decode("$section,$bad"))
    }

    @Test fun fileReaderCountsBytesAndStopsAtTheFirstExcessByte() {
        val text = "[\"你好\"]"
        val bytes = text.toByteArray()
        assertEquals(text, runBlocking { FormJsonReader.read(bytes.inputStream(), bytes.size) })
        val limit = DEFAULT_BUFFER_SIZE + 2
        val input = ByteArray(limit + 10).inputStream()
        assertThrows(FormJsonReader.TooLarge::class.java) {
            runBlocking { FormJsonReader.read(input, limit) }
        }
        assertEquals(9, input.available())
    }

    @Test fun fileReaderRejectsTruncatedUtf8RatherThanInsertingReplacementCharacters() {
        val truncated = byteArrayOf(0xe4.toByte(), 0xbd.toByte())
        assertThrows(CharacterCodingException::class.java) {
            runBlocking { FormJsonReader.read(truncated.inputStream(), truncated.size) }
        }
    }

    private class Sender {
        var token: String? = "a"
        val sent = mutableListOf<Triple<String, String, String?>>()
        val callbacks = ArrayDeque<(Boolean) -> Unit>()
        var failures = 0
        val queue = FormCommandQueue(
            currentToken = { token },
            send = { token, id, value, done ->
                sent += Triple(token, id, value)
                callbacks.addLast(done)
            },
            onEditFailure = { failures++ },
        )

        fun finish(success: Boolean = true) = callbacks.removeFirst()(success)
    }

    @Test fun saveWaitsForCoalescedEditsAndUsesEachNewToken() = with(Sender()) {
        queue.edit("query", "a")
        queue.edit("query", "ab")
        queue.edit("query", "abc")
        queue.edit("other", "x")
        queue.edit("query", "")
        queue.perform("save")
        queue.perform("save")
        assertEquals(listOf(Triple("a", "query", "a")), sent)
        for (next in listOf("b", "c", "d", "e")) {
            token = next
            assertEquals(1, callbacks.size)
            finish()
        }
        queue.perform("save")
        queue.perform("other")
        finish()
        assertEquals(listOf(
            Triple("a", "query", "a"), Triple("b", "query", "abc"), Triple("c", "other", "x"),
            Triple("d", "query", ""), Triple("e", "save", null),
        ), sent)
    }

    @Test fun failuresDropPendingCommandsWithoutReplayingThem() = with(Sender()) {
        queue.edit("name", "n")
        queue.edit("name", "next")
        queue.perform("save")
        finish(false)
        assertEquals(1, failures)
        queue.perform("reload")
        queue.edit("name", "ignored")
        finish(false)
        queue.edit("name", "fresh")
        assertEquals(1, failures)
        assertEquals(listOf("name", "reload", "name"), sent.map { it.second })
        assertEquals("fresh", sent.last().third)
    }

    @Test fun resetInvalidatesOldCallbacksEvenWithANewEditInFlight() = with(Sender()) {
        queue.edit("query", "old")
        queue.perform("oldAction")
        queue.reset()
        queue.edit("query", "new")
        queue.perform("save")
        finish(false)
        assertEquals(0, failures)
        assertEquals(2, sent.size)
        finish()
        assertEquals("save", sent.last().second)
    }

    @Test fun cancellationPreservesEditsAndMissingTokenRetiresRemainingWork() = with(Sender()) {
        queue.edit("first", "1")
        queue.perform("cancelled")
        queue.edit("second", "2")
        queue.cancelPendingActions()
        finish()
        queue.edit("third", "3")
        queue.perform("save")
        token = null
        finish()
        token = "new"
        queue.perform("close")
        assertEquals(listOf("first", "second", "close"), sent.map { it.second })
    }
}
