package com.moonbit.openseek

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.json.JSONObject

internal data class ComposerPolicy(val accept: String, val maxBytes: Int)

internal enum class ComposerIntent(val command: String, val wire: String) {
    Attach("attach", "attach"), Stop("stop", "stop"), SetGoal("goal", "setGoal"),
    Send("send", "send"), Shell("send", "shell"), Feedback("send", "feedback"),
    Steer("send", "steer"), Queue("send", "queue"), SaveQueue("send", "saveQueue"),
}

internal data class ComposerAction(
    val intent: ComposerIntent, val label: String, val enabled: Boolean, val token: String,
)

internal data class ComposerEditor(
    val token: String, val text: String, val revision: Int, val placeholder: String,
    val covered: Boolean, val completion: Boolean, val history: Boolean, val prediction: Boolean, val goal: Boolean,
    val attach: ComposerAction?, val actions: List<ComposerAction>, val attachments: ComposerPolicy?,
) {
    companion object {
        fun decode(obj: JSONObject): ComposerEditor? = runCatching {
            val token = obj.id("token")
            val (attach, actions) = obj.objects("actions") { button ->
                val command = button.id()
                val wire = button.id("intent")
                val intent = ComposerIntent.entries.first { it.command == command && it.wire == wire }
                ComposerAction(intent, button.text("label"), button.bool("enabled"), token)
            }.partition { it.intent == ComposerIntent.Attach }
            ComposerEditor(
                token, obj.text("text"), (obj.get("revision") as Int).also { require(it >= 0) },
                obj.text("placeholder"), obj.bool("covered"), obj.bool("completion"), obj.bool("history"),
                obj.bool("prediction"), obj.bool("goal"), attach.firstOrNull(), actions,
                obj.optionalObject("attachments")?.let {
                    ComposerPolicy(it.text("accept"), it.get("maxBytes") as Int)
                },
            )
        }.getOrNull()
    }
}

internal class ComposerSession(val send: (MobileCommand, ((Boolean) -> Unit)?) -> Unit) {
    var editor by mutableStateOf<ComposerEditor?>(null)
        private set
    var value by mutableStateOf(TextFieldValue())
        private set
    private var revision = 0

    fun update(data: JSONObject?) {
        val next = data?.let(ComposerEditor::decode)
        val changedOwner = next?.token != editor?.token
        editor = next
        if (changedOwner) {
            revision = next?.revision ?: 0
            val text = next?.text.orEmpty()
            value = TextFieldValue(text, TextRange(text.length))
        } else if (next != null && next.revision >= revision) {
            revision = next.revision
            reconcile(next)
        }
    }

    // Web may replace the draft at the same revision (completion, history, send).
    // Leave the IME in charge until it commits, and never reset selection on an echo.
    private fun reconcile(current: ComposerEditor) {
        if (current.revision == revision && value.composition == null && current.text != value.text) {
            value = TextFieldValue(current.text, TextRange(current.text.length))
        }
    }

    fun change(next: TextFieldValue) {
        val current = editor ?: return
        val changed = value.text != next.text
        if (changed && current.covered) return
        value = next
        if (changed) {
            revision++
            draft(current, "edit")
        } else {
            reconcile(current)
        }
    }

    fun activate(action: ComposerAction) {
        val current = editor ?: return
        if (current.covered || !action.enabled || action !in current.actions) return
        draft(current, action.intent.command) { put("intent", action.intent.wire) }
    }

    fun control(snapshot: String, id: String) {
        val current = editor ?: return
        if (current.covered) return
        draft(current, "control") { put("snapshot", snapshot).put("id", id) }
    }

    private fun draft(current: ComposerEditor, action: String, extra: JSONObject.() -> Unit = {}) {
        if (action != "edit" && value.composition != null) value = value.copy(composition = null)
        val data = JSONObject().put("token", current.token).put("text", value.text).put("revision", revision)
        send(MobileCommand.composer(action, data.apply(extra)), null)
    }

    fun key(event: KeyEvent, reading: Boolean): Boolean {
        val current = editor ?: return false
        if (event.nativeKeyEvent.flags and android.view.KeyEvent.FLAG_SOFT_KEYBOARD != 0) return false
        if (current.covered || value.composition != null || event.type != KeyEventType.KeyDown ||
            event.isCtrlPressed || event.isAltPressed || event.isMetaPressed) return false
        val selection = value.selection
        if (event.isShiftPressed) {
            if (event.key != Key.Enter && event.key != Key.NumPadEnter) return false
            val text = value.text.replaceRange(selection.min, selection.max, "\n")
            change(TextFieldValue(text, TextRange(selection.min + 1)))
            return true
        }
        val key = when (event.key) {
            Key.Enter, Key.NumPadEnter -> if (reading) return true else "Enter"
            Key.Tab -> if (current.completion || current.prediction) "Tab" else return false
            Key.Escape -> if (current.completion || current.goal) "Escape" else return false
            Key.DirectionUp, Key.DirectionDown -> {
                if (!selection.collapsed) return false
                val up = event.key == Key.DirectionUp
                if (!current.completion) {
                    if (!current.history) return false
                    val newline = if (up) value.text.lastIndexOf('\n', selection.start - 1)
                        else value.text.indexOf('\n', selection.start)
                    if (newline >= 0) return false
                }
                if (up) "ArrowUp" else "ArrowDown"
            }
            else -> return false
        }
        draft(current, "key") { put("key", key) }
        return true
    }
}
