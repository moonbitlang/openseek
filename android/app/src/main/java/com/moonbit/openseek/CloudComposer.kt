package com.moonbit.openseek

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private const val ExpansionMillis = 200
private val ComposerInset = 7.dp
private val ComposerRadius = 24.dp
private val ComposerShape = RoundedCornerShape(ComposerRadius)
private val ButtonShape = CircleShape
private val ButtonSize = 38.dp
private val TextInset = 10.dp

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CloudComposer(
    session: ComposerSession,
    controls: ComposerControls,
    visible: Boolean,
    darkTheme: Boolean,
    canvasColor: Color,
    focusToken: String?,
    consumeFocus: () -> Unit,
) {
    val files = rememberComposerAttachments(session)
    val editor = session.editor ?: return
    if (!visible) return
    key(editor.token) {
        val panel = controls.forEditor(editor.token)
        val focus = remember { FocusRequester() }
        val keyboard = LocalSoftwareKeyboardController.current
        var fieldFocused by remember { mutableStateOf(false) }
        LaunchedEffect(focusToken) {
            if (focusToken == editor.token) {
                focus.requestFocus()
                keyboard?.show()
                consumeFocus()
            }
        }
        // Current visibility can stay true until the keyboard finishes sliding out.
        val imeTargetVisible = WindowInsets.imeAnimationTarget.getBottom(LocalDensity.current) > 0
        val expanded = imeTargetVisible || session.value.text.isNotEmpty() || files.reading || panel?.hasAttachments == true
        val themeColors = ConsoleTheme.colors
        val borderColor = if (fieldFocused) MaterialTheme.colorScheme.outline else themeColors.composerBorder
        val fadeBrush = remember(canvasColor) {
            Brush.verticalGradient(
                0f to Color.Transparent,
                0.35f to canvasColor.copy(alpha = 0.92f),
                0.55f to canvasColor,
                1f to canvasColor,
            )
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState(), reverseScrolling = true)) {
            ComposerContext(panel, session::control)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(fadeBrush)
                    .padding(start = 12.dp, end = 12.dp, top = 10.dp, bottom = 10.dp),
            ) {
                Surface(
                    modifier = Modifier.consoleFloatingShadow(ComposerShape),
                    shape = ComposerShape,
                    color = themeColors.composerSurface,
                    border = BorderStroke(1.dp, borderColor),
                ) {
                    Column {
                        ComposerTray(panel, session::control)
                        ComposerRows(
                            session = session,
                            editor = editor,
                            files = files,
                            expanded = expanded,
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
private fun ComposerRows(
    session: ComposerSession,
    editor: ComposerEditor,
    files: ComposerAttachments,
    expanded: Boolean,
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

    val progress = animateFloatAsState(
        targetValue = if (expanded) 1f else 0f,
        animationSpec = tween(ExpansionMillis, easing = FastOutSlowInEasing),
        label = "ComposerExpand",
    )
    val showInline by remember { derivedStateOf { progress.value < 0.99f } }
    val hasAttach = editor.attach != null
    val leadingShift = if (hasAttach) ButtonSize + 4.dp - TextInset else 0.dp
    val leadingShiftPx = with(LocalDensity.current) { leadingShift.toPx() }
    val trailingReserve = if (editor.actions.isEmpty()) {
        TextInset
    } else {
        ButtonSize * editor.actions.size + 6.dp * (editor.actions.size - 1) + ComposerInset
    }

    Column(Modifier.padding(ComposerInset)) {
        Box(
            modifier = Modifier.fillMaxWidth(),
            contentAlignment = Alignment.CenterStart,
        ) {
            MessageField(
                session = session,
                editor = editor,
                files = files,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(
                        start = TextInset,
                        end = if (expanded) TextInset else trailingReserve + leadingShift,
                    )
                    .graphicsLayer {
                        translationX = (1f - progress.value) * leadingShiftPx
                    }
                    .focusRequester(focus)
                    .onFocusChanged { onFocusChange(it.isFocused) },
            )
            if (showInline && hasAttach) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .graphicsLayer {
                            val p = progress.value
                            alpha = (1f - p * 2.2f).coerceIn(0f, 1f)
                        },
                ) {
                    Attach()
                }
            }
            if (showInline && editor.actions.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .graphicsLayer {
                            val p = progress.value
                            alpha = (1f - p * 2.2f).coerceIn(0f, 1f)
                        },
                ) {
                    Actions()
                }
            }
        }
        AnimatedVisibility(
            visible = expanded,
            enter = fadeIn(tween(ExpansionMillis, easing = FastOutSlowInEasing)) +
                expandVertically(tween(ExpansionMillis, easing = FastOutSlowInEasing), Alignment.Bottom, clip = false),
            exit = fadeOut(tween(ExpansionMillis / 2)) +
                shrinkVertically(tween(ExpansionMillis, easing = FastOutSlowInEasing), Alignment.Bottom, clip = false),
        ) {
            Row(
                modifier = Modifier.padding(top = 6.dp).heightIn(min = ButtonSize),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Attach()
                Spacer(Modifier.weight(1f))
                Actions()
            }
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
