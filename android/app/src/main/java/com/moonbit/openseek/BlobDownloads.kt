package com.moonbit.openseek

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.URLUtil
import android.webkit.WebView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.io.File
import java.util.Base64
import java.util.UUID
import java.util.concurrent.Executors

internal sealed interface ExportSaveOutcome {
    data class Saved(val displayName: String?) : ExportSaveOutcome
    data object Cancelled : ExportSaveOutcome
    data class Failed(val reason: String) : ExportSaveOutcome
}

internal data class PendingExportMeta(
    val requestId: String,
    val documentId: String,
)

internal data class PendingDownloadState(
    val filePath: String,
    val export: PendingExportMeta? = null,
)

internal object BlobDownloadStateCodec {
    const val AWAITING = "awaiting"
    const val AWAITING_REQUEST_ID = "awaitingRequestId"
    const val AWAITING_DOCUMENT_ID = "awaitingDocumentId"

    fun exportMeta(requestId: String?, documentId: String?): PendingExportMeta? =
        if (requestId.isNullOrBlank() || documentId.isNullOrBlank()) null
        else PendingExportMeta(requestId, documentId)

    fun encode(state: PendingDownloadState): Map<String, String> = buildMap {
        put(AWAITING, state.filePath)
        exportMeta(state.export?.requestId, state.export?.documentId)?.let {
            put(AWAITING_REQUEST_ID, it.requestId)
            put(AWAITING_DOCUMENT_ID, it.documentId)
        }
    }

    fun decode(getString: (String) -> String?): PendingDownloadState? {
        val path = getString(AWAITING) ?: return null
        val export = exportMeta(getString(AWAITING_REQUEST_ID), getString(AWAITING_DOCUMENT_ID))
        return PendingDownloadState(path, export)
    }

    fun shouldReportToDocument(meta: PendingExportMeta, activeDocumentId: String?): Boolean =
        activeDocumentId != null && meta.documentId == activeDocumentId
}

internal typealias ExportSaveResultHandler = (
    requestId: String,
    documentId: String,
    outcome: ExportSaveOutcome,
    onSettled: (consumedByPage: Boolean) -> Unit,
) -> Unit

/** Only the originating document can take responsibility for user feedback. */
internal fun routeDownloadOutcome(
    export: PendingExportMeta?,
    outcome: ExportSaveOutcome,
    activeDocumentId: () -> String?,
    onExportSaveResult: ExportSaveResultHandler,
    showFallbackToast: (ExportSaveOutcome) -> Unit,
) {
    if (export == null) {
        if (outcome != ExportSaveOutcome.Cancelled) showFallbackToast(outcome)
    } else if (!BlobDownloadStateCodec.shouldReportToDocument(export, activeDocumentId())) {
        showFallbackToast(outcome)
    } else {
        onExportSaveResult(export.requestId, export.documentId, outcome) { consumedByPage ->
            if (!consumedByPage) showFallbackToast(outcome)
        }
    }
}

/**
 * Saves the downloads a page starts with `<a download href="blob:…">`, as a
 * browser does. WebView reports such a download to its DownloadListener but
 * cannot fetch a `blob:` URL natively, and reports no name: it forwards only a
 * response's Content-Disposition, never the anchor's `download` attribute.
 *
 * A document-start script on the application origin therefore remembers each
 * blob anchor the page activates, with its name, and starts reading the blob
 * at once, before the page may revoke its URL. When WebView then reports the
 * download, the script hands the bytes to this class, which asks where to
 * save them. Export anchors can also identify the request and document
 * waiting for the save result.
 */
