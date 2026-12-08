package com.moonbit.openseek

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConsoleSettingsOverlay(
    page: ConsoleSettings,
    darkTheme: Boolean,
    onOverview: () -> Unit,
    onAction: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val groupedBg = if (darkTheme) MoonBitColors.DarkGroupedBackground else MoonBitColors.LightGroupedBackground

    if (page.showsWebContent) {
        Surface(
            color = groupedBg,
            contentColor = MaterialTheme.colorScheme.onBackground,
            modifier = modifier.fillMaxWidth(),
        ) {
            Column(modifier = Modifier.statusBarsPadding()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(56.dp)
                        .padding(horizontal = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = page.title,
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 56.dp),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        IconButton(onClick = onOverview) {
                            Icon(
                                painter = painterResource(R.drawable.ic_arrow_back),
                                contentDescription = stringResource(R.string.back),
                                modifier = Modifier.size(22.dp),
                            )
                        }
                        Spacer(Modifier.weight(1f))
                        IconButton(onClick = { onAction(page.close) }) {
                            Icon(
                                painter = painterResource(R.drawable.ic_close),
                                contentDescription = stringResource(R.string.close),
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    }
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        }
        return
    }

    val topTitle = when {
        page.overview -> stringResource(R.string.settings)
        page.picker != null -> page.picker.title
        else -> page.title
    }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        containerColor = groupedBg,
        topBar = {
            Column {
                CenterAlignedTopAppBar(
                    title = {
                        Text(
                            text = topTitle,
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                            textAlign = TextAlign.Center,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    navigationIcon = {
                        if (page.overview) {
                            IconButton(onClick = { onAction(page.close) }) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_close),
                                    contentDescription = stringResource(R.string.close),
                                    modifier = Modifier.size(22.dp),
                                )
                            }
                        } else {
                            IconButton(onClick = {
                                val picker = page.picker
                                if (picker != null) onAction(picker.close) else onOverview()
                            }) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_arrow_back),
                                    contentDescription = stringResource(R.string.back),
                                    modifier = Modifier.size(22.dp),
                                )
                            }
                        }
                    },
                    actions = {
                        if (!page.overview) {
                            IconButton(onClick = { onAction(page.close) }) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_close),
                                    contentDescription = stringResource(R.string.close),
                                    modifier = Modifier.size(22.dp),
                                )
                            }
                        }
                    },
                    colors = TopAppBarDefaults.centerAlignedTopAppBarColors(
                        containerColor = groupedBg,
                    ),
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        },
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            when {
                page.overview -> SettingsHomeContent(page = page, onAction = onAction)
                page.picker != null -> SettingsPickerContent(picker = page.picker, onAction = onAction)
                else -> SettingsFormContent(page = page, darkTheme = darkTheme, onAction = onAction)
            }
        }
    }
}

