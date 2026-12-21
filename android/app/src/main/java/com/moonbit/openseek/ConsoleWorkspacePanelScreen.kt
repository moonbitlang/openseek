package com.moonbit.openseek

import android.util.Base64
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject

internal enum class WorkspaceTabKind { FILES, CHANGES, SEARCH, GITHUB, JOBS, WORKFLOWS, FILE, DIFF }

internal data class WorkspaceTab(
    val id: String, val label: String, val kind: WorkspaceTabKind,
    val active: Boolean, val closeable: Boolean, val closeAction: String?,
)

internal enum class WorkspaceViewerKind { CODE, MARKDOWN, DIFF, IMAGE, BINARY }

internal data class WorkspaceViewer(
    val kind: WorkspaceViewerKind, val path: String, val language: String?, val content: String?,
    val truncated: Boolean, val editable: Boolean, val dirty: Boolean, val conflict: String?,
    val saveAction: FormControl?, val previewAction: FormControl?,
    val shareAction: FormControl?, val downloadAction: FormControl?,
)

internal data class WorkspaceConfirmation(val title: String, val message: String, val actions: List<FormControl>)

internal data class WorkspacePanelState(
    val token: String, val title: String, val close: FormControl,
    val tabs: List<WorkspaceTab>, val launcher: List<FormControl>, val contentForm: FormPage?,
    val viewer: WorkspaceViewer?, val confirmation: WorkspaceConfirmation?,
) {
    companion object {
        fun decode(data: JSONObject?): WorkspacePanelState? = decodeSurfaceSnapshot(data) {
            val token = id("token")
            val content = getJSONArray("content")
            WorkspacePanelState(
                token = token, title = text("title"), close = getJSONObject("close").overlayControl(),
                tabs = objects("tabs") { tab ->
                    val kind = tab.text("kind")
                    WorkspaceTab(
                        tab.id(), tab.text("label"), requireNotNull(WorkspaceTabKind.entries.find { it.name.lowercase() == kind }),
                        tab.bool("active"), tab.bool("closeable"), tab.nullableText("closeAction"),
                    )
                },
                launcher = objects("launcher") { it.overlayControl() },
                contentForm = if (content.length() == 0) null else requireNotNull(
                    FormPage.decode(JSONObject().put("token", token).put("items", content)),
                ),
                viewer = optionalObject("viewer")?.let(::decodeViewer),
                confirmation = optionalObject("confirmation")?.let { dialog ->
                    WorkspaceConfirmation(dialog.text("title"), dialog.text("message"), dialog.objects("actions") { it.overlayControl() })
                },
            )
        }

        private fun decodeViewer(obj: JSONObject): WorkspaceViewer = with(obj) {
            val kind = text("kind")
            WorkspaceViewer(
                kind = requireNotNull(WorkspaceViewerKind.entries.find { it.name.lowercase() == kind }),
                path = text("path"), language = nullableText("language"), content = nullableText("content"),
                truncated = bool("truncated"), editable = bool("editable"), dirty = bool("dirty"),
                conflict = nullableText("conflict"), saveAction = optionalObject("saveAction")?.overlayControl(),
                previewAction = optionalObject("previewAction")?.overlayControl(),
                shareAction = optionalObject("shareAction")?.overlayControl(),
                downloadAction = optionalObject("downloadAction")?.overlayControl(),
            )
        }
    }
}

internal inline fun <T> decodeSurfaceSnapshot(data: JSONObject?, decode: JSONObject.() -> T): T? {
    if (data == null) return null
    return try {
        data.id("presentationId")
        data.decode()
    } catch (_: JSONException) {
        null
    } catch (_: ClassCastException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: IllegalStateException) {
        null // Unknown overlay control kind.
    }
}

