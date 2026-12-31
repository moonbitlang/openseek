package com.moonbit.openseek

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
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

internal data class WorkspaceSearch(
    val id: String,
    val placeholder: String,
    val value: String,
    val submit: FormControl,
)

internal data class WorkspaceConfirmation(val title: String, val message: String, val actions: List<FormControl>)

internal data class WorkspacePanelState(
    val token: String, val title: String, val close: FormControl,
    val tabs: List<WorkspaceTab>, val launcher: List<FormControl>, val contentForm: FormPage?,
    val confirmation: WorkspaceConfirmation?,
    val section: WorkspaceTabKind? = null,
    val badge: String? = null,
    val search: WorkspaceSearch? = null,
) {
    val activeSection: WorkspaceTabKind
        get() = section
            ?: tabs.firstOrNull { it.active }?.kind
            ?: launcher.firstOrNull { it.selected }?.id?.let { id ->
                WorkspaceTabKind.entries.find { it.name.lowercase() == id }
            }
            ?: WorkspaceTabKind.FILES

    companion object {
        fun decode(data: JSONObject?): WorkspacePanelState? = decodeSurfaceSnapshot(data) {
            val token = id("token")
            val content = getJSONArray("content")
            val section = if (has("section")) nullableText("section")?.let(WorkspaceTabKind::decode) else null
            val badge = if (has("badge")) nullableText("badge")?.takeIf { it.isNotEmpty() } else null
            val search = if (has("search")) optionalObject("search")?.let { s ->
                WorkspaceSearch(
                    id = s.id(),
                    placeholder = s.text("placeholder"),
                    value = s.text("value"),
                    submit = s.getJSONObject("submit").overlayControl(),
                )
            } else null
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
                section = section,
                badge = badge,
                search = search,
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
    editFailures: Int = 0,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    onOpenUrl: (String) -> Unit,
    webBarModifier: Modifier?,
    webOverlay: Boolean,
) {
    val toolbar: @Composable () -> Unit = {
        ConsoleWorkspaceTopBar(
            state = state,
            instanceKey = instanceKey,
            editFailures = editFailures,
            controlsEnabled = !webOverlay,
            onEdit = onEdit,
            onAction = onAction,
            contentModifier = webBarModifier
                ?: Modifier.windowInsetsPadding(
                    WindowInsets.systemBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top),
                ),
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
private fun ConsoleWorkspaceTopBar(
    state: WorkspacePanelState,
    instanceKey: String,
    editFailures: Int,
    controlsEnabled: Boolean,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    contentModifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val active = state.activeSection
    val isSearch = active == WorkspaceTabKind.SEARCH
    val search = state.search
    val sections = remember(state.launcher) { state.launcher.filter { it.id != "search" } }
    val searchControl = remember(state.launcher) { state.launcher.firstOrNull { it.id == "search" } }
    val displayTitle = state.title.ifEmpty { stringResource(R.string.workspace_panel) }
    val currentOnEdit by rememberUpdatedState(onEdit)
    val currentOnAction by rememberUpdatedState(onAction)
    val focusManager = LocalFocusManager.current
    val searchFocusRequester = remember { FocusRequester() }
    var searchValue by remember(instanceKey) {
        val initial = search?.value.orEmpty()
        mutableStateOf(TextFieldValue(initial, TextRange(initial.length)))
    }
    var lastSentSearch by remember(instanceKey) { mutableStateOf<String?>(null) }

    LaunchedEffect(editFailures) {
        if (editFailures > 0) {
            lastSentSearch = null
            val remote = search?.value.orEmpty()
            searchValue = TextFieldValue(remote, TextRange(remote.length))
        }
    }

    LaunchedEffect(search?.value) {
        val remote = search?.value ?: return@LaunchedEffect
        if (lastSentSearch != null && lastSentSearch != remote) return@LaunchedEffect
        lastSentSearch = null
        if (searchValue.text != remote) {
            searchValue = searchValue.copy(text = remote, selection = TextRange(remote.length))
        }
    }

    LaunchedEffect(isSearch, search != null) {
        if (isSearch && search != null && controlsEnabled) {
            runCatching { searchFocusRequester.requestFocus() }
        }
    }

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
            // Strictly single-row 48dp header: section switcher swaps in-place with workspace search.
            if (isSearch && search != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .padding(start = 4.dp, end = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    ConsoleBarButton(
                        icon = R.drawable.ic_arrow_back,
                        description = state.close.label.ifEmpty { stringResource(R.string.back) },
                        onClick = { currentOnAction(state.close.id) },
                        enabled = controlsEnabled && state.close.enabled,
                    )
                    Surface(
                        shape = CircleShape,
                        color = colors.surfaceContainerHigh,
                        modifier = Modifier
                            .weight(1f)
                            .height(36.dp),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(start = 12.dp, end = if (searchValue.text.isNotEmpty()) 4.dp else 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(
                                painter = painterResource(R.drawable.ic_search),
                                contentDescription = null,
                                tint = colors.onSurfaceVariant,
                                modifier = Modifier.size(16.dp),
                            )
                            Box(
                                modifier = Modifier.weight(1f),
                                contentAlignment = Alignment.CenterStart,
                            ) {
                                if (searchValue.text.isEmpty() && search.placeholder.isNotEmpty()) {
                                    Text(
                                        text = search.placeholder,
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = colors.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                BasicTextField(
                                    value = searchValue,
                                    onValueChange = { next ->
                                        val changed = next.text != searchValue.text
                                        searchValue = next
                                        if (changed) {
                                            lastSentSearch = next.text
                                            currentOnEdit(search.id, next.text)
                                        }
                                    },
                                    enabled = controlsEnabled,
                                    singleLine = true,
                                    textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                                    cursorBrush = SolidColor(colors.primary),
                                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                                    keyboardActions = KeyboardActions(
                                        onSearch = {
                                            if (search.submit.enabled) currentOnAction(search.submit.id)
                                            focusManager.clearFocus()
                                        },
                                    ),
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .focusRequester(searchFocusRequester)
                                        .semantics { contentDescription = search.placeholder },
                                )
                            }
                            if (controlsEnabled && searchValue.text.isNotEmpty()) {
                                Box(
                                    modifier = Modifier
                                        .size(28.dp)
                                        .clip(CircleShape)
                                        .clickable(role = Role.Button) {
                                            searchValue = TextFieldValue()
                                            lastSentSearch = ""
                                            currentOnEdit(search.id, "")
                                            runCatching { searchFocusRequester.requestFocus() }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        painter = painterResource(R.drawable.ic_close),
                                        contentDescription = stringResource(R.string.clear_search),
                                        tint = colors.onSurfaceVariant,
                                        modifier = Modifier.size(15.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                Layout(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .padding(horizontal = 4.dp),
                    content = {
                        Row {
                            ConsoleBarButton(
                                icon = R.drawable.ic_arrow_back,
                                description = state.close.label.ifEmpty { stringResource(R.string.back) },
                                onClick = { currentOnAction(state.close.id) },
                                enabled = controlsEnabled && state.close.enabled,
                            )
                        }
                        Row {
                            if (!isSearch && searchControl != null) {
                                ConsoleBarButton(
                                    icon = R.drawable.ic_search,
                                    description = searchControl.label,
                                    onClick = { currentOnAction(searchControl.id) },
                                    enabled = controlsEnabled && searchControl.enabled,
                                )
                            }
                        }
                        if (isSearch || sections.isEmpty()) {
                            Text(
                                text = displayTitle,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        } else {
                            WorkspaceSectionSwitcher(
                                title = displayTitle,
                                badge = state.badge,
                                active = active,
                                controls = sections,
                                enabled = controlsEnabled,
                                onAction = currentOnAction,
                            )
                        }
                    },
                ) { children, constraints ->
                    val loose = constraints.copy(minWidth = 0, minHeight = 0)
                    val start = children[0].measure(loose)
                    val end = children[1].measure(loose)
                    val width = constraints.maxWidth
                    val inset = maxOf(start.width, end.width) + 4.dp.roundToPx()
                    val center = children[2].measure(loose.copy(maxWidth = (width - 2 * inset).coerceAtLeast(0)))
                    val height = maxOf(constraints.minHeight, start.height, end.height, center.height)
                    layout(width, height) {
                        start.placeRelative(0, (height - start.height) / 2)
                        end.placeRelative(width - end.width, (height - end.height) / 2)
                        center.placeRelative((width - center.width) / 2, (height - center.height) / 2)
                    }
                }
            }
            HorizontalDivider(color = colors.outlineVariant)
        }
    }
}

@Composable
private fun WorkspaceBadgePill(text: String) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.primary,
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall.copy(
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.SemiBold,
            ),
            maxLines = 1,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp),
        )
    }
}

@Composable
private fun WorkspaceSectionSwitcher(
    title: String,
    badge: String?,
    active: WorkspaceTabKind,
    controls: List<FormControl>,
    enabled: Boolean,
    onAction: (String) -> Unit,
) {
    var expanded by remember { mutableStateOf(false) }
    val activeId = active.name.lowercase()
    val displayBadge = badge ?: controls.firstOrNull { it.selected || it.id == activeId }?.badge
    Box {
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .clickable(enabled = enabled, role = Role.Button) { expanded = true }
                .heightIn(min = 40.dp)
                .padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            if (!displayBadge.isNullOrEmpty()) {
                WorkspaceBadgePill(displayBadge)
            }
            Icon(
                painter = painterResource(R.drawable.ic_chevron_right),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(16.dp).rotate(90f),
            )
        }
        ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }) {
            for (control in controls) {
                val isSelected = control.selected || control.id == activeId
                val itemBadge = control.badge
                ConsoleMenuItem(
                    text = {
                        Text(
                            text = control.label,
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        )
                    },
                    enabled = control.enabled,
                    icon = when (control.id) {
                        "files" -> R.drawable.ic_folder_outline
                        "changes" -> R.drawable.ic_edit_square
                        "github" -> R.drawable.ic_git_branch
                        "jobs" -> R.drawable.ic_schedule
                        "workflows" -> R.drawable.ic_grid
                        else -> null
                    },
                    trailingIcon = if (!itemBadge.isNullOrEmpty() || isSelected) {
                        {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                if (!itemBadge.isNullOrEmpty()) {
                                    WorkspaceBadgePill(itemBadge)
                                }
                                if (isSelected) {
                                    Icon(
                                        painter = painterResource(R.drawable.ic_check),
                                        contentDescription = null,
                                        tint = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                            }
                        }
                    } else null,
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
