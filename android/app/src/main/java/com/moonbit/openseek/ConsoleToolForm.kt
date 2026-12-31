package com.moonbit.openseek

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The presentation owner increments this from FormCommandQueue.onEditFailure.
// A rollback need not change either the snapshot or its token.
internal val LocalFormEditFailure = compositionLocalOf { 0 }

@Composable
internal fun ConsoleToolForm(
    page: FormPage,
    instanceKey: String,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    onOpenUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
    excludeNavigation: Boolean = true,
    skillsContent: Boolean = false,
    bannerContent: (@Composable () -> Unit)? = null,
    archiveContent: (@Composable (FormItem.Archive) -> Unit)? = null,
    fileImportHandler: ((FormItem.FileImport) -> Unit)? = null,
) {
    key(instanceKey) {
        val visible = remember(page.items, excludeNavigation, archiveContent != null) {
            page.items.filterNot {
                it is FormItem.Notice || (excludeNavigation && it is FormItem.Navigation) ||
                    (archiveContent == null && it is FormItem.Archive)
            }
        }
        val rows = remember(visible, skillsContent) {
            if (skillsContent) skillDetailRows(visible) else visible
        }
        // Drafts and the SAF launcher must outlive individual lazy list rows.
        val drafts = rememberFormDrafts(page)
        var fileError by remember { mutableStateOf<String?>(null) }
        val pick = fileImportHandler ?: if (rows.any { it is FormItem.FileImport }) {
            rememberScopedJsonFilePicker(
                instanceKey,
                onEdit = { id, text ->
                    if (rows.any { it is FormItem.FileImport && it.id == id && it.enabled }) {
                        fileError = null
                        onEdit(id, text)
                    }
                },
                onError = { fileError = it },
            )
        } else null

        Column(modifier.fillMaxWidth()) {
            bannerContent?.invoke()
            for (notice in page.notices) FormBanner(notice.title, notice.error)
            fileError?.let { FormBanner(it, error = true) }
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
            ) {
                itemsIndexed(rows, key = { index, row ->
                    when (row) {
                        is FormItem.SkillCard -> "skill:${row.preview.id}"
                        is FormItem.Field -> "field:${row.id}"
                        is FormItem.Picker -> "picker:${row.id}"
                        else -> index
                    }
                }) { index, row ->
                    FormCardRow(rows, index) {
                        when (row) {
                            is SkillDetailHeader -> SkillDetailHeading(row)
                            is FormItem.SkillCard -> SkillCard(row, onAction)
                            is FormItem.Section -> Text(
                                row.title, style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(start = 12.dp, top = 16.dp, bottom = 8.dp).semantics { heading() },
                            )
                            is FormItem.Notice -> Unit // Pinned above the list.
                            is FormItem.Archive -> archiveContent?.invoke(row)
                            is FormItem.Navigation -> FormHeader(row.title) {
                                ConsoleBarButton(R.drawable.ic_close, row.close.label, { onAction(row.close.id) }, row.close.enabled)
                            }
                            is FormItem.Badge -> FormBadge(row.title)
                            is FormItem.Text -> SelectionContainer {
                                FormLabel(row.title, row.detail, Modifier.fillMaxWidth().padding(16.dp), row.error)
                            }
                            is FormItem.Button -> FormActionRow(
                                row.title, row.detail, row.enabled, row.danger,
                            ) { onAction(row.id) }
                            is FormItem.Toggle -> FormToggle(row, onAction)
                            is FormItem.Field -> FormField(row, drafts.getValue(row.id), onEdit)
                            is FormItem.Picker -> FormPicker(row, onAction)
                            is FormItem.Link -> FormActionRow(row.title, icon = R.drawable.ic_open_in_new) {
                                if ((row.url.startsWith("https://") || row.url.startsWith("http://")) &&
                                    !Uri.parse(row.url).host.isNullOrEmpty()) onOpenUrl(row.url)
                            }
                            is FormItem.FileImport -> FormActionRow(row.title, enabled = row.enabled,
                                icon = R.drawable.ic_folder_outline) { requireNotNull(pick)(row) }
                            is FormItem.Share -> FormShare(row)
                            is FormItem.Document -> FormDocument(row)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun FormBadge(title: String, modifier: Modifier = Modifier) {
    Surface(modifier, shape = MaterialTheme.shapes.extraSmall,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant) {
        Text(title, Modifier.padding(horizontal = 6.dp, vertical = 2.dp), style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun FormHeader(title: String, closeButton: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.weight(1f).semantics { heading() })
        closeButton()
    }
}

@Composable
internal fun FormBanner(text: String, error: Boolean) {
    val colors = MaterialTheme.colorScheme
    Surface(
        color = if (error) colors.errorContainer else colors.secondaryContainer,
        contentColor = if (error) colors.onErrorContainer else colors.onSecondaryContainer,
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { liveRegion = LiveRegionMode.Polite },
    ) {
        Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(12.dp))
    }
}

// Draw one continuous card per section without composing every repository up front.
@Composable
private fun FormCardRow(rows: List<FormItem>, index: Int, content: @Composable () -> Unit) {
    fun boundary(row: FormItem?) = row == null || row is FormItem.Section || row is FormItem.Archive ||
        row is SkillDetailHeader || row is FormItem.SkillCard
    if (boundary(rows[index])) return content()
    val first = boundary(rows.getOrNull(index - 1))
    val last = boundary(rows.getOrNull(index + 1))
    val corner = MaterialTheme.shapes.large.topStart
    val top = if (first) corner else CornerSize(0.dp)
    val bottom = if (last) corner else CornerSize(0.dp)
    Surface(
        modifier = Modifier.fillMaxWidth(),
        color = ConsoleTheme.colors.cardSurface,
        contentColor = MaterialTheme.colorScheme.onSurface,
        shape = MaterialTheme.shapes.large.copy(top, top, bottom, bottom),
    ) {
        Column {
            content()
            if (!last) HorizontalDivider(Modifier.padding(start = 16.dp))
        }
    }
}

@Composable
internal fun FormLabel(
    title: String, detail: String, modifier: Modifier = Modifier, error: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    Column(modifier, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge, color = if (error) colors.error else colors.onSurface)
        if (detail.isNotEmpty()) Text(detail, style = MaterialTheme.typography.bodySmall,
            color = if (error) colors.error else colors.onSurfaceVariant)
    }
}

@Composable
internal fun FormActionRow(
    title: String,
    detail: String = "",
    enabled: Boolean = true,
    danger: Boolean = false,
    icon: Int? = null,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.38f)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FormLabel(title, detail, Modifier.weight(1f), danger)
        if (icon != null) Icon(painterResource(icon), null, Modifier.size(20.dp))
    }
}

@Composable
private fun FormToggle(item: FormItem.Toggle, onAction: (String) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(item.on, enabled = item.enabled, role = Role.Switch) { onAction(item.id) }
            .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        FormLabel(item.title, item.detail, Modifier.weight(1f).alpha(if (item.enabled) 1f else 0.38f))
        Switch(checked = item.on, onCheckedChange = null, enabled = item.enabled)
    }
}

@Composable
internal fun rememberFormDrafts(page: FormPage): Map<String, FieldDraft> {
    val drafts = mutableMapOf<String, FieldDraft>()
    val failure = LocalFormEditFailure.current
    for (field in page.items.filterIsInstance<FormItem.Field>()) key(field.id, field.input) {
        val draft = remember { FieldDraft(field, failure) }
        LaunchedEffect(page.token, field, failure) {
            // Wait for the IME, not for focus loss. A newer snapshot cancels this wait.
            snapshotFlow { draft.value.composition }.first { it == null }
            draft.reconcile(field, failure)
        }
        drafts[field.id] = draft
    }
    return drafts
}

internal class FieldDraft(field: FormItem.Field, private var failure: Int) {
    var value by mutableStateOf(TextFieldValue(field.value.orEmpty()))
        private set
    private var lastSentValue: String? = null
    private var hadValue = field.hasValue

    fun change(next: TextFieldValue, field: FormItem.Field, edit: (String, String) -> Unit) {
        val changed = next.text != value.text
        value = next
        if (changed) {
            if (field.input != FormFieldInput.PASSWORD) lastSentValue = next.text
            edit(field.id, next.text)
        }
    }

    fun reconcile(field: FormItem.Field, currentFailure: Int) {
        val failed = failure != currentFailure
        failure = currentFailure
        if (field.input == FormFieldInput.PASSWORD) {
            if (failed || (hadValue && !field.hasValue)) value = TextFieldValue()
            hadValue = field.hasValue
            return
        }
        val snapshot = requireNotNull(field.value)
        // An intermediate echo may acknowledge a keystroke older than our local draft.
        if (!failed && lastSentValue != null && lastSentValue != snapshot) return
        lastSentValue = null
        if (value.text != snapshot) value = value.copy(text = snapshot)
    }
}

@Composable
private fun FormField(item: FormItem.Field, draft: FieldDraft, onEdit: (String, String) -> Unit) {
    val password = item.input == FormFieldInput.PASSWORD
    val multiline = item.input == FormFieldInput.MULTILINE
    val keyboard = when (item.input) {
        FormFieldInput.NUMBER -> KeyboardType.Number
        FormFieldInput.URL -> KeyboardType.Uri
        FormFieldInput.PASSWORD -> KeyboardType.Password
        else -> KeyboardType.Text
    }
    fun change(value: TextFieldValue) = draft.change(value, item, onEdit)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)) {
        // An unfocused floating label would hide the saved-password hint.
        if (password) Text(item.title, style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(bottom = 4.dp))
        if (item.input == FormFieldInput.SEARCH) {
            ConsoleSearchField(draft.value, ::change, placeholder = item.title, enabled = item.enabled)
        } else OutlinedTextField(
            value = draft.value,
            onValueChange = ::change,
            enabled = item.enabled,
            label = if (password) null else { { Text(item.title) } },
            placeholder = if (password && item.hasValue) {
                { Text(stringResource(R.string.password_saved_hint)) }
            } else null,
            visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(keyboardType = keyboard, imeAction = when {
                multiline -> ImeAction.Default
                else -> ImeAction.Done
            }),
            singleLine = !multiline,
            minLines = if (multiline) 3 else 1,
            maxLines = if (multiline) 8 else 1,
            modifier = Modifier.fillMaxWidth().semantics { if (password) contentDescription = item.title },
        )
        if (password && draft.value.text.isNotEmpty()) {
            TextButton(enabled = item.enabled, onClick = { change(TextFieldValue()) }) {
                Text(stringResource(R.string.discard_unsaved_value))
            }
        }
        if (item.detail.isNotEmpty()) Text(item.detail, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
    }
}

@Composable
internal fun FormPicker(
    item: FormItem.Picker,
    onAction: (String) -> Unit,
    anchor: @Composable (selection: String, enabled: Boolean, open: () -> Unit) -> Unit = { selection, enabled, open ->
        FormActionRow(item.title, listOf(selection, item.detail).filter { it.isNotEmpty() }.joinToString("\n"),
            enabled, icon = R.drawable.ic_unfold_more, onClick = open)
    },
) {
    val enabled = item.enabled && item.options.isNotEmpty()
    var expanded by remember(item.id, enabled) { mutableStateOf(false) }
    val selection = item.options.firstOrNull { it.selected }?.label ?: stringResource(R.string.select_option)
    fun select(option: FormOption) {
        expanded = false
        onAction(option.id)
    }
    Box {
        anchor(selection, enabled) { expanded = true }
        if (item.options.size <= 6) {
            ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                for (option in item.options) ConsoleMenuItem(
                    text = { Text(option.label) },
                    trailingIcon = { if (option.selected) OptionCheckmark() },
                    modifier = Modifier.semantics { selected = option.selected },
                    onClick = { select(option) },
                )
            }
        } else if (expanded) {
            Dialog(onDismissRequest = { expanded = false }) {
                var query by remember { mutableStateOf(TextFieldValue()) }
                val options = remember(item.options, query.text) {
                    item.options.filter { it.label.contains(query.text, ignoreCase = true) }
                }
                ConsoleGroupCard(Modifier.imePadding()) {
                    FormHeader(item.title) {
                        ConsoleBarButton(R.drawable.ic_close, stringResource(R.string.close), { expanded = false })
                    }
                    ConsoleSearchField(
                        value = query, onValueChange = { query = it },
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                    )
                    LazyColumn {
                        items(options) { option ->
                            Row(
                                Modifier.fillMaxWidth().semantics { selected = option.selected }
                                    .clickable { select(option) }.heightIn(min = 48.dp).padding(horizontal = 16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(option.label, modifier = Modifier.weight(1f))
                                if (option.selected) OptionCheckmark()
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun OptionCheckmark() {
    Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
}

@Composable
private fun CopyTextButton(label: String, value: String, feedback: String) {
    val context = LocalContext.current
    var copied by remember(value) { mutableStateOf(false) }
    TextButton(onClick = {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(ClipData.newPlainText(label, value))
        copied = true
    }) { Text(if (copied) feedback else label) }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FormShare(item: FormItem.Share) {
    val context = LocalContext.current
    val share = stringResource(R.string.share_via)
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(item.title, style = MaterialTheme.typography.titleSmall)
        Surface(color = MaterialTheme.colorScheme.surfaceContainer, shape = MaterialTheme.shapes.small) {
            SelectionContainer {
                Text(item.value, Modifier.fillMaxWidth().padding(12.dp), style = MaterialTheme.typography.bodyMedium)
            }
        }
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            CopyTextButton(item.copy, item.value, item.copied)
            FilledTonalButton(onClick = {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, item.value)
                context.startActivity(Intent.createChooser(send, share))
            }) { Text(share) }
        }
    }
}

@Composable
private fun FormDocument(item: FormItem.Document) {
    Column(Modifier.fillMaxWidth().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(item.title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            CopyTextButton(item.copy, item.value, stringResource(R.string.copied))
        }
        SelectionContainer {
            Text(item.detail, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

private data class PendingFilePick(
    val instanceKey: String, val controlId: String, val maxBytes: Int, val tooLargeMessage: String,
)

@Composable
internal fun rememberScopedJsonFilePicker(
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onError: (String) -> Unit,
): (FormItem.FileImport) -> Unit {
    val context = LocalContext.current
    val currentInstanceKey by rememberUpdatedState(instanceKey)
    val edit by rememberUpdatedState(onEdit)
    val report by rememberUpdatedState(onError)
    val failed = stringResource(R.string.file_read_failed)
    return key(instanceKey) {
        val scope = rememberCoroutineScope()
        var pending by remember { mutableStateOf<PendingFilePick?>(null) }
        val picker = rememberLauncherForActivityResult(OpenDocument()) { uri ->
            val request = pending
            pending = null
            if (uri == null || request == null || request.instanceKey != currentInstanceKey) {
                return@rememberLauncherForActivityResult
            }
            scope.launch {
                val json = try {
                    withContext(Dispatchers.IO) { context.contentResolver.readJsonFile(uri, request.maxBytes) }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: FormJsonReader.TooLarge) {
                    if (request.instanceKey == currentInstanceKey) report(request.tooLargeMessage)
                    return@launch
                } catch (_: Exception) {
                    if (request.instanceKey == currentInstanceKey) report(failed)
                    return@launch
                }
                if (request.instanceKey == currentInstanceKey) edit(request.controlId, json)
            }
        }
        val launch: (FormItem.FileImport) -> Unit = { item ->
            pending = PendingFilePick(instanceKey, item.id, item.maxBytes, item.tooLarge)
            try {
                picker.launch(arrayOf("application/json", "text/plain", "*/*"))
            } catch (_: ActivityNotFoundException) {
                pending = null
                report(failed)
            }
        }
        launch
    }
}

private suspend fun ContentResolver.readJsonFile(uri: Uri, maxBytes: Int): String {
    require(uri.scheme == ContentResolver.SCHEME_CONTENT)
    query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
        val size = cursor.getColumnIndex(OpenableColumns.SIZE)
        if (size >= 0 && cursor.moveToFirst() && !cursor.isNull(size) && cursor.getLong(size) > maxBytes) {
            throw FormJsonReader.TooLarge()
        }
    }
    return requireNotNull(openInputStream(uri)).use { FormJsonReader.read(it, maxBytes) }
}

internal object FormJsonReader {
    class TooLarge : IOException()

    suspend fun read(input: InputStream, maxBytes: Int): String {
        val bytes = ByteArrayOutputStream()
        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
        var remaining = maxBytes.toLong()
        while (true) {
            currentCoroutineContext().ensureActive()
            val count = input.read(buffer, 0, minOf(buffer.size.toLong(), remaining + 1).toInt())
            if (count < 0) break
            if (count > remaining) throw TooLarge()
            bytes.write(buffer, 0, count)
            remaining -= count
        }
        return Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
    }
}
