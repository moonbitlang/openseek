package com.moonbit.openseek

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.animateDp
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private const val ExpansionMillis = 220
private val ComposerInset = 7.dp
private val ComposerRadius = 24.dp
private val ComposerShape = RoundedCornerShape(ComposerRadius)
private val ButtonShape = RoundedCornerShape(ComposerRadius - ComposerInset)
private val ButtonSize = 36.dp
private val TextInset = 16.dp - ComposerInset

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CloudComposer(
    session: ComposerSession,
    controls: ComposerControls,
    visible: Boolean,
    darkTheme: Boolean,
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
        val shadow = if (darkTheme) Color.Black else Color(0x8014171A)
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState(), reverseScrolling = true)
            .padding(horizontal = 12.dp, vertical = 8.dp)) {
            ComposerContext(panel, session::control)
            Surface(
                modifier = Modifier.shadow(4.dp, ComposerShape, clip = false, ambientColor = shadow, spotColor = shadow),
                shape = ComposerShape,
                color = if (darkTheme) Color(0xFF303030) else MoonBitColors.LightCanvas,
                border = BorderStroke(1.dp, if (darkTheme) Color(0xFF434343) else MoonBitColors.LightOutline),
            ) {
                Column {
                    ComposerTray(panel, session::control)
                    ComposerRows(session, editor, files, darkTheme, expanded, focus)
                }
            }
        }
    }
}

@Composable
private fun ComposerRows(
    session: ComposerSession, editor: ComposerEditor, files: ComposerAttachments,
    darkTheme: Boolean, expanded: Boolean, focus: FocusRequester,
) {
    val state = remember { MutableTransitionState(expanded) }
    state.targetState = expanded
    val transition = rememberTransition(state, label = "Composer")
    // Only the buttons change rows. The field keeps its focus, selection and IME connection.
    val inline = state.isIdle && !state.currentState
    val slide by transition.animateDp({ tween(ExpansionMillis) }, label = "Text") {
        if (it) 0.dp else ButtonSize - TextInset
    }

    @Composable
    fun Attach() {
        editor.attach?.let { ComposerButton(it, files.reading, darkTheme, files::pick) }
    }

    @Composable
    fun Actions() {
        for (action in editor.actions) key(action.intent) {
            ComposerButton(action, files.reading, darkTheme) { session.activate(action) }
        }
    }

    Column(Modifier.padding(ComposerInset)) {
        val leading = inline && editor.attach != null
        val trailing = inline && editor.actions.isNotEmpty()
        Row(
            Modifier.padding(start = if (leading) 0.dp else TextInset, end = if (trailing) 0.dp else TextInset),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (leading) Attach()
            MessageField(session, editor, files, darkTheme, Modifier.weight(1f)
                .offset { IntOffset(if (inline || editor.attach == null) 0 else slide.roundToPx(), 0) }
                .focusRequester(focus))
            if (trailing) Row(Modifier.padding(start = ComposerInset)) { Actions() }
        }
        if (!inline) {
            transition.AnimatedVisibility(
                visible = { it },
                enter = expandVertically(tween(ExpansionMillis), Alignment.Bottom, clip = false),
                exit = shrinkVertically(tween(ExpansionMillis), Alignment.Bottom, clip = false),
            ) {
                Row(Modifier.padding(top = 6.dp).heightIn(min = ButtonSize)) {
                    Attach()
                    Spacer(Modifier.weight(1f))
                    Actions()
                }
            }
        }
    }
}

@Composable
private fun MessageField(
    session: ComposerSession, editor: ComposerEditor, files: ComposerAttachments,
    darkTheme: Boolean, modifier: Modifier,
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
                Box(Modifier.fillMaxWidth().heightIn(min = ButtonSize).padding(vertical = 5.dp),
                    contentAlignment = Alignment.CenterStart) {
                    if (session.value.text.isEmpty()) Text(editor.placeholder, style = style,
                        color = if (darkTheme) Color(0xFF979797) else Color(0xFFABAEB4), maxLines = 1)
                    field()
                }
            },
        )
    }
}

@Composable
private fun ComposerButton(
    action: ComposerAction, reading: Boolean, darkTheme: Boolean, activate: () -> Unit,
) {
    val enabled = action.enabled && (!reading || action.intent == ComposerIntent.Stop)
    val interactions = remember { MutableInteractionSource() }
    val hovered by interactions.collectIsHoveredAsState()
    val pressed by interactions.collectIsPressedAsState()
    val focused by interactions.collectIsFocusedAsState()
    val highlighted = enabled && (hovered || pressed || focused)
    val colors = MaterialTheme.colorScheme
    val tint = when {
        !enabled -> colors.onSurfaceVariant.copy(alpha = 0.5f)
        darkTheme || highlighted -> colors.onSurface
        else -> colors.secondary
    }
    Box(Modifier.size(ButtonSize)
        .background(if (highlighted) colors.onSurface.copy(alpha = 0.1f) else Color.Transparent, ButtonShape)
        .clickable(interactions, indication = null, enabled = enabled, role = Role.Button, onClick = activate),
        contentAlignment = Alignment.Center) {
        val icon = Modifier.size(16.dp).clearAndSetSemantics { contentDescription = action.label }
        val glyph = when (action.intent) {
            ComposerIntent.Attach -> "\uEA60"
            ComposerIntent.Stop -> "\uEBA5"
            ComposerIntent.SetGoal -> "\uEBF8"
            ComposerIntent.SaveQueue -> "\uEB4B"
            else -> null
        }
        when {
            action.intent == ComposerIntent.Attach && reading -> CircularProgressIndicator(icon, strokeWidth = 2.dp)
            glyph == null -> Icon(painterResource(R.drawable.ic_composer_return), null, icon, tint = tint)
            else -> {
                val assets = LocalContext.current.assets
                val codicons = remember(assets) { FontFamily(Font("assets/codicon.ttf", assets)) }
                val size = with(LocalDensity.current) { 16.dp.toSp() }
                Text(glyph, icon, color = tint, fontFamily = codicons, fontSize = size, lineHeight = size, letterSpacing = 0.sp)
            }
        }
    }
}