@Composable
internal fun ConsoleWorkspacePanelOverlay(
    state: WorkspacePanelState,
    instanceKey: String,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    onOpenUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
    wideLayout: Boolean = false,
) {
    key(instanceKey) {
        Scaffold(
            modifier = modifier,
            containerColor = MaterialTheme.colorScheme.background,
            topBar = {
                ConsoleTopBar(
                    title = state.title.ifEmpty { stringResource(R.string.workspace_panel) },
                    leading = {
                        ConsoleBarButton(R.drawable.ic_close, state.close.label, { onAction(state.close.id) }, state.close.enabled)
                    },
                    trailing = { if (state.launcher.isNotEmpty()) WorkspaceLauncher(state.launcher, onAction) },
                    belowTitle = { WorkspaceTabs(state.tabs, onAction) },
                )
            },
        ) { padding ->
            val body = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()
            val form = state.contentForm
            val viewer = state.viewer
            when {
                form != null && viewer != null && wideLayout -> Row(body) {
                    ConsoleToolForm(form, instanceKey, onEdit, onAction, onOpenUrl, Modifier.width(320.dp), excludeNavigation = true)
                    VerticalDivider()
                    WorkspaceViewerPane(viewer, state.token, onEdit, onAction, Modifier.weight(1f))
                }
                viewer != null -> BoxWithConstraints(body) {
                    val formHeight = maxHeight / 3
                    Column(Modifier.fillMaxSize()) {
                        if (form != null) {
                            ConsoleToolForm(form, instanceKey, onEdit, onAction, onOpenUrl,
                                Modifier.heightIn(max = formHeight), excludeNavigation = true)
                            HorizontalDivider()
                        }
                        WorkspaceViewerPane(viewer, state.token, onEdit, onAction, Modifier.weight(1f))
                    }
                }
                form != null -> ConsoleToolForm(form, instanceKey, onEdit, onAction, onOpenUrl, body, excludeNavigation = true)
                else -> Box(body, contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.no_items), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        state.confirmation?.let { WorkspaceConfirmationDialog(it, onAction) }
    }
}

@Composable
private fun WorkspaceLauncher(controls: List<FormControl>, onAction: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ConsoleBarButton(R.drawable.ic_add, stringResource(R.string.more_options), { expanded = true })
        ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }) {
            for (control in controls) ConsoleMenuItem(
                text = { Text(control.label) }, enabled = control.enabled,
                icon = when (control.id) {
                    "files" -> R.drawable.ic_folder_outline
                    "changes" -> R.drawable.ic_edit_square
                    "search" -> R.drawable.ic_search
                    "github" -> R.drawable.ic_git_branch
                    "jobs" -> R.drawable.ic_schedule
                    "workflows" -> R.drawable.ic_grid
                    else -> null
                },
                onClick = {
                    expanded = false
                    onAction(control.id)
                },
            )
        }
    }
}

