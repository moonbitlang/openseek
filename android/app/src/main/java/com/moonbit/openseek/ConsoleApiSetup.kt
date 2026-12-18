package com.moonbit.openseek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

@Composable
internal fun ConsoleApiSetupOverlay(
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    ConsoleFullScreenForm(page, instanceKey, onEdit, onAction, onOpenUrl)
}

@Composable
internal fun ConsoleFullScreenForm(
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val navigation = page.navigation
    val close = navigation?.close
    // System Back must not bypass a disabled setup dismissal.
    BackHandler { if (close != null && close.enabled) onAction(close.id) }
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = ConsoleTheme.colors.groupedBackground,
        topBar = {
            ConsoleTopBar(
                title = navigation?.title.orEmpty(),
                leading = {
                    if (close != null) {
                        ConsoleBarButton(R.drawable.ic_close, close.label, { onAction(close.id) }, close.enabled)
                    }
                },
                trailing = {},
            )
        },
    ) { padding ->
        ConsoleToolForm(
            page, instanceKey, onEdit, onAction, onOpenUrl,
            modifier = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding(),
        )
    }
}
