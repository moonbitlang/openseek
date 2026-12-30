package com.moonbit.openseek

import android.content.res.Configuration
import android.os.Build
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt
import org.json.JSONObject

internal data class ChatBannerAction(
    val id: String,
    val label: String,
    val enabled: Boolean,
    val danger: Boolean,
)

internal enum class ChatBannerKind { ARCHIVED, SCHEDULED, UNAVAILABLE }

internal data class ChatBannerState(
    val token: String,
    val kind: ChatBannerKind,
    val title: String,
    val detail: String,
    val action: ChatBannerAction?,
) {
    companion object {
        fun decode(data: JSONObject?): ChatBannerState? {
            if (data == null) return null
            val kind = when (data.text("kind")) {
                "archived" -> ChatBannerKind.ARCHIVED
                "scheduled" -> ChatBannerKind.SCHEDULED
                "unavailable" -> ChatBannerKind.UNAVAILABLE
                else -> return null
            }
            return ChatBannerState(
                data.id("token"), kind, data.text("title"), data.text("detail"),
                data.optionalObject("action")?.let {
                    ChatBannerAction(it.id(), it.text("label"), it.bool("enabled"), it.text("kind") == "destructive")
                },
            )
        }
    }
}

internal sealed interface ComposerBottomBar {
    data object Hidden : ComposerBottomBar
    data class Editable(val editor: ComposerEditor) : ComposerBottomBar
    data class ReadOnly(val banner: ChatBannerState) : ComposerBottomBar
}

internal fun resolveBottomBar(
    editor: ComposerEditor?,
    banner: ChatBannerState?,
    visible: Boolean,
): ComposerBottomBar = when {
    !visible -> ComposerBottomBar.Hidden
    banner != null -> ComposerBottomBar.ReadOnly(banner)
    editor != null && !editor.covered -> ComposerBottomBar.Editable(editor)
    else -> ComposerBottomBar.Hidden
}

private const val ExpansionMillis = 200
private val ComposerInset = 7.dp
private val ComposerRadius = 24.dp
private val ComposerShape = RoundedCornerShape(ComposerRadius)
private val ButtonShape = CircleShape
private val ButtonSize = 38.dp
private val TextInset = 10.dp

