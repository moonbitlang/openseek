package com.moonbit.openseek

import android.provider.Settings
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage

@Composable
internal fun AccountAvatar(
    name: String,
    url: String?,
    modifier: Modifier = Modifier,
    size: Dp = 32.dp,
) {
    val initial = name.trim().take(1).uppercase()
    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.primaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        if (initial.isNotEmpty()) {
            Text(
                text = initial,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                color = MaterialTheme.colorScheme.onPrimaryContainer,
            )
        }
        if (!url.isNullOrEmpty()) {
            AsyncImage(
                model = url,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

@Composable
internal fun LaunchCover(
    isLaunching: Boolean,
    slow: Boolean,
    errorMessage: String?,
    onRetry: () -> Unit,
    onOpenCloud: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val animationsEnabled = remember(context) {
        runCatching {
            Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) != 0f
        }.getOrDefault(true)
    }
    Surface(
        modifier = modifier.fillMaxSize(),
        color = MaterialTheme.colorScheme.background,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        ) {
            if (isLaunching && errorMessage == null) {
                HoppingRabbitMark(animate = animationsEnabled)
            } else if (errorMessage == null && !slow) {
                CircularProgressIndicator(modifier = Modifier.size(32.dp), strokeWidth = 3.dp)
            }

            if (errorMessage != null) {
                Text(
                    text = "${stringResource(R.string.could_not_open)}\n$errorMessage",
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onBackground,
                    textAlign = TextAlign.Center,
                )
            } else if (slow) {
                Text(
                    text = stringResource(R.string.loading_slow),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }

            if (errorMessage != null || slow) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Button(onClick = onRetry) {
                        Text(stringResource(R.string.retry))
                    }
                    OutlinedButton(onClick = onOpenCloud) {
                        Text(stringResource(R.string.open_cloud))
                    }
                }
            }
        }
    }
}

@Composable
private fun HoppingRabbitMark(animate: Boolean) {
    val description = stringResource(R.string.opening_app)
    val scaleX: Float
    val scaleY: Float
    val liftFraction: Float
    if (animate) {
        val transition = rememberInfiniteTransition(label = "launchHop")
        val duration = 1900
        scaleX = transition.animateFloat(
            initialValue = 1f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = keyframes {
                    durationMillis = duration
                    1.0f at 0 using LinearEasing
                    1.0f at 418
                    1.035f at 608
                    0.99f at 1007
                    1.025f at 1349
                    1.0f at 1577
                    1.0f at duration using LinearEasing
                },
                repeatMode = RepeatMode.Restart,
            ),
            label = "hopScaleX",
        ).value
        scaleY = transition.animateFloat(
            initialValue = 1f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                animation = keyframes {
                    durationMillis = duration
                    1.0f at 0 using LinearEasing
                    1.0f at 418
                    0.955f at 608
                    1.013f at 1007
                    0.969f at 1349
                    1.0f at 1577
                    1.0f at duration using LinearEasing
                },
                repeatMode = RepeatMode.Restart,
            ),
            label = "hopScaleY",
        ).value
        liftFraction = transition.animateFloat(
            initialValue = 0f,
            targetValue = 0f,
            animationSpec = infiniteRepeatable(
                animation = keyframes {
                    durationMillis = duration
                    0f at 0 using LinearEasing
                    0f at 608
                    0.12f at 1007
                    0f at 1349
                    0f at duration using LinearEasing
                },
                repeatMode = RepeatMode.Restart,
            ),
            label = "hopLift",
        ).value
    } else {
        scaleX = 1f
        scaleY = 1f
        liftFraction = 0f
    }

    Icon(
        painter = painterResource(R.drawable.ic_launch_rabbit),
        contentDescription = description,
        tint = MaterialTheme.colorScheme.onBackground,
        modifier = Modifier
            .size(width = 40.dp, height = 60.dp)
            .graphicsLayer {
                this.scaleX = scaleX
                this.scaleY = scaleY
                translationY = size.height * (0.48f * (1f - scaleY) - liftFraction)
            },
    )
}

