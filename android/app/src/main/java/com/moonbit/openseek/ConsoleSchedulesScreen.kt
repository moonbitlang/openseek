package com.moonbit.openseek

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal enum class SchedulesPage { LIST, EDIT }

@Composable
internal fun ConsoleSchedulesOverlay(
    kind: SchedulesPage,
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val source = page.items.filterIsInstance<FormItem.Picker>().firstOrNull { it.id == "source" }
    val header = page.navigation
    if (header == null || source == null) {
        ConsoleNavigableToolForm(header?.title.orEmpty(), page, instanceKey, onEdit, onAction, onOpenUrl)
        return
    }
    val actions = page.items.filterIsInstance<FormItem.Button>()
    val refresh = actions.firstOrNull { it.id == "refresh" }
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        topBar = {
            ConsoleTopBar(
                title = header.title,
                leading = {
                    val close = header.close
                    if (kind == SchedulesPage.EDIT) {
                        FilledTonalButton(
                            onClick = { onAction(close.id) }, enabled = close.enabled,
                            contentPadding = PaddingValues(horizontal = 14.dp),
                        ) { Text(close.label) }
                    } else {
                        ConsoleBarButton(R.drawable.ic_close, close.label, { onAction(close.id) }, close.enabled)
                    }
                },
                titleContent = {
                    FormPicker(source, onAction) { selection, enabled, open ->
                        Column(
                            Modifier.clickable(enabled = enabled, role = Role.Button, onClick = open)
                                .heightIn(min = 48.dp).padding(horizontal = 6.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center,
                        ) {
                            Text(header.title, style = MaterialTheme.typography.titleMedium,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(selection, style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (enabled) Icon(painterResource(R.drawable.ic_chevron_right), source.title,
                                    Modifier.size(16.dp).rotate(90f))
                            }
                        }
                    }
                },
                trailing = {
                    if (refresh != null) ConsoleBarButton(R.drawable.ic_refresh, refresh.title,
                        { onAction(refresh.id) }, refresh.enabled)
                },
            )
        },
    ) { padding ->
        Column(Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize()) {
            for (notice in page.notices) FormBanner(notice.title, notice.error)
            val rows = page.items.filterNot {
                it == source || it is FormItem.Navigation || it == refresh || it is FormItem.Notice
            }
            if (kind == SchedulesPage.EDIT) {
                ScheduleEditor(page, rows, onEdit, onAction)
            } else {
                val create = actions.firstOrNull { it.id == "new" } ?: return@Column
                Box(Modifier.imePadding()) { ScheduleList(create, rows - create, onAction) }
            }
        }
    }
}

private class ScheduleGroup(val title: String?) {
    val rows = mutableListOf<FormItem>()
}

private fun scheduleGroups(rows: List<FormItem>): List<ScheduleGroup> {
    val groups = mutableListOf<ScheduleGroup>()
    for (row in rows) {
        if (row is FormItem.Section) groups.add(ScheduleGroup(row.title))
        else {
            if (groups.isEmpty()) groups.add(ScheduleGroup(null))
            groups.last().rows.add(row)
        }
    }
    return groups
}

@Composable
private fun ScheduleList(create: FormItem.Button, rows: List<FormItem>, onAction: (String) -> Unit) {
    val empty = rows.singleOrNull() as? FormItem.Text
    if (empty != null) {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp).padding(bottom = 48.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(painterResource(R.drawable.ic_schedule), null, Modifier.size(52.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(18.dp))
            Text(empty.title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
            Text(empty.detail, Modifier.padding(top = 6.dp, bottom = 20.dp), textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            NewScheduleButton(create, onAction)
        }
        return
    }
    val groups = remember(rows) { scheduleGroups(rows) }
    val expanded = remember { mutableStateListOf<String>() }
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(create.detail, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                NewScheduleButton(create, onAction)
            }
        }
        for (group in groups) {
            val task = group.rows.firstOrNull() as? FormItem.Text
            val edit = group.rows.filterIsInstance<FormItem.Button>().firstOrNull { it.id.startsWith("edit:") }
            if (group.title != null && task != null && edit != null) {
                item(key = edit.id) {
                    val open = edit.id in expanded
                    ConsoleGroupCard {
                        Row(Modifier.fillMaxWidth().clickable(role = Role.Button) {
                            if (open) expanded.remove(edit.id) else expanded.add(edit.id)
                        }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                            FormLabel(group.title, task.detail, Modifier.weight(1f))
                            Icon(painterResource(R.drawable.ic_chevron_right), null, Modifier.size(20.dp).rotate(if (open) 90f else 0f))
                        }
                        if (open) {
                            SelectionContainer { Text(task.title, Modifier.padding(horizontal = 16.dp)) }
                            for (row in group.rows.drop(1)) ScheduleRow(row, onAction)
                        }
                    }
                }
            } else {
                if (group.title != null) item { Text(group.title, style = MaterialTheme.typography.titleMedium) }
                items(group.rows) { row -> ConsoleGroupCard { ScheduleRow(row, onAction) } }
            }
        }
    }
}

@Composable
private fun ScheduleRow(row: FormItem, onAction: (String) -> Unit) {
    when (row) {
        is FormItem.Text -> SelectionContainer { FormLabel(row.title, row.detail, Modifier.padding(16.dp), row.error) }
        is FormItem.Button -> FormActionRow(row.title, row.detail, row.enabled, row.danger) { onAction(row.id) }
        else -> Unit
    }
}

@Composable
private fun NewScheduleButton(create: FormItem.Button, onAction: (String) -> Unit) {
    Button(onClick = { onAction(create.id) }, enabled = create.enabled) {
        Icon(painterResource(R.drawable.ic_add), null, Modifier.size(20.dp))
        Spacer(Modifier.width(6.dp))
        Text(create.title)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ScheduleEditor(
    page: FormPage, rows: List<FormItem>, onEdit: (String, String) -> Unit, onAction: (String) -> Unit,
) {
    val drafts = rememberFormDrafts(page)
    var expanded by remember { mutableStateOf(false) }
    val groups = scheduleGroups(rows.filterNot { it is FormItem.Button })
    BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        // The full editor with a working directory needs about 620 dp before the IME opens.
        val compact = maxHeight < 620.dp
        val spacing = if (compact) 8.dp else 16.dp
        // Keep both actions in view unless pinning them would crowd the focused field.
        val scrollActions = WindowInsets.isImeVisible || maxHeight < 320.dp
        val actions = @Composable {
            Column(Modifier.padding(vertical = spacing), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (action in rows.filterIsInstance<FormItem.Button>()) {
                    val button = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    if (action.id == "save") {
                        Button({ onAction(action.id) }, button, enabled = action.enabled) { Text(action.title) }
                    } else {
                        FilledTonalButton({ onAction(action.id) }, button, enabled = action.enabled) { Text(action.title) }
                    }
                }
            }
        }
        Column(Modifier.fillMaxSize().imePadding()) {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(top = spacing)) {
                ScheduleFields(groups, drafts, compact, expanded, { expanded = !expanded }, onEdit, onAction)
                if (scrollActions) actions()
            }
            if (!scrollActions) actions()
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ScheduleFields(
    groups: List<ScheduleGroup>, drafts: Map<String, FieldDraft>, compact: Boolean, expanded: Boolean, toggle: () -> Unit,
    onEdit: (String, String) -> Unit, onAction: (String) -> Unit,
) {
    val advancedCard = remember { BringIntoViewRequester() }
    LaunchedEffect(expanded) {
        if (expanded) advancedCard.bringIntoView()
    }
    Column(
        Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(if (compact) 8.dp else 14.dp),
    ) {
        for (group in groups) {
            val advanced = group.rows.any { it is FormItem.Field && it.id == "timeout" }
            if (!compact && !advanced && group.title != null) {
                Text(group.title, Modifier.padding(start = 4.dp), style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            ConsoleGroupCard(if (advanced) Modifier.bringIntoViewRequester(advancedCard) else Modifier) {
                if (advanced) {
                    val summary = group.rows.filterIsInstance<FormItem.Field>().joinToString(" · ") {
                        val value = drafts.getValue(it.id).value.text
                        if (it.input == FormFieldInput.NUMBER) listOf(it.title, value, it.detail).joinToString(" ")
                        else value.ifBlank { it.detail }
                    }
                    Row(
                        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = toggle)
                            .heightIn(min = if (compact) 48.dp else 52.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(group.title.orEmpty(), style = MaterialTheme.typography.bodyLarge)
                        Text(if (expanded) "" else summary, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
                            textAlign = TextAlign.End, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Icon(painterResource(R.drawable.ic_chevron_right), null, Modifier.size(18.dp).rotate(if (expanded) 90f else 0f))
                    }
                    if (!expanded) return@ConsoleGroupCard
                }
                group.rows.forEachIndexed { index, row ->
                    if (advanced || index > 0) HorizontalDivider(Modifier.padding(start = 16.dp))
                    when (row) {
                        is FormItem.Picker -> if (row.id == "timing") ScheduleTiming(row, onAction) else FormPicker(row, onAction)
                        is FormItem.Field -> key(row.id) { ScheduleField(row, drafts.getValue(row.id), compact, onEdit) }
                        else -> Unit
                    }
                }
            }
        }
    }
}

@Composable
private fun ScheduleTiming(picker: FormItem.Picker, onAction: (String) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp)) {
        picker.options.forEachIndexed { index, option ->
            SegmentedButton(
                selected = option.selected, enabled = picker.enabled,
                onClick = { onAction(option.id) },
                shape = SegmentedButtonDefaults.itemShape(index, picker.options.size),
            ) { Text(option.label) }
        }
    }
}

@Composable
private fun ScheduleField(field: FormItem.Field, draft: FieldDraft, compact: Boolean, onEdit: (String, String) -> Unit) {
    val multiline = field.input == FormFieldInput.MULTILINE
    val number = field.input == FormFieldInput.NUMBER
    val colors = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodyLarge.copy(
        color = colors.onSurface, textAlign = if (multiline) TextAlign.Start else TextAlign.End,
    )
    val label = @Composable { Text(field.title, style = MaterialTheme.typography.bodyLarge) }
    val input = @Composable { modifier: Modifier ->
        BasicTextField(
            value = draft.value, onValueChange = { draft.change(it, field, onEdit) },
            enabled = field.enabled, singleLine = !multiline, minLines = if (multiline && !compact) 3 else 1,
            maxLines = if (multiline) 8 else 1, textStyle = style,
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(keyboardType = if (number) KeyboardType.Number else KeyboardType.Text),
            modifier = modifier.semantics { contentDescription = field.title },
            decorationBox = { inner ->
                Box(contentAlignment = if (multiline) Alignment.TopStart else Alignment.CenterEnd) {
                    if (draft.value.text.isEmpty() && !number) Text(field.detail, style = style, color = colors.onSurfaceVariant)
                    inner()
                }
            },
        )
    }
    if (multiline) {
        Column(
            Modifier.padding(horizontal = 16.dp, vertical = if (compact) 8.dp else 12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            label()
            input(Modifier.fillMaxWidth().heightIn(min = 48.dp))
        }
    } else {
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            label()
            input(Modifier.weight(1f).heightIn(min = if (compact) 48.dp else 52.dp))
            if (number) Text(field.detail)
        }
    }
}

@Composable
internal fun ConsoleNavigableToolForm(
    title: String,
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val close = page.navigation?.close
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            ConsoleTopBar(
                title = title,
                leading = {
                    ConsoleBarButton(
                        icon = R.drawable.ic_close,
                        description = close?.label ?: stringResource(R.string.close),
                        enabled = close?.enabled ?: true,
                        onClick = { onAction(close?.id ?: "close") },
                    )
                },
                trailing = {},
            )
        },
    ) { padding ->
        ConsoleToolForm(
            page = page,
            instanceKey = instanceKey,
            onEdit = onEdit,
            onAction = onAction,
            onOpenUrl = onOpenUrl,
            excludeNavigation = true,
            modifier = Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize().imePadding(),
        )
    }
}
