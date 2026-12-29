package com.moonbit.openseek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal data class ConsoleDocumentState(
    val token: String,
    val file: String,
    val title: String,
    val close: FormControl,
    val loading: Boolean,
    val tools: Tools?,
) {
    data class Paging(
        val id: String,
        val label: String,
        val current: Int,
        val total: Int,
        val previous: FormControl,
        val next: FormControl,
    )

    data class Search(
        val id: String,
        val label: String,
        val value: String,
        val count: String,
        val previous: FormControl,
        val next: FormControl,
    )

    data class Zoom(
        val zoomOut: FormControl,
        val zoomIn: FormControl,
        val reset: FormControl,
        val fit: FormControl,
        val zoom: Int,
        val fitWidth: Boolean,
    )

    data class Tools(
        val version: String,
        val zoom: Zoom?,
        val paging: Paging?,
        val search: Search?,
        val extra: List<FormControl>,
        val warning: String?,
    )

    companion object {
        fun decode(data: JSONObject?): ConsoleDocumentState? = decodeSurfaceSnapshot(data) {
            val token = id("token")
            val file = text("file")
            val title = text("title")
            val close = getJSONObject("close").overlayControl()
            val loading = has("loading") && !isNull("loading") && bool("loading")
            val tools = if (loading) null else Tools(
                version = text("version"),
                zoom = if (has("zoomOut") && !isNull("zoomOut")) Zoom(
                    zoomOut = getJSONObject("zoomOut").overlayControl(),
                    zoomIn = getJSONObject("zoomIn").overlayControl(),
                    reset = getJSONObject("reset").overlayControl(),
                    fit = getJSONObject("fit").overlayControl(),
                    zoom = get("zoom") as Int,
                    fitWidth = bool("fitWidth"),
                ) else null,
                paging = if (has("paging")) optionalObject("paging")?.let { p ->
                    Paging(
                        id = p.id(),
                        label = p.text("label"),
                        current = p.get("current") as Int,
                        total = p.get("total") as Int,
                        previous = p.getJSONObject("previous").overlayControl(),
                        next = p.getJSONObject("next").overlayControl(),
                    )
                } else null,
                search = if (has("search")) optionalObject("search")?.let { s ->
                    Search(
                        id = s.id(),
                        label = s.text("label"),
                        value = s.text("value"),
                        count = s.text("count"),
                        previous = s.getJSONObject("previous").overlayControl(),
                        next = s.getJSONObject("next").overlayControl(),
                    )
                } else null,
                extra = objects("extra") { it.overlayControl() },
                warning = if (has("warning")) nullableText("warning") else null,
            )
            ConsoleDocumentState(
                token = token,
                file = file,
                title = title,
                close = close,
                loading = loading,
                tools = tools,
            )
        }
    }
}

internal enum class DocumentBarMode { READING, SEARCHING }

