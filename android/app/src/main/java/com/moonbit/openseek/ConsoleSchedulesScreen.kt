package com.moonbit.openseek

import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource

internal enum class SchedulesPage { LIST, EDIT }

@Composable
internal fun ConsoleSchedulesOverlay(
    kind: SchedulesPage,
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    ConsoleNavigableToolForm(
        title = page.navigation?.title.orEmpty(),
        showBack = kind == SchedulesPage.EDIT,
        page = page,
        instanceKey = instanceKey,
        onEdit = onEdit,
        onAction = onAction,
        onOpenUrl = onOpenUrl,
    )
}

@Composable
internal fun ConsoleNavigableToolForm(
    title: String,
    showBack: Boolean,
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val close = page.navigation?.close
    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            ConsoleTopBar(
                title = title,
                leading = {
                    ConsoleBarButton(
                        icon = if (showBack) R.drawable.ic_arrow_back else R.drawable.ic_close,
                        description = if (showBack) stringResource(R.string.back)
                            else close?.label ?: stringResource(R.string.close),
                        enabled = close?.enabled ?: true,
                        onClick = { onAction(close?.id ?: "close") },
                    )
                },
                trailing = {},
            )
        },
    ) { padding ->
        ConsoleToolForm(
            page = page,
            instanceKey = instanceKey,
            onEdit = onEdit,
            onAction = onAction,
            onOpenUrl = onOpenUrl,
            excludeNavigation = true,
            modifier = Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize().imePadding(),
        )
    }
}
