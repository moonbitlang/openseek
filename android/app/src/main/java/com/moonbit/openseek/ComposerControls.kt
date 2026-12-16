package com.moonbit.openseek

import android.util.Base64
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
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
                            ComposerPanel.Change(control(it.getJSONObject("open")),
                                control(it.getJSONObject("remove")), it.text("detail"))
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
        ComposerPanel.Option(control(it.getJSONObject("action")), it.bool("selected"),
            it.opt("detail") as? String ?: it.opt("group") as? String)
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
        val id: String, val title: String, val detail: String, val actions: List<SettingsControl>,
        val options: List<Option>? = null, val approval: Approval? = null, val pickerEnabled: Boolean? = null,
    )
    class Approval(val message: Boolean, val summary: String, val sending: Boolean)
    class Option(val action: SettingsControl, val selected: Boolean, val detail: String?)
    class Change(val open: SettingsControl, val remove: SettingsControl, val detail: String)
    class Chip(
        val title: String, val source: String?, val open: SettingsControl?, val remove: SettingsControl,
        val changes: List<Change>,
    )
}

@Composable
internal fun ComposerContext(panel: ComposerPanel?, onAction: (String, String) -> Unit) {
    if (panel == null || panel.rows.isEmpty()) return
    val send: (String) -> Unit = { onAction(panel.token, it) }
    key(panel.editorToken, panel.rows.map { it.id }) {
        Column(
            Modifier.fillMaxWidth().heightIn(max = 240.dp).verticalScroll(rememberScrollState()).padding(8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            panel.rows.forEach { row ->
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        when {
                            row.pickerEnabled != null -> FollowupMenu(row, panel.token, send)
                            row.options != null -> Suggestions(row, row.options, send)
                            else -> Notice(row, panel.token, send)
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Actions(row: ComposerPanel.Row, send: (String) -> Unit) {
    if (row.approval?.sending == true) {
        CircularProgressIndicator(Modifier.size(22.dp))
    } else if (row.actions.isNotEmpty()) {
        FlowRow {
            row.actions.forEach { action ->
                TextButton(
                    onClick = { send(action.id) }, enabled = !action.disabled,
                    colors = ButtonDefaults.textButtonColors(
                        contentColor = if (action.kind == "destructive") MaterialTheme.colorScheme.error
                            else MaterialTheme.colorScheme.primary,
                    ),
                ) { Text(action.label) }
            }
        }
    }
}

@Composable
private fun Notice(row: ComposerPanel.Row, snapshot: String, send: (String) -> Unit) {
    var reviewing by remember(snapshot) { mutableStateOf(false) }
    val approval = row.approval
    val font = if (approval?.message == false) FontFamily.Monospace else null
    val review = if (approval != null) Modifier.clickable { reviewing = true } else Modifier
    Column(Modifier.fillMaxWidth().then(review)) {
        if (row.title.isNotEmpty()) Row(verticalAlignment = Alignment.CenterVertically) {
            Text(row.title, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall,
                color = if (row.id == "imageError") MaterialTheme.colorScheme.error else LocalContentColor.current)
            if (approval != null) Icon(painterResource(R.drawable.ic_chevron_right), null, Modifier.size(18.dp))
        }
        if (row.detail.isNotEmpty()) Text(row.detail, fontFamily = font,
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = if (approval == null) Int.MAX_VALUE else 3, overflow = TextOverflow.Ellipsis)
    }
    Actions(row, send)
    if (reviewing && approval != null) {
        AlertDialog(
            onDismissRequest = { reviewing = false },
            text = {
                SelectionContainer {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(row.title, style = MaterialTheme.typography.titleMedium)
                        if (approval.message && approval.summary.isNotEmpty()) Text(approval.summary)
                        Text(row.detail, fontFamily = font)
                    }
                }
            },
            confirmButton = { Actions(row, send) },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Suggestions(row: ComposerPanel.Row, options: List<ComposerPanel.Option>, send: (String) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(row.title, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
        Actions(row, send)
    }
    if (options.isEmpty()) Text(row.detail, style = MaterialTheme.typography.bodySmall)
    options.forEach { option ->
        val highlight = if (option.selected) {
            val target = remember { BringIntoViewRequester() }
            LaunchedEffect(target) { target.bringIntoView() }
            Modifier.bringIntoViewRequester(target).background(MaterialTheme.colorScheme.primaryContainer)
        } else Modifier
        Column(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.medium).then(highlight)
            .semantics { selected = option.selected }
            .clickable(enabled = !option.action.disabled) { send(option.action.id) }
            .heightIn(min = 44.dp).padding(8.dp)) {
            OptionLabel(option)
        }
    }
}

@Composable
private fun OptionLabel(option: ComposerPanel.Option) {
    Text(option.action.label, style = MaterialTheme.typography.labelLarge)
    if (!option.detail.isNullOrEmpty()) Text(option.detail, style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun FollowupMenu(row: ComposerPanel.Row, snapshot: String, send: (String) -> Unit) {
    val options = row.options.orEmpty()
    var expanded by remember(snapshot) { mutableStateOf(false) }
    Box {
        TextButton(onClick = { expanded = true }, enabled = row.pickerEnabled == true && options.isNotEmpty()) {
            Text(options.firstOrNull { it.selected }?.action?.label ?: row.title)
            Icon(painterResource(R.drawable.ic_unfold_more), contentDescription = row.title)
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            options.forEach { option ->
                DropdownMenuItem(
                    text = { Column { OptionLabel(option) } },
                    trailingIcon = { if (option.selected) Icon(painterResource(R.drawable.ic_check), null) },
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
        Column(Modifier.fillMaxWidth().padding(12.dp)) {
            Notice(notice, panel.token) { onAction(panel.token, it) }
        }
    }
    if (panel.chips.isEmpty()) return
    key(panel.editorToken) {
        LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
            contentPadding = PaddingValues(8.dp)) {
            items(panel.chips) { chip ->
                Attachment(chip, panel.token) { onAction(panel.token, it) }
            }
        }
    }
}

@Composable
private fun Attachment(chip: ComposerPanel.Chip, snapshot: String, send: (String) -> Unit) {
    var reviewing by remember(snapshot) { mutableStateOf(false) }
    val open = when {
        chip.changes.isNotEmpty() -> Modifier.clickable { reviewing = true }
        chip.open != null -> Modifier.clickable(enabled = !chip.open.disabled) { send(chip.open.id) }
        else -> Modifier
    }
    Box(Modifier.height(100.dp).width(if (chip.source == null) 148.dp else 100.dp)
        .clip(MaterialTheme.shapes.large).background(MaterialTheme.colorScheme.surfaceContainerHigh).then(open)) {
        val source = chip.source
        val bytes = if (source == null) null else key(source) {
            produceState<ByteArray?>(null) {
                value = withContext(Dispatchers.Default) {
                    runCatching { Base64.decode(source.substringAfter(";base64,"), Base64.DEFAULT) }.getOrNull()
                }
            }.value
        }
        if (bytes != null) {
            AsyncImage(bytes, chip.title, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        } else {
            Text(chip.title, Modifier.align(Alignment.BottomStart).padding(start = 10.dp, top = 34.dp, end = 10.dp, bottom = 8.dp),
                style = MaterialTheme.typography.labelLarge, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = { send(chip.remove.id) }, enabled = !chip.remove.disabled,
            modifier = Modifier.align(Alignment.TopEnd).size(40.dp)) {
            Icon(painterResource(R.drawable.ic_close), chip.remove.label,
                Modifier.background(MaterialTheme.colorScheme.surface, MaterialTheme.shapes.extraLarge).padding(4.dp).size(16.dp))
        }
    }
    if (reviewing) AlertDialog(
        onDismissRequest = { reviewing = false }, title = { Text(chip.title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                chip.changes.forEach { change ->
                    TextButton(onClick = { reviewing = false; send(change.open.id) }, enabled = !change.open.disabled) {
                        Text(change.open.label)
                    }
                    SelectionContainer { Text(change.detail, fontFamily = FontFamily.Monospace) }
                    TextButton(onClick = { send(change.remove.id) }, enabled = !change.remove.disabled) {
                        Text(change.remove.label)
                    }
                }
            }
        },
        confirmButton = {},
    )
}
