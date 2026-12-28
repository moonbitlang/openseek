package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal data class SkillList(val controls: List<FormItem>, val cards: List<SkillCardModel>)

internal data class SkillCardModel(
    val preview: FormItem.Button,
    val install: FormItem.Button?,
    val toggle: FormItem.Toggle?,
    val status: FormItem.Text?,
    val more: List<FormItem.Button>,
)

// Only list sections begin with a preview action.
internal fun splitSkillCards(rows: List<FormItem>): SkillList? {
    val sections = rows.indices.filter { rows[it] is FormItem.Section }
    val first = sections.firstOrNull() ?: return null
    val cards = sections.mapIndexed { index, start ->
        val preview = rows.getOrNull(start + 1) as? FormItem.Button ?: return null
        if (!preview.id.startsWith("preview:")) return null
        val end = sections.getOrNull(index + 1) ?: rows.size
        val actions = rows.subList(start + 2, end)
        val (install, more) = actions.filterIsInstance<FormItem.Button>().partition { it.id.startsWith("install:") }
        SkillCardModel(
            preview = preview,
            install = install.singleOrNull(),
            toggle = actions.filterIsInstance<FormItem.Toggle>().singleOrNull(),
            status = actions.filterIsInstance<FormItem.Text>().singleOrNull(),
            more = more,
        )
    }
    return SkillList(rows.subList(0, first), cards)
}

@Composable
internal fun SkillTitle(title: String, modifier: Modifier = Modifier) {
    Text(title, modifier = modifier, style = MaterialTheme.typography.titleMedium,
        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.onSurface)
}

@Composable
internal fun SkillCard(card: SkillCardModel, onAction: (String) -> Unit) {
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
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.heightIn(min = 40.dp)) {
                SkillTitle(card.preview.title, Modifier.weight(1f))
                if (card.more.isNotEmpty()) {
                    SkillActions(card.more, onAction, Modifier.align(Alignment.Top))
                }
            }
            if (card.preview.detail.isNotEmpty()) {
                Text(card.preview.detail, style = type.bodySmall, color = colors.onSurfaceVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            card.status?.let {
                Text(it.title, modifier = Modifier.padding(top = 4.dp), style = type.labelMedium,
                    color = colors.onSurfaceVariant)
            }
            if (card.install != null || card.toggle != null) Row(
                Modifier.align(Alignment.End).padding(top = 4.dp).heightIn(min = 48.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                card.install?.let { install ->
                    FilledTonalButton(onClick = { onAction(install.id) }, enabled = install.enabled) {
                        Text(install.title)
                    }
                }
                card.toggle?.let { toggle ->
                    Switch(checked = toggle.on, enabled = toggle.enabled,
                        onCheckedChange = { onAction(toggle.id) },
                        modifier = Modifier.semantics { contentDescription = "${card.preview.title}, ${toggle.title}" })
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
