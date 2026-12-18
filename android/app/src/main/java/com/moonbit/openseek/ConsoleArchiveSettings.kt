package com.moonbit.openseek

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.first

@Composable
internal fun ConsoleArchiveSettings(
    item: FormItem.Archive,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
) {
    val archive = item.archive
    Column(Modifier.fillMaxWidth().padding(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        ConsoleGroupCard {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                archive.summary.forEachIndexed { index, line ->
                    if (index == 0) Text(line, style = MaterialTheme.typography.titleMedium)
                    else Text(line, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                archive.filter?.let { filter ->
                    key(instanceKey, filter.id) { ArchiveSearch(filter, onEdit) }
                }
                if (archive.groups.isEmpty() && archive.empty != null) {
                    Text(archive.empty, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        for (group in archive.groups) {
            SettingsGroup(group.title) {
                group.rows.forEachIndexed { index, row ->
                    if (index > 0) HorizontalDivider(Modifier.padding(start = 16.dp))
                    key(row.id) { ArchiveChatRow(row, onAction) }
                }
            }
        }
    }
}

// A pending prompt belongs to the snapshot, even if the archive row scrolls out of the lazy list.
@Composable
internal fun ConsoleArchiveConfirmation(page: FormPage, onAction: (String) -> Unit) {
    for (item in page.items) {
        if (item is FormItem.Archive) item.archive.confirmation?.let {
            SettingsConfirmationDialog(it.title, it.message, it.cancel, it.confirm, onAction)
        }
    }
}

@Composable
private fun ArchiveSearch(filter: ArchiveFilter, onEdit: (String, String) -> Unit) {
    var value by remember { mutableStateOf(TextFieldValue(filter.value)) }
    val failure = LocalFormEditFailure.current
    var pending by remember(failure) { mutableStateOf<String?>(null) }
    LaunchedEffect(filter.value, failure) {
        // Result snapshots can trail the IME by several keystrokes.
        snapshotFlow { value.composition }.first { it == null }
        if (pending == null || pending == filter.value) {
            pending = null
            if (value.text != filter.value) value = value.copy(text = filter.value)
        }
    }
    fun change(next: TextFieldValue) {
        val changed = value.text != next.text
        value = next
        if (changed) {
            pending = next.text
            onEdit(filter.id, next.text)
        }
    }
    OutlinedTextField(
        value = value, onValueChange = ::change, singleLine = true,
        modifier = Modifier.fillMaxWidth(),
        label = { Text(filter.label) },
        leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        trailingIcon = {
            if (value.text.isNotEmpty()) {
                IconButton(onClick = { change(TextFieldValue()) }) {
                    Icon(painterResource(R.drawable.ic_close), stringResource(R.string.clear_search))
                }
            }
        },
    )
}

@Composable
private fun ArchiveChatRow(row: ArchiveRow, onAction: (String) -> Unit) {
    val openChat = row.open?.let { open ->
        Modifier.clickable(enabled = open.enabled, role = Role.Button) { onAction(open.id) }
    } ?: Modifier
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).then(openChat).heightIn(min = 48.dp)
                .padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(row.title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (row.badge != null) {
                Surface(shape = CircleShape, color = MaterialTheme.colorScheme.secondaryContainer) {
                    Text(row.badge, Modifier.padding(horizontal = 8.dp, vertical = 3.dp), style = MaterialTheme.typography.labelSmall)
                }
            }
        }
        if (row.actions.isNotEmpty()) {
            Box {
                var expanded by remember { mutableStateOf(false) }
                IconButton(onClick = { expanded = true }, enabled = row.actions.any { it.enabled }) {
                    Icon(painterResource(R.drawable.ic_more_vertical), stringResource(R.string.more_options))
                }
                ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }) {
                    for (action in row.actions) {
                        DropdownMenuItem(
                            text = { Text(action.label) },
                            enabled = action.enabled,
                            colors = if (action.danger) MenuDefaults.itemColors(textColor = MaterialTheme.colorScheme.error)
                                else MenuDefaults.itemColors(),
                            onClick = {
                                expanded = false
                                onAction(action.id)
                            },
                        )
                    }
                }
            }
        }
    }
}
