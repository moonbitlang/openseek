package com.moonbit.openseek

// Owned by one presentation. Enqueue and complete commands on the same thread.
internal class FormCommandQueue(
    private val currentToken: () -> String?,
    private val send: (token: String, id: String, value: String?, done: (Boolean) -> Unit) -> Unit,
    private val onEditFailure: () -> Unit = {},
) {
    private class Command(val id: String, val value: String?)
    private enum class State { IDLE, EDITING, ACTING }

    private val pending = ArrayDeque<Command>()
    private var state = State.IDLE
    private var generation = 0

    fun edit(id: String, value: String) {
        val last = pending.lastOrNull()
        if (last?.id == id && last.value != null) pending.removeLast()
        pending.addLast(Command(id, value))
        advance()
    }

    fun perform(id: String) {
        // A tap waiting behind an edit is already committed to that snapshot too.
        if (state == State.ACTING || pending.any { it.value == null }) return
        pending.addLast(Command(id, null))
        advance()
    }

    fun cancelPendingActions() {
        pending.removeAll { it.value == null }
    }

    fun reset() {
        generation++
        pending.clear()
        state = State.IDLE
    }

    private fun advance() {
        if (state != State.IDLE || pending.isEmpty()) return
        val token = currentToken() ?: return reset()
        val next = pending.removeFirst()
        val submitted = generation
        state = if (next.value == null) State.ACTING else State.EDITING
        send(token, next.id, next.value) { success ->
            if (submitted == generation) {
                val editing = state == State.EDITING
                state = State.IDLE
                if (success) {
                    advance()
                } else {
                    pending.clear()
                    if (editing) onEditFailure()
                }
            }
        }
    }
}