@Composable
private fun SettingsHomeContent(
    page: ConsoleSettings,
    onAction: (String) -> Unit,
) {
    // Match iOS: General carries the primary account card on current builds, falling back to legacy Account.
    val accountSection = page.sections.firstOrNull { it.sourceId == "settings-tab-general" }
        ?: page.sections.firstOrNull { it.sourceId == "settings-tab-account" }
    val otherSections = page.sections.filter { it.id != accountSection?.id }

    if (accountSection != null) {
        SettingsCard {
            SettingsSectionRow(
                section = accountSection,
                identity = page.identity,
                isAccount = true,
                onClick = { onAction(accountSection.id) },
            )
        }
    }

    if (otherSections.isNotEmpty()) {
        SettingsCard {
            otherSections.forEachIndexed { index, section ->
                SettingsSectionRow(
                    section = section,
                    identity = page.identity,
                    isAccount = false,
                    onClick = { onAction(section.id) },
                )
                if (index < otherSections.lastIndex) {
                    HorizontalDivider(
                        modifier = Modifier.padding(start = 60.dp),
                        color = MaterialTheme.colorScheme.outlineVariant,
                    )
                }
            }
        }
    }

    val prefs = page.accountPreferences
    if (prefs.isNotEmpty()) {
        SettingsCard {
            prefs.forEachIndexed { index, row ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = row.title,
                            style = MaterialTheme.typography.bodyLarge,
                            modifier = Modifier.weight(1f),
                        )
                        SettingsControlsRow(controls = row.controls, onAction = onAction)
                    }
                    if (row.detail.isNotEmpty()) {
                        Text(
                            text = row.detail,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    row.values.forEach { value ->
                        Text(
                            text = value,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                if (index < prefs.lastIndex) {
                    HorizontalDivider(
                        modifier = Modifier.padding(start = 16.dp),
                        color = MaterialTheme.colorScheme.outlineVariant,
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsSectionRow(
    section: SettingsControl,
    identity: AccountIdentity,
    isAccount: Boolean,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clickable(enabled = !section.disabled, role = Role.Button, onClick = onClick)
            .alpha(if (section.disabled) 0.45f else 1f)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (isAccount && identity.name.isNotEmpty()) {
            AccountAvatar(name = identity.name, url = identity.avatar, size = 34.dp)
        } else {
            Box(modifier = Modifier.size(32.dp), contentAlignment = Alignment.Center) {
                Icon(
                    painter = painterResource(sectionIconRes(section.sourceId)),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(22.dp),
                )
            }
        }
        Text(
            text = section.label,
            style = MaterialTheme.typography.bodyLarge,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (isAccount && identity.name.isNotEmpty()) {
            Text(
                text = identity.name,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Icon(
            painter = painterResource(R.drawable.ic_chevron_right),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(18.dp),
        )
    }
}

@Composable
private fun SettingsPickerContent(
    picker: SettingsChoices,
    onAction: (String) -> Unit,
) {
    SettingsCard {
        picker.options.forEachIndexed { index, option ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
                    .semantics { selected = option.selected }
                    .clickable(enabled = !option.disabled, role = Role.Button) { onAction(option.id) }
                    .alpha(if (option.disabled) 0.45f else 1f)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = option.label,
                    style = MaterialTheme.typography.bodyLarge,
                    modifier = Modifier.weight(1f),
                )
                if (option.selected) {
                    Icon(
                        painter = painterResource(R.drawable.ic_check),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
            if (index < picker.options.lastIndex) {
                HorizontalDivider(
                    modifier = Modifier.padding(start = 16.dp),
                    color = MaterialTheme.colorScheme.outlineVariant,
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsFormContent(
    page: ConsoleSettings,
    darkTheme: Boolean,
    onAction: (String) -> Unit,
) {
    val successColor = if (darkTheme) MoonBitColors.OnlineGreenDark else MoonBitColors.OnlineGreen

    if (page.heading != null) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = page.heading,
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                modifier = Modifier.weight(1f),
            )
            if (page.actions.isNotEmpty()) {
                SettingsControlsRow(controls = page.actions, onAction = onAction)
            }
        }
    } else if (page.actions.isNotEmpty()) {
        SettingsControlsRow(controls = page.actions, onAction = onAction)
    }

    val accountPrefIds = page.accountPreferences.map { it.id }.toSet()
    val visibleRows = page.rows.filter { it.id !in accountPrefIds }

    visibleRows.forEach { row ->
        SettingsCard {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (row.title.isNotEmpty()) {
                    Text(
                        text = row.title,
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                    )
                }
                if (row.detail.isNotEmpty()) {
                    Text(
                        text = row.detail,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (row.values.isNotEmpty() || row.avatar != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (row.avatar != null) {
                            AccountAvatar(name = row.values.firstOrNull() ?: "", url = row.avatar, size = 34.dp)
                        }
                        row.values.forEach { value ->
                            Text(text = value, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
                row.statuses.forEach { status ->
                    when (status.kind) {
                        SettingsStatus.Kind.CODE -> {
                            SelectionContainer {
                                Text(
                                    text = status.text,
                                    style = MaterialTheme.typography.bodyMedium.copy(
                                        fontFamily = FontFamily.Monospace,
                                        fontWeight = FontWeight.Medium,
                                    ),
                                    color = MaterialTheme.colorScheme.onSurface,
                                )
                            }
                        }
                        SettingsStatus.Kind.SUCCESS, SettingsStatus.Kind.ERROR -> {
                            val tint = if (status.kind == SettingsStatus.Kind.ERROR) {
                                MaterialTheme.colorScheme.error
                            } else {
                                successColor
                            }
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Icon(
                                    painter = painterResource(
                                        if (status.kind == SettingsStatus.Kind.ERROR) R.drawable.ic_warning
                                        else R.drawable.ic_check
                                    ),
                                    contentDescription = null,
                                    tint = tint,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text(
                                    text = status.text,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = tint,
                                )
                            }
                        }
                        SettingsStatus.Kind.STATUS -> {
                            Text(
                                text = status.text,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
                if (row.controls.isNotEmpty() && row.controls.all { it.kind == "segment" }) {
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        row.controls.forEachIndexed { idx, control ->
                            SegmentedButton(
                                selected = control.selected,
                                enabled = !control.disabled,
                                onClick = { onAction(control.id) },
                                shape = SegmentedButtonDefaults.itemShape(index = idx, count = row.controls.size),
                                icon = {},
                                label = {
                                    Text(
                                        text = control.label,
                                        textAlign = TextAlign.Center,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                },
                            )
                        }
                    }
                } else if (row.controls.isNotEmpty()) {
                    SettingsControlsRow(controls = row.controls, onAction = onAction)
                }
            }
        }
    }

    page.alerts.forEach { alert ->
        Text(
            text = alert,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.error,
            modifier = Modifier.padding(horizontal = 4.dp),
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SettingsControlsRow(
    controls: List<SettingsControl>,
    onAction: (String) -> Unit,
) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        controls.forEach { control ->
            if (control.kind == "toggle") {
                Switch(
                    checked = control.selected,
                    enabled = !control.disabled,
                    onCheckedChange = { onAction(control.id) },
                )
            } else if (control.danger) {
                OutlinedButton(
                    onClick = { onAction(control.id) },
                    enabled = !control.disabled,
                    shape = RoundedCornerShape(14.dp),
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.error.copy(alpha = 0.45f)),
                    colors = ButtonDefaults.outlinedButtonColors(
                        contentColor = MaterialTheme.colorScheme.error,
                    ),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                    modifier = Modifier.heightIn(min = 44.dp),
                ) {
                    Text(
                        text = control.label,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            } else {
                FilledTonalButton(
                    onClick = { onAction(control.id) },
                    enabled = !control.disabled,
                    shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.filledTonalButtonColors(
                        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                        contentColor = MaterialTheme.colorScheme.onSurface,
                    ),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                    modifier = Modifier.heightIn(min = 44.dp),
                ) {
                    Text(
                        text = control.label,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (control.kind == "picker") {
                        Spacer(Modifier.width(6.dp))
                        Icon(
                            painter = painterResource(R.drawable.ic_unfold_more),
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                    } else if (control.kind == "link") {
                        Spacer(Modifier.width(6.dp))
                        Icon(
                            painter = painterResource(R.drawable.ic_open_in_new),
                            contentDescription = null,
                            modifier = Modifier.size(16.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsCard(content: @Composable () -> Unit) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface,
        contentColor = MaterialTheme.colorScheme.onSurface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            content()
        }
    }
}

private fun sectionIconRes(sourceId: String): Int = when (sourceId) {
    "settings-tab-account" -> R.drawable.ic_person
    "settings-tab-general" -> R.drawable.ic_settings
    "settings-tab-appearance" -> R.drawable.ic_tune
    "settings-tab-devices", "settings-tab-remote" -> R.drawable.ic_laptop
    "settings-tab-connectors" -> R.drawable.ic_extension
    "settings-tab-archived-chats", "settings-tab-data" -> R.drawable.ic_archive
    "settings-tab-engine" -> R.drawable.ic_memory
    else -> R.drawable.ic_settings
}
