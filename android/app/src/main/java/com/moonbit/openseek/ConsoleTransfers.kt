package com.moonbit.openseek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics

internal enum class TransferPage { EXPORT, FILE, IMPORT, GITHUB }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConsoleTransfersOverlay(
    transferPage: TransferPage,
    page: FormPage,
    instanceKey: String,
    downloadsSupported: Boolean,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
    onOpenUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val title = page.navigation?.title.orEmpty()
    val close = page.navigation?.close
    val canClose by rememberUpdatedState(close?.enabled != false)
    val dismiss: () -> Unit = { if (canClose) onAction(close?.id ?: "close") }
    val closeButton: @Composable () -> Unit = {
        ConsoleBarButton(R.drawable.ic_close, close?.label ?: stringResource(R.string.close), dismiss, canClose)
    }
    if (transferPage == TransferPage.GITHUB) {
        BackHandler(onBack = dismiss)
        Scaffold(
            modifier = modifier.fillMaxSize().semantics { paneTitle = title },
            containerColor = ConsoleTheme.colors.groupedBackground,
            topBar = { ConsoleTopBar(title, leading = closeButton, trailing = {}) },
        ) { padding ->
            ConsoleToolForm(
                page, instanceKey, onEdit, onAction, onOpenUrl,
                modifier = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding(),
            )
        }
        return
    }

    key(instanceKey) {
        val sheetState = rememberModalBottomSheetState(
            skipPartiallyExpanded = true,
            confirmValueChange = { it != SheetValue.Hidden || canClose },
        )
        val unavailable = transferPage == TransferPage.EXPORT && !downloadsSupported
        val form = if (unavailable) page.copy(items = page.items.map {
            if (it is FormItem.Button && it.id == "download") it.copy(enabled = false) else it
        }) else page
        ModalBottomSheet(
            onDismissRequest = dismiss,
            sheetState = sheetState,
            modifier = modifier.semantics { paneTitle = title },
            containerColor = ConsoleTheme.colors.groupedBackground,
        ) {
            Column(Modifier.fillMaxWidth().imePadding()) {
                FormHeader(title, closeButton)
                ConsoleToolForm(
                    form, instanceKey, onEdit, onAction, onOpenUrl,
                    modifier = Modifier.weight(1f, fill = false),
                    bannerContent = {
                        if (unavailable) FormBanner(stringResource(R.string.download_unavailable), error = true)
                    },
                )
            }
        }
    }
}
