package com.moonbit.openseek

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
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

@Composable
internal fun ConsoleSettingsOverlay(
    page: ConsoleSettings,
    onOverview: () -> Unit,
    onAction: (String) -> Unit,
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    formPage: FormPage? = null,
    appearancePage: SettingsAppearancePage? = null,
    instanceKey: String = "",
    onFormEdit: (String, String) -> Unit = { _, _ -> },
    onFormAction: (String) -> Unit = {},
    onAppearanceSelect: (token: String, optionId: String) -> Unit = { _, _ -> },
    onOpenUrl: (String) -> Unit = {},
    wideLayout: Boolean = false,
) {
    val close = { onAction(page.close) }
    Scaffold(
        modifier = modifier.fillMaxSize(),
        containerColor = ConsoleTheme.colors.groupedBackground,
        topBar = {
            ConsoleTopBar(
                title = if (page.overview) stringResource(R.string.settings) else page.title,
                contentModifier = contentModifier,
                leading = {
                    if (page.overview) {
                        ConsoleBarButton(R.drawable.ic_close, stringResource(R.string.close), close)
                    } else {
                        ConsoleBarButton(R.drawable.ic_arrow_back, stringResource(R.string.back), onOverview)
                    }
                },
                trailing = {
                    if (!page.overview) {
                        ConsoleBarButton(R.drawable.ic_close, stringResource(R.string.close), close)
                    }
                },
            )
        },
    ) { padding ->
        Row(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding()) {
            if (wideLayout || page.overview) {
                SettingsColumn(if (wideLayout) Modifier.width(280.dp) else Modifier) {
                    SettingsHomeContent(page, onAction)
                }
            }
            if (wideLayout) VerticalDivider()
            if (wideLayout || !page.overview) {
                Box(Modifier.weight(1f).fillMaxSize(), contentAlignment = Alignment.Center) {
                    when {
                        page.overview -> Icon(
                            painterResource(R.drawable.ic_settings), stringResource(R.string.settings),
                            modifier = Modifier.size(64.dp), tint = MaterialTheme.colorScheme.outline,
                        )
                        appearancePage != null -> ConsoleSettingsAppearanceContent(appearancePage, onAppearanceSelect)
                        formPage != null -> {
                            ConsoleToolForm(
                                page = formPage,
                                instanceKey = instanceKey,
                                onEdit = onFormEdit,
                                onAction = onFormAction,
                                onOpenUrl = onOpenUrl,
                                modifier = Modifier.fillMaxSize(),
                                archiveContent = { archive ->
                                    ConsoleArchiveSettings(archive, instanceKey, onFormEdit, onFormAction)
                                },
                            )
                            ConsoleArchiveConfirmation(formPage, onFormAction)
                        }
                        page.hosted -> Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CircularProgressIndicator()
                            Text(stringResource(R.string.loading), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        else -> SettingsColumn { SettingsFormContent(page, onAction) }
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsColumn(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) { content() }
}

@Composable
private fun SettingsHomeContent(
    page: ConsoleSettings,
    onAction: (String) -> Unit,
) {
    // MobileShellPanels derives the detail title from the current navigation section.
    val active = page.sections.singleOrNull { !page.overview && it.label == page.title }
    val accountSection = page.sections.firstOrNull { it.id == "general" }
    val otherSections = page.sections.filter { it.id != accountSection?.id }

    if (accountSection != null) {
        ConsoleGroupCard {
            SettingsSectionRow(
                section = accountSection,
                identity = page.identity,
                isAccount = true,
                active = accountSection == active,
                onClick = { onAction(accountSection.id) },
            )
        }
    }

    if (otherSections.isNotEmpty()) {
        ConsoleGroupCard {
            otherSections.forEachIndexed { index, section ->
                SettingsSectionRow(
                    section = section,
                    identity = page.identity,
                    isAccount = false,
                    active = section == active,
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
}

@Composable
private fun SettingsSectionRow(
    section: SettingsControl,
    identity: AccountIdentity,
    isAccount: Boolean,
    active: Boolean,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .then(
                if (active) Modifier.background(MaterialTheme.colorScheme.secondaryContainer).semantics { selected = true }
                else Modifier.clickable(enabled = !section.disabled, role = Role.Button, onClick = onClick),
            )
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
                    painter = painterResource(sectionIconRes(section.id)),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(22.dp),
                )
            }
        }
        Column(Modifier.weight(1f)) {
            Text(
                text = section.label,
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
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
        }
        Icon(
            painter = painterResource(R.drawable.ic_chevron_right),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(18.dp),
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsFormContent(
    page: ConsoleSettings,
    onAction: (String) -> Unit,
) {
    val successColor = ConsoleTheme.colors.success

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

    page.rows.forEach { row ->
        ConsoleGroupCard {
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
                if (row.controls.isNotEmpty()) {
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
            val isDestructive = control.kind == "destructive"
            FilledTonalButton(
                onClick = { onAction(control.id) },
                enabled = !control.disabled,
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.filledTonalButtonColors(
                    containerColor = if (isDestructive) {
                        MaterialTheme.colorScheme.errorContainer
                    } else {
                        MaterialTheme.colorScheme.surfaceContainerHigh
                    },
                    contentColor = if (isDestructive) {
                        MaterialTheme.colorScheme.onErrorContainer
                    } else {
                        MaterialTheme.colorScheme.onSurface
                    },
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
                if (control.kind == "link") {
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

private fun sectionIconRes(id: String): Int = when (id) {
    "account" -> R.drawable.ic_person
    "general" -> R.drawable.ic_settings
    "appearance" -> R.drawable.ic_palette
    "devices", "remote" -> R.drawable.ic_server
    "connectors" -> R.drawable.ic_plug
    "archived-chats", "data" -> R.drawable.ic_archive
    "engine" -> R.drawable.ic_memory
    else -> R.drawable.ic_settings
}
