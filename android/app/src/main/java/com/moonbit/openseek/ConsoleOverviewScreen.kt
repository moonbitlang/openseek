package com.moonbit.openseek

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource

@Composable
internal fun ConsoleOverviewOverlay(
    page: FormPage,
    instanceKey: String,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val close = page.navigation?.close
    Scaffold(
        modifier = modifier,
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            ConsoleTopBar(
                title = page.navigation?.title ?: stringResource(R.string.overview),
                leading = {
                    ConsoleBarButton(
                        R.drawable.ic_close, close?.label ?: stringResource(R.string.close),
                        onClick = { onAction(close?.id ?: "close") }, enabled = close?.enabled ?: true,
                    )
                },
                trailing = {},
            )
        },
    ) { padding ->
        ConsoleToolForm(
            page = page, instanceKey = instanceKey, onEdit = { _, _ -> },
            onAction = onAction, onOpenUrl = onOpenUrl, excludeNavigation = true,
            modifier = Modifier.fillMaxSize().padding(padding),
        )
    }
}
