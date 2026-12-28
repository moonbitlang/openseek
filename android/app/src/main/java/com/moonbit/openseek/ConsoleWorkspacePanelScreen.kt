package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
    val activeKind: WorkspaceTabKind?
        get() = tabs.firstOrNull { it.active }?.kind

    val searchControl: FormControl?
        get() = if (activeKind == WorkspaceTabKind.SEARCH) null else launcher.firstOrNull { it.id == "search" }

    val overflowControls: List<FormControl>
        get() = launcher.filter { it.id != "search" }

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
    val topInset = webBarModifier
        ?: Modifier.windowInsetsPadding(
            WindowInsets.systemBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top),
        )
    val toolbar: @Composable () -> Unit = {
        WorkspaceTopBar(
            state = state,
            controlsEnabled = !webOverlay,
            onAction = onAction,
            contentModifier = topInset,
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
private fun WorkspaceTopBar(
    state: WorkspacePanelState,
    controlsEnabled: Boolean,
    onAction: (String) -> Unit,
    contentModifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        color = ConsoleTheme.colors.groupedBackground,
        contentColor = colors.onSurface,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
                .then(contentModifier),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 48.dp)
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ConsoleBarButton(
                    icon = R.drawable.ic_arrow_back,
                    description = state.close.label.ifEmpty { stringResource(R.string.back) },
                    onClick = { onAction(state.close.id) },
                    enabled = controlsEnabled && state.close.enabled,
                )

                Text(
                    text = state.title.ifEmpty { stringResource(R.string.workspace_panel) },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 4.dp),
                )

                val search = state.searchControl
                if (search != null) {
                    ConsoleBarButton(
                        icon = R.drawable.ic_search,
                        description = search.label,
                        onClick = { onAction(search.id) },
                        enabled = controlsEnabled && search.enabled,
                    )
                }

                if (state.overflowControls.isNotEmpty()) {
                    WorkspaceOverflowMenu(
                        controls = state.overflowControls,
                        activeKind = state.activeKind,
                        enabled = controlsEnabled,
                        onAction = onAction,
                    )
                }
            }
            HorizontalDivider(color = colors.outlineVariant)
        }
    }
}

@Composable
private fun WorkspaceOverflowMenu(
    controls: List<FormControl>,
    activeKind: WorkspaceTabKind?,
    enabled: Boolean,
    onAction: (String) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    val activeId = activeKind?.name?.lowercase()
    Box {
        ConsoleBarButton(R.drawable.ic_more_vertical, stringResource(R.string.more_options), { expanded = true }, enabled)
        ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }) {
            for (control in controls) {
                val isSelected = control.id == activeId
                ConsoleMenuItem(
                    text = {
                        Text(
                            text = control.label,
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        )
                    },
                    enabled = enabled && control.enabled,
                    icon = if (isSelected) {
                        R.drawable.ic_check
                    } else {
                        when (control.id) {
                            "files" -> R.drawable.ic_folder_outline
                            "changes" -> R.drawable.ic_edit_square
                            "github" -> R.drawable.ic_git_branch
                            "jobs" -> R.drawable.ic_schedule
                            "workflows" -> R.drawable.ic_grid
                            else -> null
                        }
                    },
                    onClick = {
                        expanded = false
                        onAction(control.id)
                    },
                )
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