@Composable
internal fun ConsoleComposer(
    bottomBar: ComposerBottomBar,
    session: ComposerSession,
    controls: ComposerControls,
    darkTheme: Boolean,
    canvasColor: Color,
    focusToken: String?,
    consumeFocus: (String) -> Unit,
    onBannerAction: (token: String, id: String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val files = rememberComposerAttachments(session)
    val editor = when (bottomBar) {
        ComposerBottomBar.Hidden -> return
        is ComposerBottomBar.ReadOnly -> {
            ReadOnlyComposerBar(bottomBar.banner, onBannerAction)
            return
        }
        is ComposerBottomBar.Editable -> bottomBar.editor
    }
    key(editor.token) {
        val panel = controls.forEditor(editor.token)
        val focus = remember { FocusRequester() }
        val keyboard = LocalSoftwareKeyboardController.current
        var fieldFocused by remember { mutableStateOf(false) }
        LaunchedEffect(focusToken) {
            if (focusToken == editor.token) {
                focus.requestFocus()
                keyboard?.show()
                consumeFocus(editor.token)
            }
        }
        val configuration = LocalConfiguration.current
        val hardwareFocus = fieldFocused && configuration.keyboard != Configuration.KEYBOARD_NOKEYS &&
            configuration.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO
        val forced = session.value.text.isNotEmpty() || files.reading || panel?.hasAttachments == true
        val themeColors = ConsoleTheme.colors
        val borderColor = if (fieldFocused) MaterialTheme.colorScheme.outline else themeColors.composerBorder
        val fadeBrush = remember(canvasColor) {
            Brush.verticalGradient(
                0f to Color.Transparent,
                0.65f to canvasColor.copy(alpha = 0.92f),
                1f to canvasColor,
            )
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState(), reverseScrolling = true)) {
            ComposerContext(controls, editor.token, session::control, onOpenUrl = onOpenUrl)
            Box(Modifier.fillMaxWidth()) {
                Column(Modifier.matchParentSize()) {
                    Spacer(Modifier.fillMaxWidth().height(40.dp).background(fadeBrush))
                    Spacer(Modifier.fillMaxSize().background(canvasColor))
                }
                ConsoleFloatingSurface(
                    shape = ComposerShape,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                    color = themeColors.composerSurface,
                    elevation = ConsoleElevation.BorderedFloating,
                    border = BorderStroke(1.dp, borderColor),
                ) {
                    Column {
                        ComposerTray(panel, session::control)
                        ComposerRows(
                            session = session,
                            editor = editor,
                            files = files,
                            forced = forced || hardwareFocus,
                            focus = focus,
                            onFocusChange = { fieldFocused = it },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ReadOnlyComposerBar(banner: ChatBannerState, onBannerAction: (String, String) -> Unit) {
    val theme = ConsoleTheme.colors
    val colors = MaterialTheme.colorScheme
    ConsoleFloatingSurface(
        shape = ComposerShape,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
        color = theme.composerSurface,
        elevation = ConsoleElevation.BorderedFloating,
        border = BorderStroke(1.dp, theme.composerBorder),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 12.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(banner.title, style = MaterialTheme.typography.titleSmall)
                if (banner.detail.isNotEmpty()) {
                    Text(banner.detail, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
            }
            banner.action?.let { action ->
                FilledTonalButton(
                    onClick = { onBannerAction(banner.token, action.id) },
                    enabled = action.enabled,
                    modifier = Modifier.heightIn(min = 48.dp),
                    colors = if (action.danger) ButtonDefaults.filledTonalButtonColors(
                        containerColor = colors.errorContainer,
                        contentColor = colors.onErrorContainer,
                    ) else ButtonDefaults.filledTonalButtonColors(),
                ) {
                    Text(action.label)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ComposerRows(
    session: ComposerSession,
    editor: ComposerEditor,
    files: ComposerAttachments,
    forced: Boolean,
    focus: FocusRequester,
    onFocusChange: (Boolean) -> Unit,
) {
    @Composable
    fun Attach() {
        editor.attach?.let { ComposerButton(it, files.reading, files.pick) }
    }

    @Composable
    fun Actions() {
        Row(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (action in editor.actions) key(action.intent) {
                ComposerButton(action, files.reading) { session.activate(action) }
            }
        }
    }

    val ime = WindowInsets.ime
    val source = WindowInsets.imeAnimationSource
    val target = WindowInsets.imeAnimationTarget
    val systemAnimation = Build.VERSION.SDK_INT >= 30
    val expanded = forced || (!systemAnimation && WindowInsets.isImeVisible)
    val fallback = animateFloatAsState(
        targetValue = if (expanded) 1f else 0f,
        animationSpec = tween(ExpansionMillis, easing = FastOutSlowInEasing),
        label = "ComposerExpand",
    )
    Layout(
        modifier = Modifier.fillMaxWidth().padding(ComposerInset).clipToBounds(),
        content = {
            Box { Attach() }
            Actions()
            MessageField(
                session, editor, files,
                Modifier.clipToBounds().focusRequester(focus).onFocusChanged { onFocusChange(it.isFocused) },
            )
        },
    ) { children, constraints ->
        val width = constraints.maxWidth
        val attach = children[0].measure(Constraints(maxWidth = width))
        val actions = children[1].measure(Constraints(maxWidth = width - attach.width))
        val buttonsHeight = maxOf(ButtonSize.roundToPx(), attach.height, actions.height)
        val gap = 6.dp.roundToPx()
        val travel = buttonsHeight + gap
        // A resize between two visible keyboards is not a show/hide transition.
        val keyboard = if (systemAnimation) {
            val start = source.getBottom(this)
            val end = target.getBottom(this)
            val current = ime.getBottom(this)
            if (minOf(start, end) == 0 && start != end) {
                (current.toFloat() / maxOf(start, end)).coerceIn(0f, 1f)
            } else if (current > 0) 1f else 0f
        } else 0f
        val p = maxOf(keyboard, fallback.value)
        val offset = (travel * p).roundToInt()
        // Track expansion 1:1 via placement while keeping the field's measured
        // width constant across the animation so BasicTextField doesn't re-layout
        // text at every intermediate pixel width.
        val inset = TextInset.roundToPx()
        val collapsedStart = maxOf(inset, attach.width + 4.dp.roundToPx())
        val collapsedEnd = maxOf(inset, actions.width + ComposerInset.roundToPx())
        val reserve = if (forced) 0f else 1f - p
        val start = inset + ((collapsedStart - inset) * reserve).roundToInt()
        val fieldWidth = if (!forced && p == 0f) {
            width - collapsedStart - collapsedEnd
        } else {
            width - inset * 2
        }
        val field = children[2].measure(Constraints.fixedWidth(fieldWidth.coerceAtLeast(0)))
        val rowHeight = maxOf(field.height, buttonsHeight)
        layout(width, rowHeight + offset) {
            field.placeRelative(start, (rowHeight - field.height) / 2)
            val y = rowHeight + offset - buttonsHeight
            attach.placeRelative(0, y + (buttonsHeight - attach.height) / 2)
            actions.placeRelative(width - actions.width, y + (buttonsHeight - actions.height) / 2)
        }
    }
}

@Composable
private fun MessageField(
    session: ComposerSession,
    editor: ComposerEditor,
    files: ComposerAttachments,
    modifier: Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface, lineHeight = 25.6.sp, letterSpacing = 0.sp)
    CompositionLocalProvider(LocalClipboardManager provides files.clipboard) {
        BasicTextField(
            value = session.value,
            onValueChange = session::change,
            maxLines = 6,
            textStyle = style,
            cursorBrush = SolidColor(colors.primary),
            modifier = modifier.onPreviewKeyEvent { session.key(it, files.reading) }.then(files.modifier),
            decorationBox = { field ->
                Box(
                    Modifier.fillMaxWidth().heightIn(min = ButtonSize).padding(vertical = 5.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (session.value.text.isEmpty()) {
                        Text(
                            text = editor.placeholder,
                            style = style,
                            color = ConsoleTheme.colors.composerPlaceholder,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    field()
                }
            },
        )
    }
}

@Composable
private fun ComposerButton(
    action: ComposerAction,
    reading: Boolean,
    activate: () -> Unit,
) {
    val enabled = action.enabled && (!reading || action.command == ComposerCommand.Stop)
    val isPrimaryAction = action.command != ComposerCommand.Attach
    val interactions = remember { MutableInteractionSource() }
    val hovered by interactions.collectIsHoveredAsState()
    val focused by interactions.collectIsFocusedAsState()
    val colors = MaterialTheme.colorScheme
    val containerColor = when {
        isPrimaryAction && enabled -> colors.onSurface
        isPrimaryAction -> colors.surfaceContainerHigh
        hovered || focused -> colors.onSurface.copy(alpha = 0.08f)
        else -> Color.Transparent
    }
    val tint = when {
        isPrimaryAction && enabled -> colors.surface
        isPrimaryAction -> colors.onSurfaceVariant.copy(alpha = 0.45f)
        enabled -> colors.onSurfaceVariant
        else -> colors.onSurfaceVariant.copy(alpha = 0.4f)
    }
    Box(
        modifier = Modifier
            .size(ButtonSize)
            .clip(ButtonShape)
            .background(containerColor, ButtonShape)
            .clickable(
                interactionSource = interactions,
                indication = LocalIndication.current,
                enabled = enabled,
                role = Role.Button,
                onClick = activate,
            ),
        contentAlignment = Alignment.Center,
    ) {
        val icon = Modifier.size(18.dp).clearAndSetSemantics { contentDescription = action.label }
        val iconRes = when (action.command) {
            ComposerCommand.Attach -> R.drawable.ic_add
            ComposerCommand.Stop -> R.drawable.ic_stop
            ComposerCommand.Goal -> R.drawable.ic_goal
            ComposerCommand.Send -> if (action.intent == "saveQueue") R.drawable.ic_check else R.drawable.ic_send
        }
        if (action.command == ComposerCommand.Attach && reading) {
            CircularProgressIndicator(icon, strokeWidth = 2.dp, color = tint)
        } else {
            Icon(painterResource(iconRes), null, icon, tint = tint)
        }
    }
}
