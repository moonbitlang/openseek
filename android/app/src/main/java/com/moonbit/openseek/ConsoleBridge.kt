package com.moonbit.openseek

import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal class ConsoleBridge(
    private val webView: WebView,
    private val scope: CoroutineScope,
    private val onEvent: (ConsoleBridgeEvent) -> Unit,
) {
    lateinit var shell: MobileShellSession
        private set

    private var closed = false

    fun close() {
        closed = true
        shell.navigationStarted()
    }

    private fun session(downloadsSupported: Boolean) = MobileShellSession(
        offeredCapabilities = MobileShellSession.capabilities(downloadsSupported),
        verifyDocument = { id, result ->
            evaluateAction("window.consoleMobileShellV2?.documentId === ${JSONObject.quote(id)}", result)
        },
        send = { envelope, result ->
            fun script() = "Boolean(window.consoleMobileShellV2?.dispatch($envelope))"
            // Only file payloads need background serialization. Keep edits and actions in dispatch order.
            when (envelope.getString("action")) {
                "pickFile", "paste" -> scope.launch {
                    val body = withContext(Dispatchers.Default) { script() }
                    evaluateAction(body, result)
                }
                else -> evaluateAction(script(), result)
            }
        },
        update = onEvent,
        scheduleTimeout = { expire ->
            webView.postDelayed(expire, RESULT_TIMEOUT_MS)
            Runnable { webView.removeCallbacks(expire) }
        },
    )

    fun install(downloadsSupported: Boolean = true): Boolean {
        shell = session(downloadsSupported)
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return false
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) return false
        val origins = setOf(ConsoleOrigin.ORIGIN)
        WebViewCompat.addWebMessageListener(webView, "openseekAndroidMobileShellV2", origins) { _, message, _, top, _ ->
            if (!closed && top) message.data?.let(shell::receive)
        }
        WebViewCompat.addDocumentStartJavaScript(webView, MobileShellSession.descriptor(downloadsSupported), origins)
        return true
    }

    fun dispatchWebBack(onHandled: (Boolean) -> Unit) {
        evaluateAction("!document.dispatchEvent(new Event('openseek-back', { cancelable: true }))", onHandled)
    }

    private fun evaluateAction(script: String, onResult: (Boolean) -> Unit) {
        if (closed || !ConsoleOrigin.contains(webView.url)) {
            onResult(false)
            return
        }
        webView.evaluateJavascript(script) { raw ->
            onResult(raw == "true")
        }
    }

    private companion object {
        const val RESULT_TIMEOUT_MS = 60_000L
    }
}
