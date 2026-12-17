package com.moonbit.openseek

import android.util.Base64
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal class ComposerControls {
    private var current by mutableStateOf<ComposerPanel?>(null)

    fun clear() { current = null }

    fun forEditor(token: String): ComposerPanel? = current?.takeIf { it.editorToken == token }

    fun update(data: JSONObject?) {
        if (data == null) return clear()
        current = runCatching {
            val editor = data.id("editorToken")
            val images = if (data.isNull("images")) {
                forEditor(editor)?.images.orEmpty()
            } else {
                val array = data.getJSONArray("images")
                List(array.length()) { array.get(it) as String }
            }
            val rows = mutableListOf<ComposerPanel.Row>()
            val chips = mutableListOf<ComposerPanel.Chip>()
            val items = data.getJSONArray("items")
            for (index in 0 until items.length()) {
                val item = items.getJSONObject(index)
                val title = item.text("title")
                when (item.text("kind")) {
                    "chip" -> chips += ComposerPanel.Chip(
                        title, images.getOrNull(item.optInt("image", -1)),
                        item.optionalObject("open")?.let(::control), control(item.getJSONObject("remove")),
                        if (item.isNull("changes")) emptyList() else item.objects("changes") {
                            ComposerPanel.Change(
                                control(it.getJSONObject("open")),
                                control(it.getJSONObject("remove")),
                                it.text("detail"),
                            )
                        },
                    )
                    "notice", "completion" -> rows += ComposerPanel.Row(
                        item.id(), title, item.text("detail"), item.objects("actions", ::control),
                        options = if (item.has("options")) item.options() else null,
                        approval = item.optJSONObject("approval")?.let {
                            ComposerPanel.Approval(it.bool("message"), it.text("summary"), it.bool("sending"))
                        },
                    )
                    "picker" -> if (item.id() == "followup") rows += ComposerPanel.Row(
                        item.id(), title, item.text("detail"), emptyList(), item.options(),
                        pickerEnabled = item.bool("enabled"),
                    )
                }
            }
            val (pending, context) = rows.partition { it.id == "reading" || it.id.startsWith("attachment:") }
            ComposerPanel(data.id("token"), editor, images, context, pending, chips)
        }.getOrNull()
    }

    private fun control(obj: JSONObject) = SettingsControl(
        obj.id(), obj.text("label"), obj.text("kind"), disabled = !obj.bool("enabled"),
    )

    private fun JSONObject.options() = objects("options") {
        ComposerPanel.Option(
            control(it.getJSONObject("action")),
            it.bool("selected"),
            it.opt("detail") as? String ?: it.opt("group") as? String,
        )
    }
}

internal class ComposerPanel(
    val token: String,
    val editorToken: String,
    val images: List<String>,
    val rows: List<Row>,
    val pending: List<Row>,
    val chips: List<Chip>,
) {
    val hasAttachments: Boolean get() = chips.isNotEmpty() || pending.isNotEmpty()

    class Row(
        val id: String,
        val title: String,
        val detail: String,
        val actions: List<SettingsControl>,
        val options: List<Option>? = null,
        val approval: Approval? = null,
        val pickerEnabled: Boolean? = null,
    )
    class Approval(val message: Boolean, val summary: String, val sending: Boolean)
    class Option(val action: SettingsControl, val selected: Boolean, val detail: String?)
    class Change(val open: SettingsControl, val remove: SettingsControl, val detail: String)
    class Chip(
        val title: String,
        val source: String?,
        val open: SettingsControl?,
        val remove: SettingsControl,
        val changes: List<Change>,
    )
}

