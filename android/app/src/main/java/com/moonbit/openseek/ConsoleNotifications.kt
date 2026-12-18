package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal enum class NotificationCorner { TOP_LEFT, TOP_RIGHT, BOTTOM_LEFT, BOTTOM_RIGHT }

internal sealed interface NotificationItem {
    val id: String
    val message: String
    val dismiss: FormControl?

    data class Toast(
        override val id: String, override val message: String, override val dismiss: FormControl,
    ) : NotificationItem

    data class Checkout(
        override val id: String, override val message: String, override val dismiss: FormControl?,
        val toggle: FormControl?, val details: String?,
    ) : NotificationItem
}

internal data class NotificationsPanel(
    val token: String, val corner: NotificationCorner, val items: List<NotificationItem>,
) {
    companion object {
        fun decode(data: JSONObject?): NotificationsPanel? = runCatching {
            val obj = requireNotNull(data)
            val corner = when (obj.text("corner")) {
                "top-left" -> NotificationCorner.TOP_LEFT
                "top-right" -> NotificationCorner.TOP_RIGHT
                "bottom-left" -> NotificationCorner.BOTTOM_LEFT
                "bottom-right" -> NotificationCorner.BOTTOM_RIGHT
                else -> error("Unknown notification corner")
            }
            val items = obj.objects("items") { row ->
                val id = row.id()
                val message = row.text("message")
                when {
                    id == "checkout" -> NotificationItem.Checkout(
                        id, message, row.optionalObject("dismiss")?.overlayControl(),
                        row.optionalObject("toggle")?.overlayControl(), row.nullableText("details"),
                    )
                    id.startsWith("toast:") -> NotificationItem.Toast(
                        id, message, row.getJSONObject("dismiss").overlayControl(),
                    )
                    else -> error("Unknown notification item")
                }
            }
            NotificationsPanel(obj.id("token"), corner, items)
        }.getOrNull()
    }
}

// Mount last in shell_overlays, above both chat and full-screen tools. The shared layer owns expiry.
@Composable
internal fun ConsoleNotificationsOverlay(
    panel: NotificationsPanel?,
    onAction: (token: String, id: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (panel == null || panel.items.isEmpty()) return
    val alignment = when (panel.corner) {
        NotificationCorner.TOP_LEFT -> AbsoluteAlignment.TopLeft
        NotificationCorner.TOP_RIGHT -> AbsoluteAlignment.TopRight
        NotificationCorner.BOTTOM_LEFT -> AbsoluteAlignment.BottomLeft
        NotificationCorner.BOTTOM_RIGHT -> AbsoluteAlignment.BottomRight
    }
    val compact = panel.items.singleOrNull() is NotificationItem.Toast
    Box(
        modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding(),
        contentAlignment = alignment,
    ) {
        Column(
            Modifier.widthIn(max = 440.dp).verticalScroll(rememberScrollState()).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            for (item in panel.items) key(item.id) {
                NotificationCard(item, compact) { onAction(panel.token, it) }
            }
        }
    }
}

@Composable
private fun NotificationCard(item: NotificationItem, compact: Boolean, perform: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    ConsoleFloatingSurface(
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        color = if (compact) colors.inverseSurface else ConsoleTheme.colors.cardSurface,
        contentColor = if (compact) colors.inverseOnSurface else colors.onSurface,
    ) {
        Column {
            Row(
                Modifier.heightIn(min = 48.dp).padding(start = 16.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (item.dismiss == null) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Text(item.message, modifier = Modifier.weight(1f, fill = !compact).padding(vertical = 10.dp),
                    style = MaterialTheme.typography.bodyMedium)
                item.dismiss?.let { dismiss ->
                    ConsoleBarButton(R.drawable.ic_close, dismiss.label, { perform(dismiss.id) }, dismiss.enabled)
                }
            }
            if (item is NotificationItem.Checkout) {
                item.toggle?.let { toggle ->
                    TextButton(onClick = { perform(toggle.id) }, enabled = toggle.enabled,
                        modifier = Modifier.padding(horizontal = 8.dp)) { Text(toggle.label) }
                }
                item.details?.let { details ->
                    Surface(
                        color = colors.surfaceContainer, shape = MaterialTheme.shapes.small,
                        modifier = Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
                    ) {
                        SelectionContainer {
                            Text(details, Modifier.padding(12.dp), style = MaterialTheme.typography.bodySmall,
                                fontFamily = FontFamily.Monospace)
                        }
                    }
                }
            }
        }
    }
}