@Composable
internal fun WelcomeScreen(
    onSignIn: (SignInMethod) -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier.fillMaxSize(),
        color = MaterialTheme.colorScheme.background,
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            contentAlignment = Alignment.Center,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .widthIn(max = 400.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(32.dp),
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(68.dp)
                            .clip(RoundedCornerShape(18.dp))
                            .background(Color(0xFF3B6EF5)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            painter = painterResource(R.drawable.ic_launch_rabbit),
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(width = 30.dp, height = 45.dp),
                        )
                    }
                    Text(
                        text = stringResource(R.string.welcome_title),
                        style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.Bold),
                        color = MaterialTheme.colorScheme.onBackground,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.semantics { heading() },
                    )
                    Text(
                        text = stringResource(R.string.welcome_subtitle),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }

                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Button(
                        onClick = { onSignIn(SignInMethod.EMAIL) },
                        shape = RoundedCornerShape(16.dp),
                        contentPadding = PaddingValues(vertical = 15.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.continue_with_email),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                        )
                    }
                    FilledTonalButton(
                        onClick = { onSignIn(SignInMethod.GITHUB) },
                        shape = RoundedCornerShape(16.dp),
                        contentPadding = PaddingValues(vertical = 15.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.continue_with_github),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun FloatingMenuButton(
    commands: List<String>,
    onClick: () -> Unit,
    onCommand: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    var menuExpanded by remember { mutableStateOf(false) }
    val navDescription = stringResource(R.string.navigation)

    Box(modifier = modifier) {
        Surface(
            shape = CircleShape,
            color = MaterialTheme.colorScheme.surfaceContainerLow,
            contentColor = MaterialTheme.colorScheme.onSurface,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            shadowElevation = 3.dp,
            modifier = Modifier
                .size(44.dp)
                .clip(CircleShape)
                .semantics { contentDescription = navDescription }
                .combinedClickable(
                    role = Role.Button,
                    onClick = onClick,
                    onLongClick = { if (commands.isNotEmpty()) menuExpanded = true },
                ),
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    painter = painterResource(R.drawable.ic_menu_two_line),
                    contentDescription = null,
                    modifier = Modifier.size(20.dp),
                )
            }
        }

        DropdownMenu(
            expanded = menuExpanded,
            onDismissRequest = { menuExpanded = false },
        ) {
            commands.forEach { title ->
                DropdownMenuItem(
                    text = { Text(title) },
                    onClick = {
                        menuExpanded = false
                        onCommand(title)
                    },
                )
            }
        }
    }
}

@Composable
internal fun ChatActionsMenu(actions: List<CatalogTool>, onAction: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) {
            Icon(painterResource(R.drawable.ic_more_vertical), stringResource(R.string.conversation_actions))
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            actions.forEach { action ->
                DropdownMenuItem(text = { Text(action.title) }, onClick = {
                    expanded = false
                    onAction(action.id)
                })
            }
        }
    }
}

