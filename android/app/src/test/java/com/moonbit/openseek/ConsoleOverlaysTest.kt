package com.moonbit.openseek

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConsoleOverlaysTest {
    private val fixture = javaClass.getResourceAsStream("/protocol.json")!!.bufferedReader().use {
        JSONObject(it.readText())
    }

    private fun data(name: String) = fixture.getJSONObject(name).getJSONObject("data")
    private fun question() = requireNotNull(QuestionPanel.decode(data("questions")))
    private fun menu() = requireNotNull(ContextMenuPanel.decode(data("contextMenu")))

    private class Questions {
        val sent = mutableListOf<Triple<String, String, String?>>()
        val replies = ArrayDeque<(Boolean) -> Unit>()
        val session = QuestionSession { token, id, value, done ->
            sent += Triple(token, id, value)
            replies.addLast(done)
        }
    }

    @Test fun questionDecodesStepControlsAndEmptyItems() {
        val panel = question()
        assertEquals("questions-1", panel.token)
        assertEquals("q-1", panel.request)
        val step = requireNotNull(panel.step)
        assertEquals("Which scope?", step.title)
        assertEquals(0, step.index)
        assertEquals(2, step.count)
        assertEquals(QuestionChoice(FormControl("option:0", "Just this chat", true, false), false, ""),
            step.choices.single())
        assertTrue(step.enabled)
        assertNull(step.error)
        assertFalse(step.back.enabled)
        assertTrue(step.forward.enabled)
        assertEquals("skip", step.skip.id)
        assertFalse(step.primary.enabled)
        data("questions").getJSONArray("items").remove(0)
        assertEquals(panel.copy(step = null), QuestionPanel.decode(data("questions")))
    }

    @Test fun sameRequestPreservesSheetAndDraftAndDrainsWithTheLatestToken() = with(Questions()) {
        val panel = question()
        session.update(panel)
        assertFalse(session.sheetOpen)
        session.openSheet()
        session.editAnswer("a")
        session.editAnswer("ab")
        val echo = panel.copy(token = "rotated", step = panel.step!!.copy(answer = "a"))
        session.update(echo)
        replies.removeFirst()(true)
        assertTrue(session.sheetOpen)
        assertEquals("ab", session.draftAnswer)
        assertEquals(listOf(Triple(panel.token, "answer", "a"), Triple("rotated", "answer", "ab")), sent)
        replies.removeFirst()(false)
        assertEquals(1, session.editFailureCount)
        assertEquals("a", session.draftAnswer)
    }

    @Test fun stepChangeUsesThatStepsAnswerAndKeepsTheSheetOpen() = with(Questions()) {
        val panel = question()
        session.update(panel)
        session.openSheet()
        session.editAnswer("first")
        session.update(panel.copy(token = "next", step = panel.step!!.copy(index = 1, answer = "second")))
        assertEquals("second", session.draftAnswer)
        assertTrue(session.sheetOpen)
    }

    @Test fun replacementAndRemovalRetireQueuedWorkWithoutTakingFocus() = with(Questions()) {
        val panel = question()
        session.update(panel)
        session.openSheet()
        session.editAnswer("old")
        session.perform("primary")
        session.update(panel.copy(request = "q-2", token = "new", step = panel.step!!.copy(answer = "saved")))
        assertFalse(session.sheetOpen)
        assertEquals("saved", session.draftAnswer)
        session.editAnswer("fresh")
        assertEquals(Triple("new", "answer", "fresh"), sent.last())
        replies.removeFirst()(true)
        assertEquals(2, sent.size)
        session.openSheet()
        session.perform("primary")
        session.update(null)
        replies.removeFirst()(true)
        assertNull(session.panel)
        assertFalse(session.sheetOpen)
        assertEquals("", session.draftAnswer)
        assertEquals(2, sent.size)
    }

    @Test fun collapseOnlyCancelsQueuedActionsAndNeverSkips() = with(Questions()) {
        session.update(question())
        session.openSheet()
        session.editAnswer("a")
        session.editAnswer("ab")
        session.perform("primary")
        session.collapseSheet()
        replies.removeFirst()(true)
        replies.removeFirst()(true)
        assertFalse(session.sheetOpen)
        assertEquals("ab", session.draftAnswer)
        assertEquals(listOf("answer", "answer"), sent.map { it.second })
        session.openSheet()
        session.collapseSheet()
        assertEquals(2, sent.size)
    }

    @Test fun toastAndCornerFollowTheWire() {
        val data = data("notifications")
        for ((wire, expected) in mapOf(
            "top-left" to NotificationCorner.TOP_LEFT, "top-right" to NotificationCorner.TOP_RIGHT,
            "bottom-left" to NotificationCorner.BOTTOM_LEFT, "bottom-right" to NotificationCorner.BOTTOM_RIGHT,
        )) {
            val panel = requireNotNull(NotificationsPanel.decode(data.put("corner", wire)))
            assertEquals(expected, panel.corner)
            assertEquals("notifications-1", panel.token)
            assertEquals(NotificationItem.Toast("toast:0", "Engine failed to start",
                FormControl("toast:0", "Dismiss", true, false)), panel.items.single())
        }
        assertNull(NotificationsPanel.decode(data.put("corner", "center")))
    }

    @Test fun pendingAndDismissibleCheckoutKeepTheirOwnControlsAlongsideToasts() {
        val data = data("notifications")
        val items = data.getJSONArray("items")
        val checkout = JSONObject("""{"id":"checkout","message":"Checkout","dismiss":null,"toggle":null,"details":null}""")
        items.put(checkout)
        val pending = requireNotNull(NotificationsPanel.decode(data))
        assertEquals(NotificationItem.Checkout("checkout", "Checkout", null, null, null), pending.items.last())
        checkout.put("dismiss", JSONObject("""{"id":"dismiss","label":"Dismiss","enabled":true,"kind":"button"}"""))
        checkout.put("toggle", JSONObject("""{"id":"details","label":"Hide","enabled":true,"kind":"button"}"""))
        checkout.put("details", "checkout failed")
        items.put(JSONObject("""{"id":"toast:1","message":"Next","dismiss":{"id":"toast:1","label":"Dismiss","enabled":true,"kind":"button"}}"""))
        val done = requireNotNull(NotificationsPanel.decode(data))
        assertEquals(NotificationItem.Checkout("checkout", "Checkout", FormControl("dismiss", "Dismiss", true, false),
            FormControl("details", "Hide", true, false), "checkout failed"), done.items[1])
        assertEquals(listOf("toast:0", "dismiss", "toast:1"), done.items.map { it.dismiss?.id })
    }

    private class MenuCommands {
        val controller = ContextMenuController()
        val sent = mutableListOf<Pair<String, String>>()
        val replies = ArrayDeque<(Boolean) -> Unit>()
        val dispatch: ContextMenuCommand = { token, id, done ->
            sent += token to id
            replies.addLast(done)
        }
    }

    @Test fun menuActionConsumesItsTokenBeforeDismissOrAnotherTap() = with(MenuCommands()) {
        val panel = menu()
        assertEquals("contextMenu-1", panel.token)
        assertEquals(FormControl("item:0", "Open", true, false), panel.items.single())
        assertEquals(FormControl("copy", "Copy Link", true, false), panel.copy)
        controller.chooseItem(panel, panel.items.single().id, dispatch)
        controller.chooseItem(panel, "item:0", dispatch)
        controller.dismiss(panel, dispatch)
        val next = panel.copy(token = "next")
        controller.dismiss(next, dispatch)
        controller.dismiss(next, dispatch)
        controller.dismiss(panel, dispatch)
        assertEquals(listOf(panel.token to "item:0", "next" to "cancel"), sent)
    }

    @Test fun clipboardWriteRequiresSuccessfulAcknowledgement() = with(MenuCommands()) {
        val panel = menu()
        val clipboard = mutableListOf<String>()
        controller.chooseCopy(panel, dispatch) { clipboard += it }
        controller.dismiss(panel, dispatch)
        assertTrue(clipboard.isEmpty())
        replies.removeFirst()(false)
        assertTrue(clipboard.isEmpty())
        controller.chooseCopy(panel.copy(token = "next"), dispatch) { clipboard += it }
        assertEquals(listOf(panel.token to "copy", "next" to "copy"), sent)
        assertTrue(clipboard.isEmpty())
        replies.removeFirst()(true)
        assertEquals(listOf("https://example.org/"), clipboard)
    }
}
