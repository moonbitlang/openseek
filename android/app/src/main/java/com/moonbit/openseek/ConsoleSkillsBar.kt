package com.moonbit.openseek

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
internal fun ConsoleSkillsBarOverlay(
    page: ConsoleSkillsPage,
    onAction: (String) -> Unit,
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    content: FormPage? = null,
    instanceKey: String = "",
    onContentEdit: (String, String) -> Unit = { _, _ -> },
    onContentAction: (String) -> Unit = {},
    onOpenUrl: (String) -> Unit = {},
    nativeBody: Boolean = content != null,
) {
    if (!nativeBody) {
        SkillsTopBar(page, onAction, modifier, contentModifier)
        return
    }
    Scaffold(
        modifier = modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        topBar = { SkillsTopBar(page, onAction, Modifier, contentModifier) },
    ) { padding ->
        Box(
            modifier = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding),
            contentAlignment = Alignment.Center,
        ) {
            if (content == null) {
                val loading = stringResource(R.string.loading)
                CircularProgressIndicator(Modifier.semantics { contentDescription = loading })
            } else {
                ConsoleToolForm(
                    page = content,
                    instanceKey = instanceKey,
                    onEdit = onContentEdit,
                    onAction = onContentAction,
                    onOpenUrl = onOpenUrl,
                    excludeNavigation = true,
                    skillsContent = true,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
}

@Composable
private fun SkillsTopBar(
    page: ConsoleSkillsPage,
    onAction: (String) -> Unit,
    modifier: Modifier,
    contentModifier: Modifier,
) {
    ConsoleTopBar(
        title = page.title,
        modifier = modifier,
        contentModifier = contentModifier,
        leading = {
            ConsoleBarButton(
                icon = if (page.detail) R.drawable.ic_arrow_back else R.drawable.ic_close,
                description = if (page.detail) {
                    stringResource(R.string.back)
                } else {
                    page.close.label.ifEmpty { stringResource(R.string.close) }
                },
                onClick = { onAction(page.close.id) },
                enabled = !page.close.disabled,
            )
        },
        trailing = {
            page.refresh?.let { refresh ->
                ConsoleBarButton(
                    icon = R.drawable.ic_refresh,
                    description = refresh.label.ifEmpty { stringResource(R.string.refresh) },
                    onClick = { onAction(refresh.id) },
                    enabled = !refresh.disabled,
                )
            }
        },
    ) {
        if (page.tabs.isNotEmpty()) SkillsTabs(page.tabs, onAction)
    }
}

@Composable
private fun SkillsTabs(tabs: List<SkillsAction>, onAction: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val segment = RoundedCornerShape(9.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 2.dp)
            .background(colors.surfaceContainer, RoundedCornerShape(12.dp))
            .padding(3.dp)
            .selectableGroup(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        tabs.forEach { tab ->
            val selection = if (tab.selected) {
                Modifier.background(ConsoleTheme.colors.cardSurface, segment)
                    .border(1.dp, colors.outlineVariant, segment)
            } else Modifier
            Text(
                text = tab.label,
                style = MaterialTheme.typography.labelLarge,
                color = if (tab.selected) colors.onSurface else colors.onSurfaceVariant,
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .alpha(if (tab.disabled) 0.38f else 1f)
                    .clip(segment)
                    .then(selection)
                    .selectable(
                        selected = tab.selected,
                        enabled = !tab.disabled,
                        role = Role.Tab,
                        onClick = { onAction(tab.id) },
                    )
                    .heightIn(min = 38.dp)
                    .wrapContentHeight()
                    .padding(6.dp),
            )
        }
    }
}
