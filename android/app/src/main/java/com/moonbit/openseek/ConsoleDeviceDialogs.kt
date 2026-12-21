package com.moonbit.openseek

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

internal enum class DeviceDialogPage { ADD, REMOVE }

@Composable
internal fun ConsoleDeviceDialogsOverlay(
    kind: DeviceDialogPage,
    page: FormPage,
    instanceKey: String,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    when (kind) {
        DeviceDialogPage.ADD -> ConsoleFullScreenForm(page, instanceKey, { _, _ -> }, onAction, onOpenUrl)
        DeviceDialogPage.REMOVE -> {
            val remove = page.items.filterIsInstance<FormItem.Button>().single()
            val body = page.items.filterIsInstance<FormItem.Text>().joinToString("\n\n") {
                listOf(it.title, it.detail).filter(String::isNotEmpty).joinToString("\n")
            }
            SettingsConfirmationDialog(
                title = page.navigation?.title.orEmpty(),
                message = body,
                cancel = page.navigation?.close,
                confirm = FormControl(remove.id, remove.title, remove.enabled, remove.danger),
                onAction = onAction,
            )
        }
    }
}

@Composable
internal fun SettingsConfirmationDialog(
    title: String,
    message: String,
    cancel: FormControl?,
    confirm: FormControl,
    onAction: (String) -> Unit,
) {
    fun dismiss() {
        if (cancel != null && cancel.enabled) onAction(cancel.id)
    }
    AlertDialog(
        onDismissRequest = ::dismiss,
        title = { Text(title) },
        text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
        dismissButton = {
            if (cancel != null) {
                TextButton(onClick = ::dismiss, enabled = cancel.enabled) { Text(cancel.label) }
            }
        },
        confirmButton = {
            TextButton(
                onClick = { onAction(confirm.id) }, enabled = confirm.enabled,
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
            ) { Text(confirm.label) }
        },
    )
}