@Composable
private fun WorkspaceTabs(tabs: List<WorkspaceTab>, onAction: (String) -> Unit) {
    Row(Modifier.selectableGroup().horizontalScroll(rememberScrollState()).padding(horizontal = 4.dp)) {
        for (tab in tabs) {
            val background = if (tab.active) MaterialTheme.colorScheme.primaryContainer else Color.Transparent
            Row(Modifier.background(background, MaterialTheme.shapes.small), verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.selectable(tab.active, role = Role.Tab) { onAction(tab.id) }
                        .heightIn(min = 48.dp).padding(horizontal = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(tab.label, style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (tab.active) FontWeight.Bold else FontWeight.Normal)
                }
                if (tab.closeable && tab.closeAction != null) {
                    IconButton(onClick = { onAction(tab.closeAction) }) {
                        Icon(painterResource(R.drawable.ic_close), "${stringResource(R.string.close)} ${tab.label}", Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun WorkspaceViewerPane(
    viewer: WorkspaceViewer,
    token: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    modifier: Modifier,
) {
    key(viewer.path, viewer.kind) {
        Column(modifier.fillMaxSize()) {
            if (viewer.kind == WorkspaceViewerKind.BINARY) {
                ConsoleGroupCard(Modifier.padding(16.dp)) { ViewerHeader(viewer, onAction) }
            } else {
                ViewerHeader(viewer, onAction)
                HorizontalDivider()
            }
            viewer.conflict?.let { FormBanner(it, error = true) }
            if (viewer.truncated) FormBanner("File preview truncated.", error = false)
            when (viewer.kind) {
                WorkspaceViewerKind.CODE, WorkspaceViewerKind.MARKDOWN -> {
                    val content = viewer.content.orEmpty()
                    if (viewer.editable) {
                        SurfaceTextInput(token, content, { onEdit("editContent", it) }) { value, change ->
                            OutlinedTextField(
                                value = value, onValueChange = change,
                                textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                                modifier = Modifier.fillMaxSize().padding(12.dp),
                            )
                        }
                    } else ViewerText(content, diff = false)
                }
                WorkspaceViewerKind.DIFF -> ViewerText(viewer.content.orEmpty(), diff = true)
                WorkspaceViewerKind.IMAGE -> viewer.content?.let { ViewerImage(it, viewer.path) }
                WorkspaceViewerKind.BINARY -> Unit // The file card contains the available actions.
            }
        }
    }
}

@Composable
private fun ViewerHeader(viewer: WorkspaceViewer, onAction: (String) -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(viewer.path, Modifier.weight(1f).horizontalScroll(rememberScrollState()),
            style = MaterialTheme.typography.titleSmall, maxLines = 1)
        viewer.language?.let {
            Surface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.surfaceContainer) {
                Text(it, Modifier.padding(horizontal = 8.dp, vertical = 4.dp), style = MaterialTheme.typography.labelMedium)
            }
        }
    }
    val actions = listOfNotNull(viewer.previewAction, viewer.shareAction, viewer.downloadAction)
    if (viewer.saveAction != null || actions.isNotEmpty()) {
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp)) {
            viewer.saveAction?.let { save ->
                Button(enabled = save.enabled && viewer.dirty, onClick = { onAction(save.id) }) { Text(save.label) }
            }
            for (action in actions) SurfaceActionButton(action, onAction)
        }
    }
}

@Composable
private fun ViewerText(content: String, diff: Boolean) {
    SelectionContainer {
        val modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState())
            .horizontalScroll(rememberScrollState()).padding(12.dp)
        val style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace)
        if (diff) {
            val added = ConsoleTheme.colors.success
            val removed = MaterialTheme.colorScheme.error
            val accent = ConsoleTheme.colors.avatarForeground
            val lines = remember(content, added, removed, accent) {
                buildAnnotatedString {
                    content.lineSequence().forEachIndexed { index, line ->
                        if (index > 0) append('\n')
                        val tint = when {
                            line.startsWith("+") -> added
                            line.startsWith("-") -> removed
                            line.startsWith("@@") -> accent
                            else -> null
                        }
                        if (tint == null) append(line)
                        else withStyle(SpanStyle(color = tint, background = tint.copy(alpha = 0.10f))) { append(line) }
                    }
                }
            }
            Text(lines, modifier, style = style, softWrap = false)
        } else Text(content, modifier, style = style, softWrap = false)
    }
}

@Composable
private fun ViewerImage(source: String, path: String) = key(source) {
    var failed by remember { mutableStateOf(false) }
    val model: Any? = when {
        source.startsWith("https://") -> source
        source.startsWith("data:image/") && source.contains(";base64,") -> produceState<ByteArray?>(null) {
            try {
                value = withContext(Dispatchers.Default) {
                    Base64.decode(source.substringAfter(";base64,"), Base64.DEFAULT)
                }
            } catch (_: IllegalArgumentException) {
                failed = true
            }
        }.value
        else -> {
            failed = true
            null
        }
    }
    if (failed) FormBanner(stringResource(R.string.file_read_failed), error = true)
    else if (model != null) AsyncImage(model, path, Modifier.fillMaxSize(), onError = { failed = true })
}

// Snapshot tokens rotate on edits. Keep the field (including IME composition) keyed to its owner,
// and don't replace a newer local edit with an intermediate echo from the shared layer.
@Composable
internal fun SurfaceTextInput(
    token: String,
    text: String,
    onEdit: (String) -> Unit,
    field: @Composable (TextFieldValue, (TextFieldValue) -> Unit) -> Unit,
) {
    val failure = LocalFormEditFailure.current
    var value by remember { mutableStateOf(TextFieldValue(text)) }
    var pending by remember(failure) { mutableStateOf<String?>(null) }
    LaunchedEffect(token, text, failure) {
        snapshotFlow { value.composition }.first { it == null }
        if (pending == null || pending == text) {
            pending = null
            if (value.text != text) value = value.copy(text = text)
        }
    }
    field(value) { next ->
        val changed = next.text != value.text
        value = next
        if (changed) {
            pending = next.text
            onEdit(next.text)
        }
    }
}

@Composable
internal fun SurfaceActionButton(control: FormControl, onAction: (String) -> Unit) {
    TextButton(
        enabled = control.enabled, onClick = { onAction(control.id) },
        colors = ButtonDefaults.textButtonColors(
            contentColor = if (control.danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
        ),
    ) { Text(control.label) }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WorkspaceConfirmationDialog(dialog: WorkspaceConfirmation, onAction: (String) -> Unit) {
    AlertDialog(
        // The wire supplies opaque choices, not a separate dismiss action.
        onDismissRequest = {},
        title = { Text(dialog.title) },
        text = { Text(dialog.message, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = {
            FlowRow(horizontalArrangement = Arrangement.End) {
                for (action in dialog.actions) SurfaceActionButton(action, onAction)
            }
        },
    )
}