@Composable
internal fun SidebarDrawerPanel(
    catalog: ConsoleCatalog,
    recentChats: List<RecentChat>,
    onOpenChat: (RecentChatId) -> Unit,
    onAction: (String, String?) -> Unit,
    onOpenWorkspaces: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var query by rememberSaveable { mutableStateOf("") }
    val focusManager = LocalFocusManager.current
    val filteredChats = remember(recentChats, query) {
        if (query.isBlank()) recentChats
        else recentChats.filter { it.title.contains(query, ignoreCase = true) }
    }
    val nonSettingsTools = remember(catalog.tools) {
        catalog.tools.filter { it.id != "settings" && it.id != "retry" }
    }
    val settingsTool = remember(catalog.tools) {
        catalog.tools.firstOrNull { it.id == "settings" }
    }

    Surface(
        modifier = modifier
            .fillMaxHeight()
            .fillMaxWidth(0.82f)
            .widthIn(min = 280.dp, max = 340.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        contentColor = MaterialTheme.colorScheme.onSurface,
        shape = RoundedCornerShape(topEnd = 24.dp, bottomEnd = 24.dp),
        tonalElevation = 2.dp,
        shadowElevation = 8.dp,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 18.dp, end = 6.dp, top = 8.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = stringResource(R.string.app_name),
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .weight(1f)
                        .semantics { heading() },
                )
                IconButton(onClick = onClose) {
                    Icon(
                        painter = painterResource(R.drawable.ic_sidebar_left),
                        contentDescription = stringResource(R.string.close_sidebar),
                        modifier = Modifier.size(22.dp),
                    )
                }
            }

            // Search bar
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 6.dp)
                    .heightIn(min = 46.dp),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 14.dp, end = if (query.isEmpty()) 14.dp else 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        painter = painterResource(R.drawable.ic_search),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(18.dp),
                    )
                    val searchLabel = stringResource(R.string.search_recent_chats)
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .padding(vertical = 10.dp),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        if (query.isEmpty()) {
                            Text(
                                text = stringResource(R.string.search),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = MaterialTheme.typography.bodyMedium.copy(
                                color = MaterialTheme.colorScheme.onSurface,
                            ),
                            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
                            modifier = Modifier
                                .fillMaxWidth()
                                .semantics { contentDescription = searchLabel },
                        )
                    }
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { query = "" }) {
                            Icon(
                                painter = painterResource(R.drawable.ic_close),
                                contentDescription = stringResource(R.string.clear_search),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(18.dp),
                            )
                        }
                    }
                }
            }

            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (query.isEmpty()) {
                    if (catalog.owner == null) item(key = "action_new_cloud") {
                        DrawerActionRow(
                            title = stringResource(R.string.new_chat),
                            iconRes = R.drawable.ic_edit_square,
                            enabled = catalog.canCreate,
                            onClick = { onAction("newCloud", null) },
                        )
                    }
                    if (catalog.owner == null) item(key = "action_import") {
                        DrawerActionRow(
                            title = stringResource(R.string.import_conversation),
                            iconRes = R.drawable.ic_download,
                            enabled = catalog.canImport,
                            onClick = { onAction("importCloud", null) },
                        )
                    }
                    item(key = "action_workspaces") {
                        DrawerActionRow(
                            title = stringResource(R.string.workspaces),
                            iconRes = R.drawable.ic_folder_outline,
                            enabled = true,
                            showChevron = true,
                            onClick = onOpenWorkspaces,
                        )
                    }
                    items(nonSettingsTools, key = { "tool_${it.id}" }) { tool ->
                        val iconRes = when (tool.id) {
                            "newCloud" -> R.drawable.ic_edit_square
                            "importCloud", "importGithub" -> R.drawable.ic_download
                            "skills" -> R.drawable.ic_extension
                            "scheduled" -> R.drawable.ic_schedule
                            else -> R.drawable.ic_grid
                        }
                        DrawerActionRow(
                            title = tool.title,
                            iconRes = iconRes,
                            enabled = tool.enabled,
                            onClick = { onAction("tool", tool.id) },
                        )
                    }
                }

                item(key = "recent_header") {
                    Text(
                        text = stringResource(R.string.recent_chats),
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier
                            .padding(start = 12.dp, end = 12.dp, top = 16.dp, bottom = 6.dp)
                            .semantics { heading() },
                    )
                }

                items(filteredChats, key = { it.id }) { chat ->
                    DrawerChatRow(
                        chat = chat,
                        onClick = { onOpenChat(chat.id) },
                    )
                }

                if (catalog.notice.isNotEmpty()) {
                    item(key = "notice") {
                        Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                            Text(
                                text = catalog.notice,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            if (catalog.canRetry) {
                                Spacer(Modifier.height(6.dp))
                                OutlinedButton(onClick = { onAction("retry", null) }) {
                                    Text(stringResource(R.string.retry))
                                }
                            }
                        }
                    }
                } else if (filteredChats.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            text = stringResource(
                                if (query.isEmpty()) R.string.no_cloud_conversations
                                else R.string.no_matching_conversations
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                        )
                    }
                }
            }

            // Footer account bar
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 10.dp, vertical = 10.dp),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 8.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (catalog.account.isNotEmpty()) {
                        AccountAvatar(name = catalog.account, url = catalog.avatar, size = 34.dp)
                        Text(
                            text = catalog.account,
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    } else {
                        Spacer(Modifier.weight(1f))
                    }
                    if (settingsTool != null) {
                        IconButton(
                            onClick = { onAction("tool", settingsTool.id) },
                            enabled = settingsTool.enabled,
                        ) {
                            Icon(
                                painter = painterResource(R.drawable.ic_settings),
                                contentDescription = settingsTool.title,
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DrawerActionRow(
    title: String,
    iconRes: Int,
    enabled: Boolean,
    showChevron: Boolean = false,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else 0.45f)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(
            painter = painterResource(iconRes),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.size(20.dp),
        )
        Text(
            text = title,
            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (showChevron) {
            Icon(
                painter = painterResource(R.drawable.ic_chevron_right),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

@Composable
private fun DrawerChatRow(
    chat: RecentChat,
    onClick: () -> Unit,
) {
    val background = if (chat.current) MaterialTheme.colorScheme.surfaceContainerHigh else Color.Transparent
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 46.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(background)
            .semantics { selected = chat.current }
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        Text(
            text = chat.title,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
