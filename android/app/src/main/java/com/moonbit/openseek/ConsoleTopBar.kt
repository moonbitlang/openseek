package com.moonbit.openseek

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
internal fun ConsoleTopBar(
    title: String,
    leading: @Composable () -> Unit,
    trailing: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    belowTitle: @Composable () -> Unit = {},
) {
    ConsoleTopBar(
        center = {
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        },
        leading = leading,
        trailing = trailing,
        modifier = modifier,
        contentModifier = contentModifier,
        belowTitle = belowTitle,
    )
}

@Composable
internal fun ConsoleTopBar(
    center: @Composable () -> Unit,
    leading: @Composable () -> Unit,
    trailing: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    belowTitle: @Composable () -> Unit = {},
) {
    ConsoleTopBarShell(
        modifier = modifier,
        contentModifier = contentModifier,
        belowTitle = belowTitle,
    ) {
        ConsoleCenteredBarLayout(
            leading = leading,
            trailing = trailing,
            center = center,
        )
    }
}

@Composable
internal fun ConsoleCenteredBarLayout(
    leading: @Composable () -> Unit,
    trailing: @Composable () -> Unit,
    center: @Composable () -> Unit,
    modifier: Modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 4.dp),
) {
    Layout(
        modifier = modifier,
        content = {
            Row(verticalAlignment = Alignment.CenterVertically) { leading() }
            Row(verticalAlignment = Alignment.CenterVertically) { trailing() }
            center()
        },
    ) { children, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val start = children[0].measure(loose)
        val end = children[1].measure(loose)
        val width = constraints.maxWidth
        val gap = 4.dp.roundToPx()
        val minStart = start.width + gap
        val maxEnd = (width - end.width - gap).coerceAtLeast(minStart)
        val label = children[2].measure(loose.copy(maxWidth = (maxEnd - minStart).coerceAtLeast(0)))
        val height = maxOf(constraints.minHeight, start.height, end.height, label.height)
        layout(width, height) {
            start.placeRelative(0, (height - start.height) / 2)
            end.placeRelative(width - end.width, (height - end.height) / 2)
            val idealX = (width - label.width) / 2
            val clampedX = idealX.coerceIn(minStart, (maxEnd - label.width).coerceAtLeast(minStart))
            label.placeRelative(clampedX, (height - label.height) / 2)
        }
    }
}

@Composable
internal fun ConsoleTopBarRow(
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    horizontalArrangement: Arrangement.Horizontal = Arrangement.spacedBy(4.dp),
    content: @Composable RowScope.() -> Unit,
) {
    ConsoleTopBarShell(
        modifier = modifier,
        contentModifier = contentModifier,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = horizontalArrangement,
            content = content,
        )
    }
}

@Composable
private fun ConsoleTopBarShell(
    modifier: Modifier = Modifier,
    contentModifier: Modifier = Modifier,
    belowTitle: @Composable () -> Unit = {},
    row: @Composable () -> Unit,
) {
    val topInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top)
    Surface(
        color = ConsoleTheme.colors.groupedBackground,
        contentColor = MaterialTheme.colorScheme.onSurface,
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .windowInsetsPadding(topInsets)
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
                .then(contentModifier),
        ) {
            row()
            belowTitle()
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

@Composable
internal fun ConsoleBarButton(
    icon: Int,
    description: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
) {
    IconButton(onClick = onClick, enabled = enabled) {
        Icon(painterResource(icon), contentDescription = description, modifier = Modifier.size(22.dp))
    }
}