@Composable
internal fun ComposerContext(panel: ComposerPanel?, onAction: (String, String) -> Unit) {
    if (panel == null || panel.rows.isEmpty()) return
    val send: (String) -> Unit = { onAction(panel.token, it) }
    val (pickers, cards) = panel.rows.partition { it.pickerEnabled != null }
    Column(
        Modifier
            .fillMaxWidth()
            .heightIn(max = 260.dp)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for (row in cards) key(row.id) {
            Surface(
                modifier = Modifier.consoleFloatingShadow(MaterialTheme.shapes.large),
                shape = MaterialTheme.shapes.large,
                color = ConsoleTheme.colors.cardSurface,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (row.options != null) Suggestions(row, row.options, send)
                    else Notice(row, send)
                }
            }
        }
        for (picker in pickers) key(picker.id) {
            FollowupMenu(picker, send)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Actions(row: ComposerPanel.Row, send: (String) -> Unit) {
    if (row.approval?.sending == true) {
        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
    } else if (row.actions.isNotEmpty()) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            row.actions.forEach { action ->
                val shape = RoundedCornerShape(12.dp)
                val padding = PaddingValues(horizontal = 14.dp, vertical = 6.dp)
                when {
                    action.id == "allow" -> Button(
                        onClick = { send(action.id) },
                        enabled = !action.disabled,
                        shape = shape,
                        contentPadding = padding,
                        modifier = Modifier.heightIn(min = 36.dp),
                    ) {
                        Text(action.label, style = MaterialTheme.typography.labelLarge)
                    }
                    action.kind == "destructive" -> FilledTonalButton(
                        onClick = { send(action.id) },
                        enabled = !action.disabled,
                        shape = shape,
                        colors = ButtonDefaults.filledTonalButtonColors(
                            containerColor = MaterialTheme.colorScheme.errorContainer,
                            contentColor = MaterialTheme.colorScheme.onErrorContainer,
                        ),
                        contentPadding = padding,
                        modifier = Modifier.heightIn(min = 36.dp),
                    ) {
                        Text(action.label, style = MaterialTheme.typography.labelLarge)
                    }
                    else -> FilledTonalButton(
                        onClick = { send(action.id) },
                        enabled = !action.disabled,
                        shape = shape,
                        colors = ButtonDefaults.filledTonalButtonColors(
                            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                            contentColor = MaterialTheme.colorScheme.onSurface,
                        ),
                        contentPadding = padding,
                        modifier = Modifier.heightIn(min = 36.dp),
                    ) {
                        Text(action.label, style = MaterialTheme.typography.labelLarge)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReviewSheet(onDismiss: () -> Unit, content: @Composable (() -> Unit) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        sheetState = state,
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        content {
            scope.launch { state.hide() }.invokeOnCompletion {
                if (!state.isVisible) onDismiss()
            }
        }
    }
}

@Composable
private fun Notice(row: ComposerPanel.Row, send: (String) -> Unit) {
    // The editor and row are keyed by their owners, independently of the command token.
    var reviewing by remember(row.approval != null) { mutableStateOf(false) }
    val approval = row.approval
    val isCodeApproval = approval?.message == false
    val review = if (approval != null) Modifier.clickable(role = Role.Button) { reviewing = true } else Modifier
    Column(
        modifier = Modifier.fillMaxWidth().then(review),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (row.title.isNotEmpty()) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = row.title,
                    style = MaterialTheme.typography.titleSmall,
                    color = if (row.id == "imageError") MaterialTheme.colorScheme.error else LocalContentColor.current,
                    modifier = Modifier.weight(1f),
                )
                if (approval != null) {
                    Icon(
                        painter = painterResource(R.drawable.ic_chevron_right),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
        }
        if (row.detail.isNotEmpty()) {
            if (isCodeApproval) {
                Surface(
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    shape = MaterialTheme.shapes.small,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        text = row.detail,
                        fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurface,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                    )
                }
            } else {
                Text(
                    text = row.detail,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = if (approval == null) Int.MAX_VALUE else 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
    Actions(row, send)
    if (reviewing && approval != null) {
        ReviewSheet(onDismiss = { reviewing = false }) { close ->
            Column(Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 20.dp, end = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = row.title,
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = close) {
                        Icon(
                            painter = painterResource(R.drawable.ic_close),
                            contentDescription = stringResource(R.string.close),
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Box(
                    Modifier.fillMaxWidth().weight(1f, fill = false)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 16.dp),
                ) {
                    SelectionContainer {
                        if (isCodeApproval) {
                            Surface(
                                color = MaterialTheme.colorScheme.surfaceContainer,
                                shape = MaterialTheme.shapes.medium,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text(
                                    text = row.detail,
                                    fontFamily = FontFamily.Monospace,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurface,
                                    modifier = Modifier.padding(12.dp),
                                )
                            }
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                if (approval.summary.isNotEmpty()) {
                                    Text(
                                        text = approval.summary,
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                if (row.detail.isNotEmpty()) {
                                    Text(
                                        text = row.detail,
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = MaterialTheme.colorScheme.onSurface,
                                    )
                                }
                            }
                        }
                    }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                        .navigationBarsPadding(),
                ) {
                    Actions(row, send)
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Suggestions(row: ComposerPanel.Row, options: List<ComposerPanel.Option>, send: (String) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(
            text = row.title,
            modifier = Modifier.weight(1f),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Actions(row, send)
    }
    if (options.isEmpty()) {
        Text(row.detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        options.forEach { option ->
            val highlight = if (option.selected) {
                val target = remember { BringIntoViewRequester() }
                LaunchedEffect(target) { target.bringIntoView() }
                Modifier
                    .bringIntoViewRequester(target)
                    .background(MaterialTheme.colorScheme.secondaryContainer)
            } else {
                Modifier
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(MaterialTheme.shapes.small)
                    .then(highlight)
                    .semantics { selected = option.selected }
                    .clickable(enabled = !option.action.disabled) { send(option.action.id) }
                    .heightIn(min = 42.dp)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                OptionLabel(
                    option = option,
                    titleColor = if (option.selected) MaterialTheme.colorScheme.onSecondaryContainer else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

@Composable
private fun OptionLabel(option: ComposerPanel.Option, titleColor: Color = LocalContentColor.current) {
    Text(option.action.label, style = MaterialTheme.typography.labelLarge, color = titleColor)
    if (!option.detail.isNullOrEmpty()) {
        Text(
            text = option.detail,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun FollowupMenu(row: ComposerPanel.Row, send: (String) -> Unit) {
    val options = row.options.orEmpty()
    val enabled = row.pickerEnabled == true && options.isNotEmpty()
    var expanded by remember(enabled) { mutableStateOf(false) }
    Box {
        Box(
            modifier = Modifier
                .consoleFloatingShadow(CircleShape)
                .background(ConsoleTheme.colors.cardSurface, CircleShape)
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape)
                .clip(CircleShape)
                .clickable(enabled = enabled, role = Role.Button) { expanded = true },
        ) {
            Row(
                modifier = Modifier.height(36.dp).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                val contentColor = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
                Text(
                    text = options.firstOrNull { it.selected }?.action?.label ?: row.title,
                    style = MaterialTheme.typography.labelMedium,
                    color = contentColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Icon(
                    painter = painterResource(R.drawable.ic_unfold_more),
                    contentDescription = row.title,
                    tint = contentColor,
                    modifier = Modifier.size(16.dp),
                )
            }
        }
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
            shape = MaterialTheme.shapes.medium,
            shadowElevation = 3.dp,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        ) {
            options.forEach { option ->
                DropdownMenuItem(
                    text = { Column { OptionLabel(option) } },
                    trailingIcon = {
                        if (option.selected) {
                            Icon(
                                painter = painterResource(R.drawable.ic_check),
                                contentDescription = null,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    },
                    enabled = !option.action.disabled,
                    onClick = { expanded = false; send(option.action.id) },
                )
            }
        }
    }
}

@Composable
internal fun ComposerTray(panel: ComposerPanel?, onAction: (String, String) -> Unit) {
    if (panel == null || !panel.hasAttachments) return
    for (notice in panel.pending) key(notice.id) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Notice(notice) { onAction(panel.token, it) }
        }
    }
    if (panel.chips.isEmpty()) return
    LazyRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 10.dp, bottom = 2.dp),
    ) {
        items(panel.chips, key = { it.remove.id }) { chip ->
            Attachment(chip) { onAction(panel.token, it) }
        }
    }
}

@Composable
private fun Attachment(chip: ComposerPanel.Chip, send: (String) -> Unit) {
    var reviewing by remember(chip.changes.isNotEmpty()) { mutableStateOf(false) }
    val open = when {
        chip.changes.isNotEmpty() -> Modifier.clickable(role = Role.Button) { reviewing = true }
        chip.open != null -> Modifier.clickable(enabled = !chip.open.disabled, role = Role.Button) { send(chip.open.id) }
        else -> Modifier
    }
    val source = chip.source
    val bytes = if (source == null) null else key(source) {
        produceState<ByteArray?>(null) {
            value = withContext(Dispatchers.Default) {
                runCatching { Base64.decode(source.substringAfter(";base64,"), Base64.DEFAULT) }.getOrNull()
            }
        }.value
    }
    if (source != null) {
        Box(
            modifier = Modifier
                .size(60.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                .then(open),
        ) {
            if (bytes != null) {
                AsyncImage(bytes, chip.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
            Surface(
                shape = RoundedCornerShape(12.dp),
                color = Color.Transparent,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                modifier = Modifier.fillMaxSize(),
            ) {}
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(28.dp)
                    .clickable(enabled = !chip.remove.disabled, role = Role.Button) { send(chip.remove.id) },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(20.dp)
                        .clip(CircleShape)
                        .background(Color(0xB3000000)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(R.drawable.ic_close),
                        contentDescription = chip.remove.label,
                        tint = Color.White,
                        modifier = Modifier.size(12.dp),
                    )
                }
            }
        }
    } else {
        Surface(
            shape = RoundedCornerShape(12.dp),
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            modifier = Modifier.height(42.dp).widthIn(max = 200.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxHeight().then(open),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = chip.title,
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false).padding(start = 12.dp, end = 4.dp),
                )
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .clickable(enabled = !chip.remove.disabled, role = Role.Button) { send(chip.remove.id) },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painter = painterResource(R.drawable.ic_close),
                        contentDescription = chip.remove.label,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(14.dp),
                    )
                }
            }
        }
    }
    if (reviewing) {
        ReviewSheet(onDismiss = { reviewing = false }) { close ->
            Column(Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 20.dp, end = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = chip.title,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    IconButton(onClick = close) {
                        Icon(
                            painter = painterResource(R.drawable.ic_close),
                            contentDescription = stringResource(R.string.close),
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                        .navigationBarsPadding(),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    chip.changes.forEach { change ->
                        Surface(
                            shape = MaterialTheme.shapes.large,
                            color = ConsoleTheme.colors.cardSurface,
                            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(
                                modifier = Modifier.fillMaxWidth().padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                SelectionContainer {
                                    Text(
                                        text = change.detail,
                                        fontFamily = FontFamily.Monospace,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurface,
                                    )
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    FilledTonalButton(
                                        onClick = { close(); send(change.open.id) },
                                        enabled = !change.open.disabled,
                                        shape = RoundedCornerShape(12.dp),
                                        colors = ButtonDefaults.filledTonalButtonColors(
                                            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                                            contentColor = MaterialTheme.colorScheme.onSurface,
                                        ),
                                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                                        modifier = Modifier.heightIn(min = 36.dp),
                                    ) {
                                        Text(change.open.label, style = MaterialTheme.typography.labelLarge)
                                    }
                                    FilledTonalButton(
                                        onClick = { send(change.remove.id) },
                                        enabled = !change.remove.disabled,
                                        shape = RoundedCornerShape(12.dp),
                                        colors = ButtonDefaults.filledTonalButtonColors(
                                            containerColor = MaterialTheme.colorScheme.errorContainer,
                                            contentColor = MaterialTheme.colorScheme.onErrorContainer,
                                        ),
                                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                                        modifier = Modifier.heightIn(min = 36.dp),
                                    ) {
                                        Text(change.remove.label, style = MaterialTheme.typography.labelLarge)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
