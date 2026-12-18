package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

internal sealed interface RecoveryMode

internal data class FormRecovery(
    val page: FormPage,
    val instanceKey: String,
    val onAction: (String) -> Unit,
    val onOpenUrl: (String) -> Unit,
) : RecoveryMode

internal data class HostRecovery(
    val title: String,
    val message: String,
    val onRetry: () -> Unit,
    val onOpenCloud: (() -> Unit)? = null,
) : RecoveryMode

// A content-area surface, not a modal window: the host keeps the top bar and drawer available.
@Composable
internal fun ConsoleRecoveryOverlay(mode: RecoveryMode, modifier: Modifier = Modifier) {
    Surface(modifier.fillMaxSize(), color = ConsoleTheme.colors.groupedBackground) {
        Box(Modifier.safeDrawingPadding(), contentAlignment = Alignment.Center) {
            key((mode as? FormRecovery)?.instanceKey) {
                Column(
                    Modifier.widthIn(max = 480.dp).verticalScroll(rememberScrollState()).padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    when (mode) {
                        is FormRecovery -> RecoveryFormContent(mode)
                        is HostRecovery -> {
                            RecoveryMessage(mode.title, mode.message)
                            Button(onClick = mode.onRetry) { Text(stringResource(R.string.retry)) }
                            mode.onOpenCloud?.let { open ->
                                FilledTonalButton(onClick = open) { Text(stringResource(R.string.open_cloud)) }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RecoveryFormContent(mode: FormRecovery) {
    for (item in mode.page.items) {
        when (item) {
            is FormItem.Text -> RecoveryMessage(item.title, item.detail, item.error)
            is FormItem.Notice -> FormBanner(item.title, item.error)
            is FormItem.Section -> Text(item.title, style = MaterialTheme.typography.titleMedium)
            is FormItem.Link -> TextButton(onClick = { mode.onOpenUrl(item.url) }) { Text(item.title) }
            is FormItem.Button -> {
                val click = { mode.onAction(item.id) }
                val label: @Composable RowScope.() -> Unit = {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(item.title)
                        if (item.detail.isNotEmpty()) Text(item.detail, style = MaterialTheme.typography.bodySmall)
                    }
                }
                when {
                    item.danger || item.id == "signOut" -> Button(
                        onClick = click, enabled = item.enabled, content = label,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = MaterialTheme.colorScheme.errorContainer,
                            contentColor = MaterialTheme.colorScheme.onErrorContainer,
                        ),
                    )
                    item.id == "retry" || item.id == "refresh" ->
                        Button(onClick = click, enabled = item.enabled, content = label)
                    else -> FilledTonalButton(onClick = click, enabled = item.enabled, content = label)
                }
            }
            else -> error("Unsupported recovery form item")
        }
    }
}

@Composable
private fun RecoveryMessage(title: String, message: String, error: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    SelectionContainer {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, textAlign = TextAlign.Center, color = if (error) colors.error else colors.onSurface,
                style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
            if (message.isNotEmpty()) Text(message, textAlign = TextAlign.Center,
                color = if (error) colors.error else colors.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
        }
    }
}