@Composable
internal fun ConsoleDocumentBarOverlay(
    state: ConsoleDocumentState,
    editFailures: Int,
    webOverlay: Boolean,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    contentModifier: Modifier = Modifier,
) {
    val tools = state.tools
    var mode by remember(state.file, tools?.version) {
        mutableStateOf(
            if (tools?.search?.value?.isNotEmpty() == true) DocumentBarMode.SEARCHING
            else DocumentBarMode.READING,
        )
    }
    var searchText by remember(state.file, tools?.version) {
        mutableStateOf(tools?.search?.value.orEmpty())
    }
    var menuOpen by remember(state.file, tools?.version) { mutableStateOf(false) }
    var warningDialogOpen by remember(state.file, tools?.version) { mutableStateOf(false) }
    val searchFocusRequester = remember { FocusRequester() }

    LaunchedEffect(editFailures) {
        if (editFailures > 0) {
            searchText = tools?.search?.value.orEmpty()
        }
    }

    LaunchedEffect(tools?.search) {
        if (tools?.search == null && mode == DocumentBarMode.SEARCHING) {
            mode = DocumentBarMode.READING
        }
    }

    LaunchedEffect(tools?.search?.value) {
        val remote = tools?.search?.value
        if (remote != null && mode != DocumentBarMode.SEARCHING) {
            searchText = remote
        }
    }

    fun switchMode(next: DocumentBarMode) {
        if (tools == null) return
        if (next == DocumentBarMode.SEARCHING && tools.search == null) return
        if (mode == DocumentBarMode.SEARCHING && next != DocumentBarMode.SEARCHING) {
            val search = tools.search
            if (search != null && (searchText.isNotEmpty() || search.value.isNotEmpty())) {
                searchText = ""
                onEdit(search.id, "")
            }
        }
        mode = next
    }

    BackHandler(enabled = !webOverlay && mode == DocumentBarMode.SEARCHING) {
        switchMode(DocumentBarMode.READING)
    }

    LaunchedEffect(mode) {
        if (mode == DocumentBarMode.SEARCHING) {
            runCatching { searchFocusRequester.requestFocus() }
        }
    }

    val colors = MaterialTheme.colorScheme
    val controlsEnabled = !webOverlay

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
            // Strictly single-row header: reading actions swap in-place with search.
            if (tools != null && mode == DocumentBarMode.SEARCHING && tools.search != null) {
                val search = tools.search
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .padding(start = 12.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .height(36.dp)
                            .background(colors.surfaceContainerHigh, RoundedCornerShape(18.dp))
                            .padding(horizontal = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(
                            painter = painterResource(R.drawable.ic_search),
                            contentDescription = null,
                            tint = colors.onSurfaceVariant,
                            modifier = Modifier.size(16.dp),
                        )
                        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                            if (searchText.isEmpty()) {
                                Text(
                                    text = search.label,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.onSurfaceVariant,
                                    maxLines = 1,
                                )
                            }
                            BasicTextField(
                                value = searchText,
                                onValueChange = { next ->
                                    searchText = next
                                    onEdit(search.id, next)
                                },
                                enabled = controlsEnabled,
                                singleLine = true,
                                textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                                cursorBrush = SolidColor(colors.primary),
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                                keyboardActions = KeyboardActions(
                                    onSearch = {
                                        if (search.next.enabled) onAction(search.next.id)
                                    },
                                ),
                                modifier = Modifier.fillMaxWidth().focusRequester(searchFocusRequester),
                            )
                        }
                        if (search.count.isNotEmpty()) {
                            Text(
                                text = search.count,
                                style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                                color = colors.onSurfaceVariant,
                                maxLines = 1,
                            )
                        }
                    }

                    IconButton(
                        onClick = { onAction(search.previous.id) },
                        enabled = controlsEnabled && search.previous.enabled,
                    ) {
                        Icon(
                            painter = painterResource(R.drawable.ic_arrow_down),
                            contentDescription = search.previous.label,
                            modifier = Modifier.size(20.dp).rotate(180f),
                        )
                    }
                    IconButton(
                        onClick = { onAction(search.next.id) },
                        enabled = controlsEnabled && search.next.enabled,
                    ) {
                        Icon(
                            painter = painterResource(R.drawable.ic_arrow_down),
                            contentDescription = search.next.label,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    ConsoleBarButton(
                        icon = R.drawable.ic_check,
                        description = stringResource(R.string.done),
                        onClick = { switchMode(DocumentBarMode.READING) },
                        enabled = controlsEnabled,
                    )
                }
            } else {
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
                        text = state.title,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).padding(horizontal = 4.dp),
                    )

                    if (tools == null) {
                        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                        }
                    } else {
                        if (tools.search != null) {
                            ConsoleBarButton(
                                icon = R.drawable.ic_search,
                                description = tools.search.label,
                                onClick = { switchMode(DocumentBarMode.SEARCHING) },
                                enabled = controlsEnabled,
                            )
                        }
                        val hasMenu = tools.zoom != null || tools.extra.isNotEmpty() || !tools.warning.isNullOrEmpty()
                        if (hasMenu) {
                            Box {
                                ConsoleBarButton(
                                    icon = R.drawable.ic_more_vertical,
                                    description = stringResource(R.string.more_options),
                                    onClick = { menuOpen = true },
                                    enabled = controlsEnabled,
                                )
                                ConsoleDropdownMenu(menuOpen, onDismissRequest = { menuOpen = false }) {
                                    val zoom = tools.zoom
                                    val viewExtras = tools.extra.filter { documentExtraGroup(it.id) == DocumentExtraGroup.VIEW }
                                    val semanticExtras = tools.extra.filter { documentExtraGroup(it.id) == DocumentExtraGroup.SEMANTIC }
                                    val reviewExtras = tools.extra.filter { documentExtraGroup(it.id) == DocumentExtraGroup.REVIEW }
                                    val fileExtras = tools.extra.filter { documentExtraGroup(it.id) == DocumentExtraGroup.FILE }
                                    var wroteSection = false
                                    if (zoom != null) {
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(horizontal = 8.dp, vertical = 2.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            IconButton(
                                                onClick = { onAction(zoom.zoomOut.id) },
                                                enabled = controlsEnabled && zoom.zoomOut.enabled,
                                            ) {
                                                Icon(
                                                    painter = painterResource(R.drawable.ic_remove),
                                                    contentDescription = zoom.zoomOut.label,
                                                    modifier = Modifier.size(20.dp),
                                                )
                                            }
                                            TextButton(
                                                onClick = { onAction(zoom.reset.id) },
                                                enabled = controlsEnabled && zoom.reset.enabled,
                                                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                                                modifier = Modifier.heightIn(min = 48.dp),
                                            ) {
                                                Text(
                                                    text = "${zoom.zoom}%",
                                                    style = MaterialTheme.typography.labelLarge.copy(fontFamily = FontFamily.Monospace),
                                                    color = colors.onSurface,
                                                )
                                            }
                                            IconButton(
                                                onClick = { onAction(zoom.zoomIn.id) },
                                                enabled = controlsEnabled && zoom.zoomIn.enabled,
                                            ) {
                                                Icon(
                                                    painter = painterResource(R.drawable.ic_add),
                                                    contentDescription = zoom.zoomIn.label,
                                                    modifier = Modifier.size(20.dp),
                                                )
                                            }
                                        }
                                        HorizontalDivider(
                                            color = colors.outlineVariant,
                                            modifier = Modifier.padding(vertical = 4.dp),
                                        )
                                        val isWrap = zoom.fit.label.contains("wrap", ignoreCase = true) ||
                                            zoom.fit.label.contains("换行")
                                        ConsoleMenuItem(
                                            text = {
                                                Text(
                                                    text = zoom.fit.label,
                                                    fontWeight = if (zoom.fitWidth) FontWeight.SemiBold else FontWeight.Normal,
                                                )
                                            },
                                            icon = if (isWrap) R.drawable.ic_wrap_text else R.drawable.ic_fit_width,
                                            trailingIcon = if (zoom.fitWidth) {
                                                {
                                                    Icon(
                                                        painter = painterResource(R.drawable.ic_check),
                                                        contentDescription = null,
                                                        tint = colors.primary,
                                                        modifier = Modifier.size(18.dp),
                                                    )
                                                }
                                            } else null,
                                            enabled = controlsEnabled && zoom.fit.enabled,
                                            onClick = {
                                                menuOpen = false
                                                onAction(zoom.fit.id)
                                            },
                                        )
                                        wroteSection = true
                                    }
                                    if (viewExtras.isNotEmpty()) {
                                        for (control in viewExtras) {
                                            DocumentExtraMenuItem(control, controlsEnabled) {
                                                menuOpen = false
                                                onAction(control.id)
                                            }
                                        }
                                        wroteSection = true
                                    }
                                    for (group in listOf(semanticExtras, reviewExtras, fileExtras)) {
                                        if (group.isEmpty()) continue
                                        if (wroteSection) {
                                            HorizontalDivider(
                                                color = colors.outlineVariant,
                                                modifier = Modifier.padding(vertical = 4.dp),
                                            )
                                        }
                                        for (control in group) {
                                            DocumentExtraMenuItem(control, controlsEnabled) {
                                                menuOpen = false
                                                onAction(control.id)
                                            }
                                        }
                                        wroteSection = true
                                    }
                                    if (!tools.warning.isNullOrEmpty()) {
                                        if (wroteSection && fileExtras.isEmpty()) {
                                            HorizontalDivider(
                                                color = colors.outlineVariant,
                                                modifier = Modifier.padding(vertical = 4.dp),
                                            )
                                        }
                                        ConsoleMenuItem(
                                            text = { Text(stringResource(R.string.preview_details)) },
                                            icon = R.drawable.ic_warning,
                                            enabled = controlsEnabled,
                                            onClick = {
                                                menuOpen = false
                                                warningDialogOpen = true
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            HorizontalDivider(color = colors.outlineVariant)
        }
    }

    if (warningDialogOpen && !tools?.warning.isNullOrEmpty()) {
        AlertDialog(
            onDismissRequest = { warningDialogOpen = false },
            title = { Text(stringResource(R.string.preview_details)) },
            text = { Text(tools?.warning.orEmpty()) },
            confirmButton = {
                TextButton(onClick = { warningDialogOpen = false }) {
                    Text(stringResource(R.string.done))
                }
            },
        )
    }
}

@Composable
internal fun ConsoleDocumentPagingOverlay(
    state: ConsoleDocumentState,
    webOverlay: Boolean,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val paging = state.tools?.paging ?: return
    val colors = MaterialTheme.colorScheme
    val controlsEnabled = !webOverlay
    var pageJumpOpen by remember(state.file, state.tools?.version) { mutableStateOf(false) }
    var pageJumpInput by remember(state.file, state.tools?.version) { mutableStateOf("") }

    Surface(
        shape = CircleShape,
        color = colors.surfaceContainerHigh.copy(alpha = 0.94f),
        contentColor = colors.onSurface,
        tonalElevation = 3.dp,
        shadowElevation = 4.dp,
        border = BorderStroke(0.5.dp, colors.outlineVariant),
        modifier = modifier
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom))
            .padding(bottom = 12.dp),
    ) {
        Row(
            modifier = Modifier.heightIn(min = 48.dp).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(
                onClick = { onAction(paging.previous.id) },
                enabled = controlsEnabled && paging.previous.enabled,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_chevron_right),
                    contentDescription = paging.previous.label,
                    modifier = Modifier.size(18.dp).rotate(180f),
                )
            }
            TextButton(
                onClick = {
                    pageJumpInput = paging.current.toString()
                    pageJumpOpen = true
                },
                enabled = controlsEnabled,
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                modifier = Modifier.heightIn(min = 48.dp),
            ) {
                Text(
                    text = "${paging.current} / ${paging.total}",
                    style = MaterialTheme.typography.labelLarge.copy(fontFamily = FontFamily.Monospace),
                    fontWeight = FontWeight.SemiBold,
                    color = colors.onSurface,
                )
            }
            IconButton(
                onClick = { onAction(paging.next.id) },
                enabled = controlsEnabled && paging.next.enabled,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_chevron_right),
                    contentDescription = paging.next.label,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }

    if (pageJumpOpen) {
        AlertDialog(
            onDismissRequest = { pageJumpOpen = false },
            title = { Text(paging.label) },
            text = {
                OutlinedTextField(
                    value = pageJumpInput,
                    onValueChange = { pageJumpInput = it.filter(Char::isDigit) },
                    placeholder = { Text("1 – ${paging.total}") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Number,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(
                        onDone = {
                            val trimmed = pageJumpInput.trim()
                            if (trimmed.isNotEmpty()) onEdit(paging.id, trimmed)
                            pageJumpOpen = false
                        },
                    ),
                )
            },
            dismissButton = {
                TextButton(onClick = { pageJumpOpen = false }) {
                    Text(stringResource(R.string.cancel))
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val trimmed = pageJumpInput.trim()
                        if (trimmed.isNotEmpty()) onEdit(paging.id, trimmed)
                        pageJumpOpen = false
                    },
                ) {
                    Text(stringResource(R.string.done))
                }
            },
        )
    }
}

@Composable
private fun DocumentExtraMenuItem(
    control: FormControl,
    controlsEnabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    ConsoleMenuItem(
        text = {
            Text(
                text = control.label,
                fontWeight = if (control.selected) FontWeight.SemiBold else FontWeight.Normal,
            )
        },
        icon = documentExtraIcon(control.id),
        trailingIcon = if (control.selected) {
            {
                Icon(
                    painter = painterResource(R.drawable.ic_check),
                    contentDescription = null,
                    tint = colors.primary,
                    modifier = Modifier.size(18.dp),
                )
            }
        } else null,
        enabled = controlsEnabled && control.enabled,
        onClick = onClick,
    )
}

private enum class DocumentExtraGroup { VIEW, SEMANTIC, REVIEW, FILE }

private fun documentExtraGroup(id: String): DocumentExtraGroup = when (id) {
    "modeLine", "modeToken", "modeTree", "ignoreComments", "ignoreTests" -> DocumentExtraGroup.SEMANTIC
    "githubComments", "githubRefresh", "markHunk", "markFile" -> DocumentExtraGroup.REVIEW
    "preview", "share", "download" -> DocumentExtraGroup.FILE
    else -> DocumentExtraGroup.VIEW
}

private fun documentExtraIcon(id: String): Int? = when (id) {
    "share" -> R.drawable.ic_share
    "download" -> R.drawable.ic_download
    "preview" -> R.drawable.ic_open_in_new
    "viewMode", "viewFile" -> R.drawable.ic_visibility
    "viewDiff" -> R.drawable.ic_edit_square
    "diffLayout" -> R.drawable.ic_sidebar_right
    "modeLine", "modeToken", "modeTree" -> R.drawable.ic_extension
    "ignoreComments", "githubComments" -> R.drawable.ic_comment
    "ignoreTests" -> R.drawable.ic_goal
    "githubRefresh" -> R.drawable.ic_refresh
    "markHunk", "markFile" -> R.drawable.ic_check_circle
    "rotate" -> R.drawable.ic_rotate_right
    "fonts" -> R.drawable.ic_palette
    else -> null
}
