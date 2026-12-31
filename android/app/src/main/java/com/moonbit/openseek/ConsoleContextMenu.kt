package com.moonbit.openseek

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONObject

// The three overlay domains use the same control wire format as form navigation.
internal fun JSONObject.overlayControl() = FormControl(
    id(), text("label"), bool("enabled"),
    danger = when (text("kind")) {
        "button" -> false
        "destructive" -> true
        else -> error("Unknown overlay control")
    },
    selected = if (has("selected") && !isNull("selected")) bool("selected") else false,
    badge = if (has("badge") && !isNull("badge")) text("badge").takeIf { it.isNotEmpty() } else null,
)

internal data class ContextMenuPanel(
    val token: String,
    val title: String,
    val copy: FormControl,
    val items: List<FormControl>,
) {
    companion object {
        fun decode(data: JSONObject?): ContextMenuPanel? = runCatching {
            val obj = requireNotNull(data)
            ContextMenuPanel(
                obj.id("token"), obj.text("title"), obj.getJSONObject("copy").overlayControl(),
                obj.objects("items") { it.overlayControl() },
            )
        }.getOrNull()
    }
}

internal typealias ContextMenuCommand = (token: String, id: String, done: (Boolean) -> Unit) -> Unit

internal class ContextMenuController {
    private val consumed = mutableSetOf<String>()

    fun chooseItem(panel: ContextMenuPanel, id: String, dispatch: ContextMenuCommand) {
        if (consumed.add(panel.token)) dispatch(panel.token, id) {}
    }

    fun chooseCopy(panel: ContextMenuPanel, dispatch: ContextMenuCommand, writeClipboard: (String) -> Unit) {
        if (!consumed.add(panel.token)) return
        dispatch(panel.token, panel.copy.id) { completed ->
            if (completed) writeClipboard(panel.title)
        }
    }

    fun dismiss(panel: ContextMenuPanel, dispatch: ContextMenuCommand) {
        chooseItem(panel, "cancel", dispatch)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConsoleContextMenuOverlay(
    panel: ContextMenuPanel?,
    controller: ContextMenuController,
    onCommand: ContextMenuCommand,
) {
    if (panel == null) return
    val context = LocalContext.current
    val dismiss = { controller.dismiss(panel, onCommand) }
    key(panel.token) {
        ModalBottomSheet(
            onDismissRequest = dismiss,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = ConsoleTheme.colors.cardSurface,
        ) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 12.dp)) {
                SelectionContainer {
                    Text(panel.title, Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
                        style = MaterialTheme.typography.titleMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
                HorizontalDivider()
                for (item in panel.items) ContextMenuRow(item) {
                    controller.chooseItem(panel, item.id, onCommand)
                }
                ContextMenuRow(panel.copy) {
                    controller.chooseCopy(panel, onCommand) { text ->
                        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        clipboard.setPrimaryClip(ClipData.newPlainText(panel.copy.label, text))
                    }
                }
                HorizontalDivider()
                TextButton(onClick = dismiss, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                    Text(stringResource(R.string.cancel))
                }
            }
        }
    }
}

@Composable
private fun ContextMenuRow(item: FormControl, onClick: () -> Unit) {
    Box(
        Modifier.fillMaxWidth().clickable(enabled = item.enabled, role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp).padding(horizontal = 20.dp, vertical = 12.dp),
        contentAlignment = androidx.compose.ui.Alignment.CenterStart,
    ) {
        Text(item.label, modifier = Modifier.alpha(if (item.enabled) 1f else 0.38f),
            color = if (item.danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
    }
}
