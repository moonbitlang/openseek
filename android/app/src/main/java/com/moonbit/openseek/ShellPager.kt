package com.moonbit.openseek

import android.content.Context
import android.view.MotionEvent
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
            setMargins(safe.left, safe.top + barHeight, safe.right, safe.bottom)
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
