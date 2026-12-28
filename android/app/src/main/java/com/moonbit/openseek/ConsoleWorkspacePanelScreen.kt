package com.moonbit.openseek

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.json.JSONException
import org.json.JSONObject

internal enum class WorkspaceTabKind(val webContent: Boolean) {
    FILES(true), CHANGES(true), SEARCH(true), GITHUB(false), JOBS(false), WORKFLOWS(false), FILE(true), DIFF(true);

    companion object {
        fun decode(kind: String) = requireNotNull(entries.find { it.name.lowercase() == kind })
    }
}

internal data class WorkspaceTab(
    val id: String, val label: String, val kind: WorkspaceTabKind,
    val active: Boolean, val closeable: Boolean, val closeAction: String?,
)

internal data class WorkspaceConfirmation(val title: String, val message: String, val actions: List<FormControl>)

internal data class WorkspacePanelState(
    val token: String, val title: String, val close: FormControl,
    val tabs: List<WorkspaceTab>, val launcher: List<FormControl>, val contentForm: FormPage?,
    val confirmation: WorkspaceConfirmation?,
) {
    companion object {
        fun decode(data: JSONObject?): WorkspacePanelState? = decodeSurfaceSnapshot(data) {
            val token = id("token")
            val content = getJSONArray("content")
            WorkspacePanelState(
                token = token, title = text("title"), close = getJSONObject("close").overlayControl(),
                tabs = objects("tabs") { tab ->
                    WorkspaceTab(
                        tab.id(), tab.text("label"), WorkspaceTabKind.decode(tab.text("kind")),
                        tab.bool("active"), tab.bool("closeable"), tab.nullableText("closeAction"),
                    )
                },
                launcher = objects("launcher") { it.overlayControl() },
                contentForm = if (content.length() == 0) null else requireNotNull(
                    FormPage.decode(JSONObject().put("token", token).put("items", content)),
                ),
                confirmation = optionalObject("confirmation")?.let { dialog ->
                    WorkspaceConfirmation(dialog.text("title"), dialog.text("message"), dialog.objects("actions") { it.overlayControl() })
                },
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
    webBarModifier: Modifier?,
    webOverlay: Boolean,
) {
    val toolbar: @Composable () -> Unit = {
        ConsoleTopBar(
            title = state.title.ifEmpty { stringResource(R.string.workspace_panel) },
            leading = {
                ConsoleBarButton(R.drawable.ic_close, state.close.label, { onAction(state.close.id) }, !webOverlay && state.close.enabled)
            },
            trailing = { if (state.launcher.isNotEmpty()) WorkspaceLauncher(state.launcher, !webOverlay, onAction) },
            belowTitle = { if (state.tabs.size > 1) WorkspaceTabs(state.tabs, !webOverlay, onAction) },
            contentModifier = webBarModifier ?: Modifier,
        )
    }
    if (webBarModifier != null) {
        toolbar()
    } else {
        Scaffold(topBar = toolbar, containerColor = MaterialTheme.colorScheme.background) { padding ->
            val body = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()
            val form = state.contentForm
            if (form != null) {
                ConsoleToolForm(form, instanceKey, onEdit, onAction, onOpenUrl, body, excludeNavigation = true)
            } else Box(body, contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.no_items), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun WorkspaceLauncher(controls: List<FormControl>, enabled: Boolean, onAction: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ConsoleBarButton(R.drawable.ic_add, stringResource(R.string.more_options), { expanded = true }, enabled)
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
private fun WorkspaceTabs(tabs: List<WorkspaceTab>, enabled: Boolean, onAction: (String) -> Unit) {
    Row(Modifier.selectableGroup().horizontalScroll(rememberScrollState(), enabled = enabled).padding(horizontal = 4.dp)) {
        for (tab in tabs) {
            val background = if (tab.active) MaterialTheme.colorScheme.primaryContainer else Color.Transparent
            Row(Modifier.background(background, MaterialTheme.shapes.small), verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.selectable(tab.active, enabled = enabled, role = Role.Tab) { onAction(tab.id) }
                        .heightIn(min = 48.dp).padding(horizontal = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(tab.label, style = MaterialTheme.typography.labelLarge,
                        fontWeight = if (tab.active) FontWeight.Bold else FontWeight.Normal)
                }
                if (tab.closeable && tab.closeAction != null) {
                    IconButton(enabled = enabled, onClick = { onAction(tab.closeAction) }) {
                        Icon(painterResource(R.drawable.ic_close), "${stringResource(R.string.close)} ${tab.label}", Modifier.size(16.dp))
                    }
                }
            }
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
internal fun WorkspaceConfirmationDialog(dialog: WorkspaceConfirmation, onAction: (String) -> Unit) {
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
