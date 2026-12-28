package com.moonbit.openseek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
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

    data class Tools(
        val version: String,
        val zoomOut: FormControl,
        val zoomIn: FormControl,
        val reset: FormControl,
        val fit: FormControl,
        val zoom: Int,
        val fitWidth: Boolean,
        val pagesOpen: Boolean,
        val pages: FormControl?,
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
                zoomOut = getJSONObject("zoomOut").overlayControl(),
                zoomIn = getJSONObject("zoomIn").overlayControl(),
                reset = getJSONObject("reset").overlayControl(),
                fit = getJSONObject("fit").overlayControl(),
                zoom = get("zoom") as Int,
                fitWidth = bool("fitWidth"),
                pagesOpen = bool("pagesOpen"),
                pages = if (has("pages")) optionalObject("pages")?.overlayControl() else null,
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

internal enum class DocumentBarMode { READING, SEARCHING, EXPANDED }

@Composable
internal fun ConsoleDocumentBarOverlay(
    state: ConsoleDocumentState,
    editFailures: Int,
    webOverlay: Boolean,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    onExpandedChanged: (Boolean) -> Unit,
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
    var pageJumpOpen by remember(state.file, tools?.version) { mutableStateOf(false) }
    var pageJumpInput by remember(state.file, tools?.version) { mutableStateOf("") }
    val searchFocusRequester = remember { FocusRequester() }

    LaunchedEffect(editFailures) {
        if (editFailures > 0) {
            searchText = tools?.search?.value.orEmpty()
        }
    }

    LaunchedEffect(tools?.search?.value) {
        val remote = tools?.search?.value
        if (remote != null && mode != DocumentBarMode.SEARCHING) {
            searchText = remote
        }
    }

    SideEffect {
        onExpandedChanged(mode == DocumentBarMode.EXPANDED)
    }

    fun switchMode(next: DocumentBarMode) {
        if (tools == null) return
        if (next == DocumentBarMode.SEARCHING && tools.search == null) return
        if (mode == DocumentBarMode.SEARCHING && next != DocumentBarMode.SEARCHING) {
            val search = tools.search
            if (search != null && searchText.isNotEmpty()) {
                searchText = ""
                onEdit(search.id, "")
            }
        }
        mode = next
    }

    BackHandler(enabled = !webOverlay && mode != DocumentBarMode.READING) {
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
            // Row 1: Back + Title + Contextual Actions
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
                } else if (mode != DocumentBarMode.READING) {
                    ConsoleBarButton(
                        icon = R.drawable.ic_check,
                        description = stringResource(R.string.done),
                        onClick = { switchMode(DocumentBarMode.READING) },
                        enabled = controlsEnabled,
                    )
                } else {
                    if (tools.pages != null && tools.paging != null) {
                        DocumentIconButton(
                            icon = R.drawable.ic_sidebar_left,
                            description = tools.pages.label,
                            selected = tools.pagesOpen,
                            enabled = controlsEnabled && tools.pages.enabled,
                            onClick = { onAction(tools.pages.id) },
                        )
                    }
                    if (tools.search != null) {
                        ConsoleBarButton(
                            icon = R.drawable.ic_search,
                            description = tools.search.label,
                            onClick = { switchMode(DocumentBarMode.SEARCHING) },
                            enabled = controlsEnabled,
                        )
                    }
                    Box {
                        ConsoleBarButton(
                            icon = R.drawable.ic_more_vertical,
                            description = stringResource(R.string.more_options),
                            onClick = { menuOpen = true },
                            enabled = controlsEnabled,
                        )
                        ConsoleDropdownMenu(menuOpen, onDismissRequest = { menuOpen = false }) {
                            for (control in tools.extra) {
                                ConsoleMenuItem(
                                    text = { Text(control.label) },
                                    enabled = controlsEnabled && control.enabled,
                                    onClick = {
                                        menuOpen = false
                                        onAction(control.id)
                                    },
                                )
                            }
                            if (!tools.warning.isNullOrEmpty()) {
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
                            ConsoleMenuItem(
                                text = { Text(stringResource(R.string.all_tools)) },
                                icon = R.drawable.ic_settings,
                                enabled = controlsEnabled,
                                onClick = {
                                    menuOpen = false
                                    switchMode(DocumentBarMode.EXPANDED)
                                },
                            )
                        }
                    }
                }
            }

            // Row 2: Paging & Zoom (Reading) or Inline Search Field (Searching)
            if (tools != null && mode != DocumentBarMode.EXPANDED) {
                if (mode == DocumentBarMode.SEARCHING && tools.search != null) {
                    val search = tools.search
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .padding(start = 12.dp, end = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .height(36.dp)
                                .background(colors.surfaceContainerHigh, RoundedCornerShape(10.dp))
                                .padding(horizontal = 10.dp),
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
                    }
                } else if (mode == DocumentBarMode.READING) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 46.dp)
                            .padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        val paging = tools.paging
                        if (paging != null) {
                            IconButton(
                                onClick = { onAction(paging.previous.id) },
                                enabled = controlsEnabled && paging.previous.enabled,
                            ) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_chevron_right),
                                    contentDescription = paging.previous.label,
                                    modifier = Modifier.size(20.dp).rotate(180f),
                                )
                            }
                            TextButton(
                                onClick = {
                                    pageJumpInput = paging.current.toString()
                                    pageJumpOpen = true
                                },
                                enabled = controlsEnabled,
                                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
                            ) {
                                Text(
                                    text = "${paging.current} / ${paging.total}",
                                    style = MaterialTheme.typography.labelLarge.copy(fontFamily = FontFamily.Monospace),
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
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        } else if (tools.pages != null) {
                            DocumentIconButton(
                                icon = R.drawable.ic_sidebar_left,
                                description = tools.pages.label,
                                selected = tools.pagesOpen,
                                enabled = controlsEnabled && tools.pages.enabled,
                                onClick = { onAction(tools.pages.id) },
                            )
                        }

                        Spacer(Modifier.weight(1f))

                        DocumentTextControl(
                            symbol = "−",
                            description = tools.zoomOut.label,
                            enabled = controlsEnabled && tools.zoomOut.enabled,
                            onClick = { onAction(tools.zoomOut.id) },
                        )
                        TextButton(
                            onClick = { onAction(tools.reset.id) },
                            enabled = controlsEnabled && tools.reset.enabled,
                            contentPadding = PaddingValues(horizontal = 6.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = "${tools.zoom}%",
                                style = MaterialTheme.typography.labelLarge.copy(fontFamily = FontFamily.Monospace),
                                color = colors.onSurface,
                            )
                        }
                        DocumentTextControl(
                            symbol = "+",
                            description = tools.zoomIn.label,
                            enabled = controlsEnabled && tools.zoomIn.enabled,
                            onClick = { onAction(tools.zoomIn.id) },
                        )
                        DocumentTextControl(
                            symbol = "↔",
                            description = tools.fit.label,
                            selected = tools.fitWidth,
                            enabled = controlsEnabled && tools.fit.enabled,
                            onClick = { onAction(tools.fit.id) },
                        )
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

    val paging = tools?.paging
    if (pageJumpOpen && paging != null) {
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
private fun DocumentIconButton(
    icon: Int,
    description: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    IconButton(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.semantics { this.selected = selected },
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(if (selected) colors.primaryContainer else colors.surface.copy(alpha = 0f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                painter = painterResource(icon),
                contentDescription = description,
                tint = if (selected) colors.primary else colors.onSurface,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

@Composable
private fun DocumentTextControl(
    symbol: String,
    description: String,
    selected: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Box(
        modifier = Modifier
            .size(42.dp)
            .clip(CircleShape)
            .clickable(
                enabled = enabled,
                role = Role.Button,
                onClickLabel = description,
                onClick = onClick,
            )
            .semantics { this.selected = selected },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(CircleShape)
                .background(if (selected) colors.primaryContainer else colors.surface.copy(alpha = 0f)),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = symbol,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                color = when {
                    !enabled -> colors.onSurface.copy(alpha = 0.38f)
                    selected -> colors.primary
                    else -> colors.onSurface
                },
            )
        }
    }
}
