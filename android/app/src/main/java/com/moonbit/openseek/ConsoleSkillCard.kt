package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal data class SkillDetailHeader(
    val title: String,
    val badge: FormItem.Badge?,
    val description: String?,
) : FormItem

internal fun skillDetailRows(rows: List<FormItem>): List<FormItem> {
    val first = rows.indexOfFirst { it is FormItem.Section }
    if (first < 0 || rows.getOrNull(first + 1) is FormItem.Button) return rows
    val title = (rows[first] as FormItem.Section).title
    val badge = rows.getOrNull(first + 1) as? FormItem.Badge
    val next = first + if (badge == null) 1 else 2
    val description = (rows.getOrNull(next) as? FormItem.Text)?.takeUnless { it.error }?.title
    val header = SkillDetailHeader(title, badge, description)
    return rows.take(first) + header + rows.drop(if (description == null) next else next + 1)
}

@Composable
internal fun SkillTitle(title: String, modifier: Modifier = Modifier) {
    Text(title, modifier = modifier, style = MaterialTheme.typography.titleMedium,
        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Normal,
        color = MaterialTheme.colorScheme.onSurface)
}

@Composable
internal fun SkillDetailHeading(header: SkillDetailHeader) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SkillTitle(header.title, Modifier.weight(1f, fill = false).semantics { heading() })
            header.badge?.let { FormBadge(it.title) }
        }
        header.description?.let { description ->
            SelectionContainer {
                Text(description, style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
internal fun SkillCard(card: FormItem.SkillCard, onAction: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val type = MaterialTheme.typography
    Surface(
        onClick = { onAction(card.preview.id) },
        enabled = card.preview.enabled,
        modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
        shape = MaterialTheme.shapes.large,
        color = ConsoleTheme.colors.cardSurface,
        contentColor = colors.onSurface,
    ) {
        Column(Modifier.padding(vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.padding(horizontal = 16.dp).heightIn(min = 40.dp)) {
                SkillTitle(card.title, Modifier.weight(1f))
                if (card.menu.isNotEmpty()) {
                    SkillActions(card.menu, onAction, Modifier.align(Alignment.Top))
                }
            }
            if (card.preview.detail.isNotEmpty()) {
                Text(card.preview.detail, modifier = Modifier.padding(horizontal = 16.dp),
                    style = type.bodySmall, color = colors.onSurfaceVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            Row(
                Modifier.fillMaxWidth().padding(start = 12.dp, end = 16.dp, top = 4.dp).heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                card.badge?.let {
                    FormBadge(it.title, Modifier.align(Alignment.Bottom).padding(end = 8.dp, bottom = 4.dp))
                }
                Spacer(Modifier.weight(1f))
                card.progress?.let {
                    Text(it.title, style = type.labelMedium, color = colors.onSurfaceVariant)
                }
                card.primary?.let { action ->
                    FilledTonalButton(onClick = { onAction(action.id) }, enabled = action.enabled) {
                        Text(action.title)
                    }
                }
            }
        }
    }
}

@Composable
private fun SkillActions(actions: List<FormItem.Button>, onAction: (String) -> Unit, modifier: Modifier) {
    var expanded by remember { mutableStateOf(false) }
    Box(modifier) {
        IconButton(onClick = { expanded = true }) {
            Icon(painterResource(R.drawable.ic_more_vertical), stringResource(R.string.more_options))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            for (action in actions) DropdownMenuItem(
                text = { Text(action.title, color = if (action.danger) MaterialTheme.colorScheme.error else LocalContentColor.current) },
                enabled = action.enabled,
                onClick = {
                    expanded = false
                    onAction(action.id)
                },
            )
        }
    }
}
