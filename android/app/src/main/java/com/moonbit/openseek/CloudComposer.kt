package com.moonbit.openseek

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp

private const val ExpansionMillis = 220

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CloudComposer(
    session: ComposerSession,
    controls: ComposerControls,
    visible: Boolean,
    focusToken: String?,
    consumeFocus: () -> Unit,
) {
    val files = rememberComposerAttachments(session)
    val editor = session.editor ?: return
    if (!visible || editor.covered) return
    key(editor.token) {
        val panel = controls.forEditor(editor.token)
        val focus = remember { FocusRequester() }
        val manager = LocalFocusManager.current
        val keyboard = LocalSoftwareKeyboardController.current
        var focused by remember { mutableStateOf(false) }
        val imeTargetVisible = WindowInsets.imeAnimationTarget.getBottom(LocalDensity.current) > 0
        var previousTarget by remember { mutableStateOf(imeTargetVisible) }
        LaunchedEffect(imeTargetVisible) {
            if (focused && previousTarget && !imeTargetVisible) manager.clearFocus()
            previousTarget = imeTargetVisible
        }
        val expanded = focused || session.value.text.isNotEmpty() || files.reading || panel?.hasAttachments == true
        val expansion by animateFloatAsState(
            targetValue = if (expanded) 1f else 0f,
            animationSpec = tween(ExpansionMillis),
            label = "Composer expansion",
        )
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            LaunchedEffect(focusToken) {
                if (focusToken == editor.token) {
                    if (!editor.disabled) {
                        focus.requestFocus()
                        keyboard?.show()
                    }
                    consumeFocus()
                }
            }
            Column(Modifier.heightIn(max = maxHeight * 0.8f)
                .verticalScroll(rememberScrollState(), reverseScrolling = true)
                .padding(horizontal = 10.dp, vertical = 8.dp)) {
                ComposerContext(panel, session::control)
                Surface(
                    shape = RoundedCornerShape(lerp(28.dp, 22.dp, expansion)),
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                    shadowElevation = 2.dp,
                ) {
                    Column {
                        Column(Modifier.fillMaxWidth().animateContentSize(tween(ExpansionMillis))) {
                            ComposerTray(panel, session::control)
                        }
                        Box(Modifier.fillMaxWidth().padding(4.dp)) {
                            MessageField(session, editor, files, expansion,
                                Modifier.focusRequester(focus).onFocusChanged { focused = it.isFocused })
                            editor.actions.firstOrNull { it.id == "attach" }?.let { attach ->
                                IconButton(onClick = files::pick, enabled = attach.enabled && !files.reading,
                                    modifier = Modifier.align(Alignment.BottomStart)) {
                                    if (files.reading) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                                    else Icon(Icons.Default.Add, attach.label, Modifier.size(28.dp))
                                }
                            }
                            Row(Modifier.align(Alignment.BottomEnd)) {
                                for (action in editor.actions) if (action.id != "attach") key(action.id) {
                                    ComposerButton(action, files.reading) { session.activate(action) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// One field stays mounted across both layouts so expansion preserves the IME selection.
@Composable
private fun MessageField(
    session: ComposerSession, editor: ComposerEditor, files: ComposerAttachments,
    expansion: Float, modifier: Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val style = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface)
    CompositionLocalProvider(LocalClipboardManager provides files.clipboard) {
        BasicTextField(
            value = session.value,
            onValueChange = session::change,
            enabled = !editor.disabled,
            maxLines = 6,
            textStyle = style,
            cursorBrush = SolidColor(colors.primary),
            modifier = Modifier.fillMaxWidth()
                .padding(horizontal = lerp(48.dp, 12.dp, expansion))
                .padding(bottom = 48.dp * expansion)
                .then(modifier).onPreviewKeyEvent { session.key(it, files.reading) }.then(files.modifier),
            decorationBox = { field ->
                Box(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp),
                    contentAlignment = BiasAlignment(-expansion, 0f)) {
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (session.value.text.isEmpty()) Text(editor.placeholder, style = style,
                            color = colors.onSurfaceVariant, maxLines = 1)
                        field()
                    }
                }
            },
        )
    }
}

@Composable
private fun ComposerButton(action: ComposerAction, reading: Boolean, activate: () -> Unit) {
    FilledIconButton(onClick = activate, enabled = action.enabled && (!reading || action.id == "stop"),
        modifier = Modifier.semantics { contentDescription = action.label }) {
        if (action.id == "stop") {
            Box(Modifier.size(14.dp).background(LocalContentColor.current, RoundedCornerShape(3.dp)))
        } else {
            val rotation = if (LocalLayoutDirection.current == LayoutDirection.Ltr) 90f else -90f
            Icon(Icons.AutoMirrored.Filled.ArrowBack, null, Modifier.rotate(rotation))
        }
    }
}
