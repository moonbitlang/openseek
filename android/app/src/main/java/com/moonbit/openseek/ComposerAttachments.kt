package com.moonbit.openseek

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Base64
import android.util.Base64OutputStream
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.content.MediaType
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.content.hasMediaType
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ClipboardManager
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.Locale
import java.util.UUID
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONObject

private fun isMimeToken(value: String): Boolean =
    value.isNotEmpty() && value.all { ch ->
        ch in 'a'..'z' || ch in '0'..'9' || ch in "!#\$&^_.+-"
    }

private fun normalizeConcreteMime(raw: String?): String? {
    val base = raw?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT) ?: return null
    val slash = base.indexOf('/')
    if (slash <= 0 || slash != base.lastIndexOf('/') || slash == base.lastIndex) return null
    val type = base.substring(0, slash)
    val subtype = base.substring(slash + 1)
    if (!isMimeToken(type) || !isMimeToken(subtype)) return null
    return "$type/$subtype"
}

private fun normalizeAcceptPattern(raw: String?): String? {
    val base = raw?.substringBefore(';')?.trim()?.lowercase(Locale.ROOT) ?: return null
    if (base == "*/*") return "*/*"
    val slash = base.indexOf('/')
    if (slash <= 0 || slash != base.lastIndexOf('/') || slash == base.lastIndex) return null
    val type = base.substring(0, slash)
    val subtype = base.substring(slash + 1)
    if (!isMimeToken(type)) return null
    return if (subtype == "*" || isMimeToken(subtype)) "$type/$subtype" else null
}

private fun sanitizeAttachmentBaseName(name: String?): String? {
    if (name == null) return null
    val leaf = name.substringAfterLast('/').substringAfterLast('\\')
    val cleaned = buildString(leaf.length) {
        for (ch in leaf) {
            if (ch > '\u001f' && ch != '\u007f' && ch != ':') {
                append(ch)
            }
        }
    }.trim()
    return cleaned.takeIf { it.isNotEmpty() && it != "." && it != ".." }
}

private fun sanitizeAttachmentExtension(ext: String?): String? {
    val trimmed = ext?.trim()?.lowercase(Locale.ROOT) ?: return null
    if (trimmed.isEmpty() || !trimmed.all { it in 'a'..'z' || it in '0'..'9' || it == '_' || it == '-' }) {
        return null
    }
    return trimmed
}

internal fun copyBounded(
    input: InputStream,
    output: OutputStream,
    limit: Int,
    onChunk: () -> Unit = {},
) {
    require(limit >= 0)
    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
    var remaining = limit
    while (true) {
        onChunk()
        val count = input.read(buffer)
        if (count < 0) break
        require(count <= remaining)
        output.write(buffer, 0, count)
        remaining -= count
    }
}

internal fun parseAcceptedMimeTypes(
    accept: String,
    extensionToMime: (String) -> String? = { ext ->
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
    },
): Array<String> = accept.split(',').mapNotNull { entry ->
    val type = entry.trim().lowercase(Locale.ROOT)
    when {
        type.isEmpty() -> null
        type.startsWith('.') -> {
            val ext = type.drop(1).takeIf { it.isNotEmpty() }
            ext?.let(extensionToMime)?.let(::normalizeConcreteMime)
        }
        else -> normalizeAcceptPattern(type)
    }
}.toTypedArray()

internal fun mimeTypeMatches(mimeType: String, accepted: String): Boolean {
    val normalized = normalizeConcreteMime(mimeType) ?: return false
    val pattern = normalizeAcceptPattern(accepted) ?: return false
    return when {
        pattern == "*/*" -> true
        pattern.endsWith("/*") -> normalized.startsWith(pattern.dropLast(1))
        else -> normalized == pattern
    }
}

internal fun acceptsMimeType(mimeType: String, acceptedTypes: Array<String>): Boolean =
    acceptedTypes.any { mimeTypeMatches(mimeType, it) }

internal fun acceptsImages(acceptedTypes: Array<String>): Boolean =
    acceptedTypes.any { raw ->
        val pattern = normalizeAcceptPattern(raw)
        pattern == "*/*" || pattern == "image/*" || (pattern != null && pattern.startsWith("image/"))
    }

internal fun resolveAttachmentMimeType(
    name: String?,
    resolverType: String?,
    acceptedTypes: Array<String>,
    paste: Boolean,
    extensionToMime: (String) -> String? = { ext ->
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
    },
): String? {
    val safeName = sanitizeAttachmentBaseName(name)
    val dot = safeName?.lastIndexOf('.') ?: -1
    val ext = if (safeName != null && dot > 0 && dot < safeName.lastIndex) {
        safeName.substring(dot + 1).lowercase(Locale.ROOT)
    } else {
        null
    }
    val fromExtension = ext?.let(extensionToMime)?.let(::normalizeConcreteMime)
    val fromResolver = normalizeConcreteMime(resolverType)
    fun allowed(candidate: String?): Boolean =
        candidate != null && acceptsMimeType(candidate, acceptedTypes) && (!paste || candidate.startsWith("image/"))
    return when {
        allowed(fromExtension) -> fromExtension
        allowed(fromResolver) -> fromResolver
        !paste && acceptedTypes.any { normalizeAcceptPattern(it) == "*/*" } -> "application/octet-stream"
        else -> null
    }
}