internal class BlobDownloads(
    private val activity: ComponentActivity,
    private val webView: WebView,
    private val activeDocumentId: () -> String? = { null },
    private val onExportSaveResult: ExportSaveResultHandler = { _, _, _, onSettled -> onSettled(false) },
) {
    var isSupported: Boolean = false
        private set

    /** A download read from the page, staged in its own file until saved. */
    private class Staged(val file: File, val name: String, val type: String, val export: PendingExportMeta?)

    private class AwaitingDownload(val file: File, val export: PendingExportMeta?)

    private val directory = File(activity.cacheDir, "downloads")

    /**
     * Downloads waiting for the save dialog, which shows one at a time. The
     * page may start several before the first dialog opens.
     */
    private val queue = ArrayDeque<Staged>()

    /**
     * The file whose save dialog is open. Saved state carries it across the
     * activity's recreation, so the dialog's result still finds its bytes.
     */
    private var awaiting: AwaitingDownload? = null

    private val save = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val current = awaiting
        awaiting = null
        val target = result.data?.data
        if (current != null) {
            if (result.resultCode == Activity.RESULT_OK && target != null) {
                staging.execute {
                    val saved = runCatching {
                        checkNotNull(activity.contentResolver.openOutputStream(target, "wt")).use { output ->
                            current.file.inputStream().use { it.copyTo(output) }
                            output.flush()
                        }
                    }.isSuccess
                    val displayName = if (saved) savedDisplayName(target) else null
                    current.file.delete()
                    activity.runOnUiThread {
                        val outcome = if (saved) ExportSaveOutcome.Saved(displayName)
                        else failure(R.string.download_save_failed)
                        reportOutcome(current.export, outcome)
                    }
                }
            } else {
                staging.execute { current.file.delete() }
                reportOutcome(current.export, ExportSaveOutcome.Cancelled)
            }
        }
        next()
    }

    private fun savedDisplayName(target: Uri): String? = try {
        activity.contentResolver.query(target, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (column >= 0 && cursor.moveToFirst()) cursor.getString(column)?.takeIf { it.isNotBlank() }
            else null
        }
    } catch (e: RuntimeException) {
        // A provider may allow writing but not reading metadata. The save already succeeded.
        Log.w("BlobDownloads", "Unable to query the saved display name", e)
        null
    }

    init {
        awaiting = activity.savedStateRegistry.consumeRestoredStateForKey(STATE)
            ?.let { BlobDownloadStateCodec.decode(it::getString) }
            ?.let { AwaitingDownload(File(it.filePath), it.export) }
        activity.lifecycle.addObserver(LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_START) next()
        })
        activity.savedStateRegistry.registerSavedStateProvider(STATE) {
            Bundle().apply {
                awaiting?.let { current ->
                    val state = PendingDownloadState(current.file.path, current.export)
                    BlobDownloadStateCodec.encode(state).forEach { (key, value) -> putString(key, value) }
                }
            }
        }
        // Downloads still queued when a previous activity ended are dropped
        // with it; only an open save dialog's file is kept.
        val kept = awaiting?.file
        staging.execute { directory.listFiles()?.filter { it != kept }?.forEach(File::delete) }
    }

    /**
     * A WebView too old to hand a page's blobs to the shell keeps doing nothing
     * on a blob download.
     */
    fun install(): Boolean {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)
        ) {
            isSupported = false
            return false
        }
        val origins = setOf(ConsoleOrigin.ORIGIN)
        WebViewCompat.addDocumentStartJavaScript(webView, SCRIPT, origins)
        WebViewCompat.addWebMessageListener(webView, CHANNEL, origins) { _, message, _, isMainFrame, reply ->
            if (isMainFrame) message.data?.let { received(it) { id -> reply.postMessage(id) } }
        }
        webView.setDownloadListener { url, _, _, _, _ ->
            if (url.startsWith("blob:") && ConsoleOrigin.contains(webView.url)) {
                webView.evaluateJavascript("$SAVE(${JSONObject.quote(url)})", null)
            }
        }
        isSupported = true
        return true
    }

    /**
     * A download arriving from the page in chunks. The staging thread writes
     * [failed]; the UI thread reads it only in a callback that thread posts.
     */
    private class Receiving(val file: File) {
        @Volatile var failed = false
    }

    /** Downloads the page is still sending, by the page's id for each. */
    private val receiving = HashMap<String, Receiving>()

    /**
     * The page's document is being replaced, for instance by a reload or a
     * device switch, so the downloads it was still sending will never end.
     * A download already sent and waiting for its save dialog is kept.
     */
    fun documentReplaced() {
        abandoned += receiving.keys
        val files = receiving.values.map { it.file }
        receiving.clear()
        // After the chunks already queued for them, which are written first.
        staging.execute { files.forEach(File::delete) }
    }

    /**
     * Downloads dropped with their document. A message the old document sent
     * may still arrive after the replacement began; it is ignored, so a late
     * end cannot offer a partial file.
     */
    private val abandoned = HashSet<String>()

    private fun JSONObject.exportMeta(): PendingExportMeta? = BlobDownloadStateCodec.exportMeta(
        opt("requestId") as? String,
        opt("documentId") as? String,
    )

    /**
     * The page sends a download as base64 chunks, then an end message with its
     * name and type, so no whole-file copy is held in memory: Cloud files are
     * downloaded without a size limit. The page sends the next chunk only once
     * the previous one is written and acknowledged, so a slow disk or a save
     * still copying cannot let chunks pile up here.
     */
    private fun received(raw: String, acknowledge: (String) -> Unit) {
        val message = JSONObject(raw)
        val id = message.getString("id")
        if (id in abandoned) return
        when {
            message.has("data") -> {
                val download = receiving.getOrPut(id) { Receiving(File(directory, UUID.randomUUID().toString())) }
                val data = message.getString("data")
                staging.execute {
                    if (!download.failed) {
                        download.failed = runCatching {
                            directory.mkdirs()
                            download.file.appendBytes(Base64.getDecoder().decode(data))
                        }.isFailure
                    }
                    activity.runOnUiThread { if (!activity.isDestroyed) acknowledge(id) }
                }
            }
            message.optBoolean("end") -> {
                // An empty Blob sends no chunk.
                val download = receiving.remove(id) ?: Receiving(File(directory, UUID.randomUUID().toString()))
                val export = message.exportMeta()
                val url = message.getString("url")
                // A Blob without a type reports "".
                val type = Intent.normalizeMimeType(message.getString("type")).takeUnless { it.isNullOrEmpty() }
                    ?: "application/octet-stream"
                val name = message.getString("name").ifEmpty { URLUtil.guessFileName(url, null, type) }
                staging.execute {
                    if (!download.failed) {
                        download.failed = runCatching {
                            directory.mkdirs()
                            download.file.createNewFile()
                        }.isFailure
                    }
                    if (download.failed) download.file.delete()
                    activity.runOnUiThread {
                        if (download.failed) {
                            reportOutcome(export, failure(R.string.download_read_failed))
                        } else if (activity.isDestroyed) {
                            staging.execute { download.file.delete() }
                        } else {
                            queue.addLast(Staged(download.file, name, type, export))
                            next()
                        }
                    }
                }
            }
            else -> {
                receiving.remove(id)?.let { download -> staging.execute { download.file.delete() } }
                reportOutcome(message.exportMeta(), failure(R.string.download_read_failed))
            }
        }
    }

    /**
     * A save dialog opens only while the activity is started. A download that
     * finishes in the background waits for the activity's return, so the file
     * it awaits is in the saved state recorded after that, never missing from
     * one already taken.
     */
    private fun next() {
        if (awaiting != null || !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return
        val download = queue.removeFirstOrNull() ?: return
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(download.type)
            .putExtra(Intent.EXTRA_TITLE, download.name)
        awaiting = AwaitingDownload(download.file, download.export)
        try {
            save.launch(intent)
        } catch (_: ActivityNotFoundException) {
            awaiting = null
            staging.execute { download.file.delete() }
            reportOutcome(download.export, failure(R.string.download_no_app))
            next()
        }
    }

    private fun failure(reason: Int) = ExportSaveOutcome.Failed(activity.getString(reason))

    private fun reportOutcome(export: PendingExportMeta?, outcome: ExportSaveOutcome) {
        routeDownloadOutcome(export, outcome, activeDocumentId, onExportSaveResult, ::showFallbackToast)
    }

    private fun showFallbackToast(outcome: ExportSaveOutcome) {
        val text = when (outcome) {
            is ExportSaveOutcome.Saved -> activity.getString(R.string.download_saved)
            ExportSaveOutcome.Cancelled -> activity.getString(R.string.download_cancelled)
            is ExportSaveOutcome.Failed -> outcome.reason
        }
        Toast.makeText(activity, text, Toast.LENGTH_SHORT).show()
    }

    private companion object {
        const val CHANNEL = "openseekDownloads"
        const val SAVE = "__openseekSaveDownload"

        const val STATE = "com.moonbit.openseek.downloads"

        /**
         * Staging-file work, in the order the UI thread queued it. Process-wide,
         * so a recreated activity's cleanup runs after its predecessor's writes.
         */
        val staging = Executors.newSingleThreadExecutor()

        /**
         * `click()` is wrapped because the page may activate an anchor it never
         * attaches, whose click event reaches no document listener. A remembered
         * read is dropped after a minute when no download follows, for instance
         * because a page listener cancelled the click.
         */
        val SCRIPT = """
            (() => {
              const reads = new Map();
              const remember = anchor => {
                if (anchor.protocol !== 'blob:' || !anchor.hasAttribute('download') || reads.has(anchor.href)) return;
                const url = anchor.href;
                reads.set(url, {
                  name: anchor.download,
                  blob: fetch(url).then(response => response.blob()),
                  requestId: anchor.dataset.exportRequestId || null,
                  documentId: anchor.dataset.exportDocumentId || null,
                });
                setTimeout(() => reads.delete(url), 60000);
              };
              const click = HTMLElement.prototype.click;
              HTMLAnchorElement.prototype.click = function () {
                remember(this);
                return click.call(this);
              };
              addEventListener('click', event => {
                const anchor = event.target instanceof Element ? event.target.closest('a[download]') : null;
                if (anchor) remember(anchor);
              }, true);
              const CHUNK = 768 * 1024;
              // The shell acknowledges each chunk by its download's id.
              const acks = new Map();
              const encode = blob => new Promise((resolve, reject) => {
                const reader = new FileReader();
                reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(',') + 1));
                reader.onerror = () => reject(reader.error);
                reader.readAsDataURL(blob);
              });
              Object.defineProperty(window, '$SAVE', {
                value: url => {
                  const read = reads.get(url) ?? { name: '', blob: fetch(url).then(response => response.blob()) };
                  reads.delete(url);
                  const id = crypto.randomUUID();
                  const post = message => $CHANNEL.postMessage(JSON.stringify({ id, ...message }));
                  $CHANNEL.onmessage = event => {
                    acks.get(event.data)?.();
                    acks.delete(event.data);
                  };
                  read.blob
                    .then(async blob => {
                      for (let start = 0; start < blob.size; start += CHUNK) {
                        const written = new Promise(resolve => acks.set(id, resolve));
                        post({ data: await encode(blob.slice(start, start + CHUNK)) });
                        await written;
                      }
                      post({ end: true, url, name: read.name, type: blob.type,
                             requestId: read.requestId, documentId: read.documentId });
                    })
                    .catch(() => post({ error: true, requestId: read.requestId, documentId: read.documentId }));
                },
              });
            })();
        """.trimIndent()
    }
}
