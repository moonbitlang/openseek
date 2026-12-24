package com.moonbit.openseek

import android.content.Context
import android.graphics.Rect
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.webkit.WebView
import android.widget.FrameLayout
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.updateLayoutParams
import androidx.recyclerview.widget.RecyclerView
import kotlin.math.abs
import org.json.JSONArray

// Each position has its own view type. With offscreenPageLimit = 1 both pages stay attached.
internal class ShellPages(private val sidebar: FrameLayout, private val chat: FrameLayout) :
    RecyclerView.Adapter<ShellPages.Page>() {
    class Page(view: FrameLayout) : RecyclerView.ViewHolder(view)

    override fun getItemCount() = 2
    override fun getItemViewType(position: Int) = position

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): Page {
        val view = if (viewType == 0) sidebar else chat
        view.layoutParams = RecyclerView.LayoutParams(MATCH_PARENT, MATCH_PARENT)
        return Page(view)
    }

    override fun onBindViewHolder(holder: Page, position: Int) = Unit
}

internal class TranscriptWebView(context: Context) : WebView(context) {
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var downX = 0f
    private var downY = 0f
    private enum class Gesture { UNDECIDED, RIGHT, WEB }
    private var gesture = Gesture.WEB
    private var safe = Insets.NONE

    var quoteEnabled = false
    var onQuoteSelection: ((String) -> Unit)? = null
    private var webInteractive = true

    override fun startActionMode(callback: ActionMode.Callback?): ActionMode? =
        startActionMode(callback, ActionMode.TYPE_PRIMARY)

    override fun startActionMode(callback: ActionMode.Callback?, type: Int): ActionMode? {
        val quote = onQuoteSelection
        if (callback == null || !quoteEnabled || quote == null) return super.startActionMode(callback, type)
        val quoting = object : ActionMode.Callback2() {
            // Chromium may rebuild the selection menu during prepare.
            private fun updateQuote(menu: Menu): Boolean {
                val enabled = quoteEnabled && quote === onQuoteSelection
                if (enabled == (menu.findItem(R.string.quote) != null)) return false
                if (enabled) menu.add(Menu.NONE, R.string.quote, Menu.NONE, context.getString(R.string.quote))
                else menu.removeItem(R.string.quote)
                return true
            }

            override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                if (!callback.onCreateActionMode(mode, menu)) return false
                updateQuote(menu)
                return true
            }

            override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean {
                val changed = callback.onPrepareActionMode(mode, menu)
                return updateQuote(menu) || changed
            }
            override fun onDestroyActionMode(mode: ActionMode) = callback.onDestroyActionMode(mode)
            override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
                if (callback is ActionMode.Callback2) callback.onGetContentRect(mode, view, outRect)
                else super.onGetContentRect(mode, view, outRect)
            }

            override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
                if (item.itemId != R.string.quote) return callback.onActionItemClicked(mode, item)
                evaluateJavascript("(window.getSelection()?.toString() || '').trim()") { raw ->
                    val result = JSONArray("[$raw]")
                    val text = result.opt(0) as? String
                    if (quoteEnabled && quote === onQuoteSelection && !text.isNullOrBlank()) quote(text)
                    mode.finish()
                }
                return true
            }
        }
        return super.startActionMode(quoting, type)
    }

    fun setWebInteractive(enabled: Boolean) {
        if (webInteractive == enabled) return
        webInteractive = enabled
        importantForAccessibility = if (enabled) IMPORTANT_FOR_ACCESSIBILITY_AUTO
            else IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        isFocusable = enabled
        isFocusableInTouchMode = enabled
        if (!enabled) clearFocus()
    }

    var sidebarInsetPx = 0
        set(value) {
            if (field == value) return
            field = value
            updateMargins()
        }

    var imeInsetPx = 0
        set(value) {
            if (field == value) return
            field = value
            updateMargins()
        }

    var barHeight = 0
        set(value) {
            if (field == value) return
            field = value
            updateMargins()
        }

    init {
        ViewCompat.setOnApplyWindowInsetsListener(this) { _, insets ->
            val next = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            if (next != safe) {
                safe = next
                updateMargins()
            }
            insets
        }
    }

    private fun updateMargins() {
        updateLayoutParams<FrameLayout.LayoutParams> {
            val rtl = this@TranscriptWebView.layoutDirection == View.LAYOUT_DIRECTION_RTL
            marginStart = sidebarInsetPx + if (rtl) safe.right else safe.left
            marginEnd = if (rtl) safe.left else safe.right
            topMargin = safe.top + barHeight
            bottomMargin = safe.bottom + imeInsetPx
        }
    }

    override fun onOverScrolled(scrollX: Int, scrollY: Int, clampedX: Boolean, clampedY: Boolean) {
        super.onOverScrolled(scrollX, scrollY, clampedX, clampedY)
        // canScrollHorizontally describes the document, not nested scrollers. Chromium
        // reports a horizontal clamp when it can't consume the drag, including on text.
        if (gesture == Gesture.RIGHT && clampedX && scrollX == 0) {
            parent?.requestDisallowInterceptTouchEvent(false)
        }
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (!webInteractive) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x
                downY = event.y
                gesture = Gesture.UNDECIDED
                parent.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                gesture = Gesture.WEB
                parent.requestDisallowInterceptTouchEvent(true)
            }
            // Lock the initial direction so a vertical scroll with drift stays native.
            MotionEvent.ACTION_MOVE -> if (gesture == Gesture.UNDECIDED) {
                val dx = event.x - downX
                val dy = event.y - downY
                if (maxOf(abs(dx), abs(dy)) > slop) {
                    val longPress = event.eventTime - event.downTime >= ViewConfiguration.getLongPressTimeout()
                    gesture = if (!longPress && dx > abs(dy)) Gesture.RIGHT else Gesture.WEB
                }
            }
            MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_UP -> gesture = Gesture.WEB
        }
        return super.dispatchTouchEvent(event)
    }
}