internal fun fallbackAttachmentName(
    name: String?,
    mimeType: String,
    mimeToExtension: (String) -> String? = { mime ->
        MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
    },
): String {
    val sanitized = sanitizeAttachmentBaseName(name)
    if (sanitized != null) return sanitized
    val ext = normalizeConcreteMime(mimeType)?.let(mimeToExtension)?.let(::sanitizeAttachmentExtension)
    return if (ext != null) "Attachment.$ext" else "Attachment"
}

internal class ComposerAttachments(
    val pick: () -> Unit,
    val modifier: Modifier,
    val clipboard: ClipboardManager,
    val reading: Boolean = false,
)

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun rememberComposerAttachments(session: ComposerSession): ComposerAttachments {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val editor = session.editor
    val policy = editor?.attachments
    if (editor == null || policy == null || editor.covered) {
        return ComposerAttachments({}, Modifier, clipboard)
    }
    val token = editor.token
    // A picker result belongs to the launcher that opened it, not the next editor.
    return key(session, token, policy) {
        val scope = rememberCoroutineScope()
        var reads by remember { mutableIntStateOf(0) }
        val types = remember { parseAcceptedMimeTypes(policy.accept) }
        fun failed() = Toast.makeText(context, R.string.composer_attach_failed, Toast.LENGTH_SHORT).show()

        fun receive(uris: List<Uri>, paste: Boolean) {
            if (uris.isEmpty() || session.editor?.token != token) return
            scope.launch {
                val batch = if (paste) null else UUID.randomUUID().toString()
                var completed = false
                reads++
                try {
                    for ((index, uri) in uris.withIndex()) {
                        val file = withContext(Dispatchers.IO) {
                            context.contentResolver.readAttachment(uri, policy.maxBytes, types, paste)
                        }
                        if (session.editor?.token != token) return@launch
                        val command = if (batch == null) {
                            MobileCommand.composer("paste", file.put("token", token))
                        } else {
                            MobileCommand.composer("pickFile", JSONObject().put("token", token)
                                .put("batch", batch).put("file", file).put("last", index == uris.lastIndex))
                        }
                        val accepted = suspendCancellableCoroutine<Boolean> { pending ->
                            session.send(command) { pending.resume(it) }
                        }
                        if (!accepted) {
                            if (session.editor?.token == token) failed()
                            return@launch
                        }
                    }
                    completed = true
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    if (session.editor?.token == token) failed()
                } finally {
                    reads--
                    if (!completed && batch != null && session.editor?.token == token) {
                        session.send(MobileCommand.composer("discardFiles", JSONObject()
                            .put("token", token).put("batch", batch)), null)
                    }
                }
            }
        }

        val picker = rememberLauncherForActivityResult(OpenMultipleDocuments()) { receive(it, paste = false) }
        val imagesAllowed = acceptsImages(types)
        // Compose 1.7's TextFieldValue overload reads only getText(), even for toolbar paste.
        val fieldClipboard = if (!imagesAllowed) clipboard else object : ClipboardManager by clipboard {
            override fun hasText() = clipboard.hasText() ||
                clipboard.nativeClipboard.primaryClipDescription?.hasMimeType("image/*") == true

            override fun getText(): AnnotatedString? {
                val clip = clipboard.getClip()?.clipData
                if (clip != null && clip.description.hasMimeType("image/*")) {
                    val images = (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
                        .filter { it.scheme == ContentResolver.SCHEME_CONTENT }
                    if (images.isNotEmpty()) {
                        receive(images, paste = true)
                        return null
                    }
                }
                return clipboard.getText()
            }
        }
        val modifier = if (!imagesAllowed) Modifier else Modifier.contentReceiver { content ->
            if (!content.hasMediaType(MediaType.Image)) return@contentReceiver content
            val images = mutableListOf<Uri>()
            val remainder = content.consume { item ->
                val uri = item.uri
                uri?.scheme == ContentResolver.SCHEME_CONTENT && images.add(uri)
            }
            receive(images, paste = true)
            remainder
        }
        ComposerAttachments({
            if (types.isEmpty()) {
                failed()
            } else {
                try {
                    picker.launch(types)
                } catch (_: android.content.ActivityNotFoundException) {
                    failed()
                }
            }
        }, modifier, fieldClipboard, reading = reads > 0)
    }
}

private suspend fun ContentResolver.readAttachment(
    uri: Uri, limit: Int, types: Array<String>, paste: Boolean,
): JSONObject {
    require(uri.scheme == ContentResolver.SCHEME_CONTENT)
    val name = query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
        if (!it.moveToFirst()) return@use null
        val size = it.getColumnIndex(OpenableColumns.SIZE)
        if (size >= 0 && !it.isNull(size)) require(it.getLong(size) <= limit)
        it.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { index -> index >= 0 }?.let(it::getString)
    }
    val type = resolveAttachmentMimeType(name, getType(uri), types, paste)
    require(type != null)
    val encoded = ByteArrayOutputStream()
    val coroutineContext = currentCoroutineContext()
    requireNotNull(openInputStream(uri)).use { input ->
        Base64OutputStream(encoded, Base64.NO_WRAP).use { output ->
            copyBounded(input, output, limit) { coroutineContext.ensureActive() }
        }
    }
    return JSONObject().put("name", fallbackAttachmentName(name, type))
        .put("type", type).put("base64", encoded.toString("US-ASCII"))
}
