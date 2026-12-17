package com.moonbit.openseek

import android.webkit.WebView
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.unit.dp
import kotlin.math.abs

internal class SidebarMotion {
    var progress by mutableFloatStateOf(0f)
    var dragging by mutableStateOf(false)
    var velocity = 0f

    suspend fun settle(open: Boolean) {
        val initialVelocity = velocity
        velocity = 0f
        animate(progress, if (open) 1f else 0f, initialVelocity, spring(stiffness = 450f)) { value, _ ->
            progress = value.coerceIn(0f, 1f)
        }
    }
}

// WebView.canScrollHorizontally only describes the page, not nested code blocks.
// Ask the renderer once at DOWN. Until it replies, the page owns the gesture.
private fun WebView.checkSwipeTarget(point: Offset, result: (Boolean) -> Unit) {
    if (!ConsoleOrigin.contains(url) || width == 0 || height == 0) return
    evaluateJavascript(
        """(() => {
            const target = document.elementFromPoint(${point.x / width} * innerWidth, ${point.y / height} * innerHeight);
            if (!target || !getSelection()?.isCollapsed || target.isContentEditable ||
                target.closest('input, textarea, select, pre, iframe, [role=slider]')) return false;
            for (let el = target; el; el = el.parentElement) {
                if (el.scrollWidth > el.clientWidth && /auto|scroll/.test(getComputedStyle(el).overflowX)) return false;
            }
            return true;
        })()""",
    ) { result(it == "true") }
}

internal fun Modifier.sidebarSwipeGesture(
    motion: SidebarMotion,
    enabled: Boolean,
    webView: WebView? = null,
    onStart: () -> Unit,
    onSettle: (Boolean) -> Unit,
): Modifier = pointerInput(enabled, webView) {
    if (!enabled) return@pointerInput
    val opening = webView != null
    // Observe AndroidView without consuming anything: PointerInteropFilter turns
    // a consumed MOVE into ACTION_CANCEL. On the native side let children go first.
    val pass = if (opening) PointerEventPass.Initial else PointerEventPass.Main
    val fling = 400.dp.toPx()
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = pass)
        val width = size.width.toFloat()
        if (width == 0f || motion.dragging) return@awaitEachGesture
        var eligible = !opening
        webView?.checkSwipeTarget(down.position) { eligible = it }
        val tracker = VelocityTracker()
        var delta = Offset.Zero
        tracker.addPointerInputChange(down)
        val slop = viewConfiguration.touchSlop
        val start = motion.progress
        var claimed = false
        try {
            while (true) {
                val change = awaitPointerEvent(pass).changes.singleOrNull() ?: break
                if (change.id != down.id || (!opening && change.isConsumed)) break
                // Both positions are relative to the same (possibly moving) panel.
                delta += change.position - change.previousPosition
                tracker.addPointerInputChange(change)
                if (!change.pressed) {
                    if (claimed) {
                        if (!opening) change.consume()
                        val vx = tracker.calculateVelocity().x
                        motion.velocity = vx / width
                        onSettle(if (abs(vx) >= fling) vx > 0f else motion.progress >= 0.5f)
                    }
                    break
                }
                if (!claimed) {
                    if (change.uptimeMillis - down.uptimeMillis >= viewConfiguration.longPressTimeoutMillis) break
                    if (delta.getDistance() <= slop) continue
                    // Decide once. Never reconsider a vertical/diagonal gesture after drift.
                    if (abs(delta.x) < 2f * abs(delta.y) || (delta.x > 0f) != opening) break
                    if (!eligible) continue
                    claimed = true
                    motion.dragging = true
                    onStart()
                }
                if (!opening) change.consume()
                motion.progress = (start + delta.x / width).coerceIn(0f, 1f)
            }
        } finally {
            if (claimed) motion.dragging = false
        }
    }
}
