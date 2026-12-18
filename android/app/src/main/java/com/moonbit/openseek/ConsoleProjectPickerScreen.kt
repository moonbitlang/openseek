package com.moonbit.openseek

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource

@Composable
internal fun ConsoleProjectPickerOverlay(
    page: FormPage,
    instanceKey: String,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    ConsoleNavigableToolForm(
        title = page.navigation?.title ?: stringResource(R.string.choose_project),
        showBack = false,
        page = page,
        instanceKey = instanceKey,
        onEdit = onEdit,
        onAction = onAction,
        onOpenUrl = onOpenUrl,
    )
}
