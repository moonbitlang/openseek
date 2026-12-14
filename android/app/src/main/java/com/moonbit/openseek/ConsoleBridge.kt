package com.moonbit.openseek

import android.content.Context
import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.util.UUID

/**
 * Connects the trusted console to Compose for Cloud history, navigation and panels.
 */
internal class ConsoleBridge(
    private val context: Context,
    private val webView: WebView,
    private val onEvent: (ConsoleBridgeEvent) -> Unit,
) {
    private val pendingRefreshes = mutableMapOf<String, () -> Unit>()
    val shell = MobileShellSession(
        verifyDocument = { id, result ->
            evaluateAction("window.consoleMobileShellV2?.documentId === ${JSONObject.quote(id)}", result)
        },
        send = { envelope, result ->
            evaluateAction("window.consoleMobileShellV2?.dispatch($envelope)", result)
        },
        update = onEvent,
        scheduleTimeout = { expire ->
            webView.postDelayed(expire, RESULT_TIMEOUT_MS)
            Runnable { webView.removeCallbacks(expire) }
        },
    )

    fun install(): Boolean {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return false
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) return false
        val content = context.assets.open("mobile_content.css").bufferedReader().use { it.readText() }
        val platform = context.resources.openRawResource(R.raw.console_mobile).bufferedReader().use { it.readText() }
        val js = context.resources.openRawResource(R.raw.console_bridge).bufferedReader().use { it.readText() }
        val stylesheet = """
            (() => {
                if (window !== window.top || !/^\/(cloud(?:\/|$)|device\/|console\/android\/)/.test(location.pathname)) return;
                document.addEventListener('DOMContentLoaded', () => {
                    const style = document.createElement('style');
                    style.id = 'openseek-android-mobile-style';
                    style.textContent = ${JSONObject.quote(content + "\n" + platform)};
                    document.head.append(style);
                }, {once:true});
            })();
        """.trimIndent()
        val origins = setOf(ConsoleOrigin.ORIGIN)
        WebViewCompat.addWebMessageListener(webView, "openseekAndroidMobileShellV2", origins) { _, message, _, top, _ ->
            if (top) message.data?.let(shell::receive)
        }
        WebViewCompat.addDocumentStartJavaScript(webView, "${MobileShellSession.descriptor()}\n$stylesheet", origins)
        WebViewCompat.addDocumentStartJavaScript(webView, js, origins)
        WebViewCompat.addWebMessageListener(webView, CHANNEL, origins) { _, message, _, isMainFrame, _ ->
            if (!isMainFrame || shell.crashed) return@addWebMessageListener
            val raw = message.data ?: return@addWebMessageListener
            val event = ConsoleBridgeParser.parse(raw) ?: return@addWebMessageListener
            if (shell.owns("page") && (event is ConsoleBridgeEvent.Ready ||
                    event is ConsoleBridgeEvent.Loading || event is ConsoleBridgeEvent.Login)) return@addWebMessageListener
            if (event is ConsoleBridgeEvent.RefreshDone) {
                pendingRefreshes.remove(event.token)?.invoke()
            } else {
                onEvent(event)
            }
        }
        WebViewCompat.addWebMessageListener(webView, HISTORY_CHANNEL, origins) { _, message, _, isMainFrame, _ ->
            if (isMainFrame && !shell.owns("cloudHistory") && !shell.crashed) {
                message.data?.let(ConsoleBridgeParser::parseCloudHistory)?.let(onEvent)
            }
        }
        return true
    }

    fun openRecentChat(id: RecentChatId, onResult: (Boolean) -> Unit) {
        when (id) {
            is RecentChatId.Legacy -> performNavAction("chat", id.elementId, onResult)
            is RecentChatId.Cloud -> if (shell.owns("cloudHistory")) {
                shell.command(MobileCommand.open(id), onResult)
            } else evaluateAction(
                "window.consoleCloudHistoryV1?.open(${JSONObject.quote(id.account)}, ${JSONObject.quote(id.session)})",
                onResult,
            )
        }
    }

    fun performNavAction(action: String, id: String? = null, onResult: ((Boolean) -> Unit)? = null) {
        evaluateAction("window.__openseekNavAction?.(${JSONObject.quote(action)}, ${JSONObject.quote(id ?: "")})", onResult)
    }

    private fun evaluateAction(script: String, onResult: ((Boolean) -> Unit)?) {
        if (!ConsoleOrigin.contains(webView.url)) {
            onResult?.invoke(false)
            return
        }
        webView.evaluateJavascript("Boolean($script)") { raw ->
            onResult?.invoke(raw == "true")
        }
    }

    fun refreshWorkspaces(onDone: () -> Unit) {
        if (!ConsoleOrigin.contains(webView.url)) {
            onDone()
            return
        }
        val token = UUID.randomUUID().toString()
        pendingRefreshes[token] = onDone
        webView.evaluateJavascript("window.__openseekRefreshWorkspaces?.(${JSONObject.quote(token)})", null)
    }

    fun openSettingsOverview() {
        if (!ConsoleOrigin.contains(webView.url)) return
        webView.evaluateJavascript("window.__openseekSettingsOverview?.()", null)
    }

    fun performSettingsAction(id: String) {
        if (!ConsoleOrigin.contains(webView.url)) return
        webView.evaluateJavascript("window.__openseekSettingsAction?.(${JSONObject.quote(id)})", null)
    }

    fun performSkillsAction(id: String) {
        if (!ConsoleOrigin.contains(webView.url)) return
        webView.evaluateJavascript("window.__openseekSkillsAction?.(${JSONObject.quote(id)})", null)
    }

    fun dispatchWebBack(onHandled: (Boolean) -> Unit) {
        if (!ConsoleOrigin.contains(webView.url)) {
            onHandled(false)
            return
        }
        webView.evaluateJavascript(BACK_SCRIPT) { handled ->
            onHandled(handled == "true")
        }
    }

    fun clearPendingRefreshes() {
        val callbacks = pendingRefreshes.values.toList()
        pendingRefreshes.clear()
        callbacks.forEach { it() }
    }

    private companion object {
        const val RESULT_TIMEOUT_MS = 60_000L
        const val CHANNEL = "openseekAndroidNav"
        const val HISTORY_CHANNEL = "openseekAndroidCloudHistoryV1"
        const val BACK_SCRIPT =
            "!document.dispatchEvent(new Event('openseek-back', { cancelable: true }))"
    }
}
