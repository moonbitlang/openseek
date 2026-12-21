package com.moonbit.openseek

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal data class AppearanceOption(val id: String, val label: String, val selected: Boolean)
internal data class AppearanceRow(
    val id: String, val label: String, val detail: String, val options: List<AppearanceOption>,
)
internal data class AppearanceGroup(val title: String, val rows: List<AppearanceRow>)
internal data class SettingsAppearancePage(val token: String, val groups: List<AppearanceGroup>) {
    companion object {
        fun decode(data: JSONObject?): SettingsAppearancePage? = runCatching {
            val obj = requireNotNull(data)
            val groups = obj.objects("groups") { group ->
                AppearanceGroup(group.text("title"), group.objects("rows") { row ->
                    AppearanceRow(row.id(), row.text("label"), row.text("detail"), row.objects("options") {
                        AppearanceOption(it.id(), it.text("label"), it.bool("selected"))
                    })
                })
            }
            require(groups.isNotEmpty())
            SettingsAppearancePage(obj.id("token"), groups)
        }.getOrNull()
    }
}

@Composable
internal fun ConsoleSettingsAppearanceContent(
    page: SettingsAppearancePage,
    onSelect: (token: String, optionId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        for (group in page.groups) {
            SettingsGroup(group.title) {
                group.rows.forEachIndexed { index, row ->
                    if (index > 0) HorizontalDivider(Modifier.padding(start = 16.dp))
                    AppearancePicker(row) { option -> onSelect(page.token, option.id) }
                }
            }
        }
    }
}

@Composable
internal fun SettingsGroup(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 12.dp).semantics { heading() },
        )
        ConsoleGroupCard(content = content)
    }
}

@Composable
private fun AppearancePicker(row: AppearanceRow, onSelect: (AppearanceOption) -> Unit) {
    var expanded by remember(row.id) { mutableStateOf(false) }
    val current = row.options.firstOrNull { it.selected }
    Box {
        Column(
            Modifier.fillMaxWidth().clickable(enabled = row.options.isNotEmpty(), role = Role.Button) { expanded = true }
                .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(row.label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                if (current != null) {
                    Text(current.label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.End)
                }
                Icon(painterResource(R.drawable.ic_unfold_more), null, Modifier.size(20.dp))
            }
            if (row.detail.isNotEmpty()) {
                Text(row.detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        // Material's menu scrolls within the height of six choices plus its content padding.
        ConsoleDropdownMenu(expanded, onDismissRequest = { expanded = false }, modifier = Modifier.heightIn(max = 304.dp)) {
            for (option in row.options) {
                DropdownMenuItem(
                    text = { Text(option.label) },
                    trailingIcon = {
                        if (option.selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
                    },
                    modifier = Modifier.semantics { selected = option.selected },
                    onClick = {
                        expanded = false
                        onSelect(option)
                    },
                )
            }
        }
    }
}
