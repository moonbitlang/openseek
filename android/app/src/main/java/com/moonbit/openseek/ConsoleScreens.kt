package com.moonbit.openseek

import android.provider.Settings
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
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
            .background(ConsoleTheme.colors.avatarBackground),
        contentAlignment = Alignment.Center,
    ) {
        if (initial.isNotEmpty()) {
            Text(
                text = initial,
                style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold),
                color = ConsoleTheme.colors.avatarForeground,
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

internal data class LaunchCoverModel(
    val isLaunching: Boolean,
    val slow: Boolean = false,
    val errorMessage: String? = null,
)

@Composable
internal fun LaunchCover(
    model: LaunchCoverModel,
    onRetry: () -> Unit,
    onOpenCloud: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val (isLaunching, slow, errorMessage) = model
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

private const val HopMillis = 1900

private fun hopScale(takeoff: Float, peak: Float, landing: Float) = infiniteRepeatable(
    animation = keyframes {
        durationMillis = HopMillis
        1f at 0 using LinearEasing
        1f at 418
        takeoff at 608
        peak at 1007
        landing at 1349
        1f at 1577
        1f at HopMillis using LinearEasing
    },
)

private val HopScaleX = hopScale(1.035f, 0.99f, 1.025f)
private val HopScaleY = hopScale(0.955f, 1.013f, 0.969f)
private val HopLift = infiniteRepeatable(
    animation = keyframes {
        durationMillis = HopMillis
        0f at 0 using LinearEasing
        0f at 608
        0.12f at 1007
        0f at 1349
        0f at HopMillis using LinearEasing
    },
)

@Composable
private fun HoppingRabbitMark(animate: Boolean) {
    val description = stringResource(R.string.opening_app)
    val transition = if (animate) rememberInfiniteTransition(label = "launchHop") else null
    val scaleX = transition?.animateFloat(1f, 1f, HopScaleX, label = "hopScaleX")
    val scaleY = transition?.animateFloat(1f, 1f, HopScaleY, label = "hopScaleY")
    val liftFraction = transition?.animateFloat(0f, 0f, HopLift, label = "hopLift")

    Icon(
        painter = painterResource(R.drawable.ic_launch_rabbit),
        contentDescription = description,
        tint = MaterialTheme.colorScheme.onBackground,
        modifier = Modifier
            .size(width = 40.dp, height = 60.dp)
            .graphicsLayer {
                this.scaleX = scaleX?.value ?: 1f
                this.scaleY = scaleY?.value ?: 1f
                translationY = size.height * (0.48f * (1f - this.scaleY) - (liftFraction?.value ?: 0f))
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
                            .background(MaterialTheme.colorScheme.onBackground),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            painter = painterResource(R.drawable.ic_launch_rabbit),
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.background,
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

@Composable
internal fun ChatTopBar(
    title: String,
    backgroundColor: Color,
    showNavigation: Boolean,
    onOpenNavigation: () -> Unit,
    actions: List<CatalogTool>,
    onAction: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        color = backgroundColor,
        contentColor = MaterialTheme.colorScheme.onBackground,
        modifier = modifier.fillMaxWidth(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(56.dp)
                .padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (showNavigation) {
                IconButton(onClick = onOpenNavigation) {
                    Icon(
                        painter = painterResource(R.drawable.ic_menu_two_line),
                        contentDescription = stringResource(R.string.navigation),
                        modifier = Modifier.size(22.dp),
                    )
                }
            } else {
                Spacer(Modifier.size(48.dp))
            }
            if (title.isNotEmpty()) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 8.dp),
                )
            } else {
                Spacer(Modifier.weight(1f))
            }
            if (actions.isNotEmpty()) {
                ChatActionsMenu(actions = actions, onAction = onAction)
            } else {
                Spacer(Modifier.size(48.dp))
            }
        }
    }
}

@Composable
internal fun JumpToLatestButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier.size(56.dp),
        contentAlignment = Alignment.Center,
    ) {
        ConsoleFloatingSurface(
            shape = CircleShape,
            modifier = Modifier.size(40.dp),
            color = ConsoleTheme.colors.composerSurface,
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .clip(CircleShape)
                    .clickable(role = Role.Button, onClick = onClick),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_arrow_down),
                    contentDescription = label,
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(18.dp),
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
            Icon(
                painter = painterResource(R.drawable.ic_more_vertical),
                contentDescription = stringResource(R.string.conversation_actions),
                modifier = Modifier.size(20.dp),
            )
        }
        ConsoleDropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
        ) {
            actions.forEach { action ->
                ConsoleMenuItem(
                    icon = when (action.id) {
                        "export" -> R.drawable.ic_download
                        "overview" -> R.drawable.ic_grid
                        "panel" -> R.drawable.ic_sidebar_right
                        else -> null
                    },
                    text = {
                        Text(
                            text = action.title,
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                        )
                    },
                    onClick = {
                        expanded = false
                        onAction(action.id)
                    },
                )
            }
        }
    }
}

private data class CloudChatGroup(
    val id: String,
    val repository: String?,
    val chats: List<RecentChat>,
)

@Composable
internal fun SidebarDrawerPanel(
    open: Boolean,
    catalog: ConsoleCatalog,
    history: AccountHistory?,
    onOpenChat: (RecentChatId) -> Unit,
    onHistoryAction: (RecentChatId, HistoryAction) -> Unit,
    onAction: (String) -> Unit,
    onNewCloudChat: (String?) -> Unit = { onAction("newCloud") },
    onOpenWorkspaces: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var query by rememberSaveable { mutableStateOf("") }
    var foldedGroups by rememberSaveable { mutableStateOf(emptySet<String>()) }
    var showsSearch by rememberSaveable { mutableStateOf(false) }
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val searchFocus = remember { FocusRequester() }
    val hasQuery = query.isNotBlank()
    val recentChats = history?.chats.orEmpty()
    val filteredChats = remember(recentChats, showsSearch, query) {
        if (!showsSearch) recentChats.filter { it.repository.isNullOrEmpty() }
        else if (!hasQuery) recentChats
        else recentChats.filter { chat ->
            chat.title.contains(query, ignoreCase = true) ||
                (chat.repository?.contains(query, ignoreCase = true) == true)
        }
    }
    val cloudGroups = remember(filteredChats) {
        val groups = filteredChats.groupBy { it.repository?.ifEmpty { null } }
        fun List<RecentChat>.pinnedFirst(): List<RecentChat> {
            val (pinned, others) = partition { it.pinned }
            return pinned + others
        }
        buildList {
            for ((repo, chats) in groups) {
                if (repo != null) add(CloudChatGroup("repo:$repo", repo, chats.pinnedFirst()))
            }
            groups[null]?.let { add(CloudChatGroup("cloud:loose", null, it.pinnedFirst())) }
        }
    }
    val newChatTool = remember(catalog.tools) {
        catalog.tools.firstOrNull { it.id == "newCloud" }
    }
    val shortcutTools = remember(catalog.tools) {
        catalog.tools.filter { it.id != "newCloud" && it.id != "settings" && it.id != "retry" }
    }
    val settingsTool = remember(catalog.tools) {
        catalog.tools.firstOrNull { it.id == "settings" }
    }

    LaunchedEffect(showsSearch, open) {
        if (showsSearch && open) {
            searchFocus.requestFocus()
            keyboardController?.show()
        } else if (!open) {
            showsSearch = false
            query = ""
        }
    }

    Surface(
        modifier = modifier.fillMaxSize(),
        shape = RectangleShape,
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .windowInsetsPadding(WindowInsets.safeDrawing),
        ) {
            if (showsSearch) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    // Leave search gestures to the text field (cursor, selection and scrolling).
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.surfaceContainerHigh,
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 44.dp),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 14.dp, end = if (query.isNotEmpty()) 4.dp else 14.dp),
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
                                    enabled = open,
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
                                        .focusRequester(searchFocus)
                                        .semantics { contentDescription = searchLabel },
                                )
                            }
                            if (query.isNotEmpty()) {
                                IconButton(
                                    onClick = {
                                        query = ""
                                        searchFocus.requestFocus()
                                    },
                                    modifier = Modifier.size(36.dp),
                                ) {
                                    Icon(
                                        painter = painterResource(R.drawable.ic_close),
                                        contentDescription = stringResource(R.string.clear_search),
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.size(16.dp),
                                    )
                                }
                            }
                        }
                    }
                    SidebarCircleButton(
                        iconRes = R.drawable.ic_check,
                        description = stringResource(R.string.done),
                        onClick = {
                            keyboardController?.hide()
                            focusManager.clearFocus()
                            query = ""
                            showsSearch = false
                        },
                    )
                }
            } else {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 22.dp, end = 16.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = stringResource(R.string.app_name),
                        style = MaterialTheme.typography.headlineSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .weight(1f)
                            .semantics { heading() },
                    )
                    SidebarCircleButton(
                        iconRes = R.drawable.ic_search,
                        description = stringResource(R.string.search_recent_chats),
                        onClick = { showsSearch = true },
                    )
                    SidebarCircleButton(
                        iconRes = R.drawable.ic_sidebar_left,
                        description = stringResource(R.string.close_sidebar),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        onClick = onClose,
                    )
                }
            }

            // A matching chat can be the first visible keyed row in both lists.
            // Don't let that anchor push the shortcuts offscreen when clearing search.
            val sidebarList = rememberLazyListState()
            val resultsList = rememberLazyListState()
            LazyColumn(
                state = if (showsSearch) resultsList else sidebarList,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (!showsSearch) {
                    item(key = "action_workspaces") {
                        DrawerActionRow(
                            title = stringResource(R.string.workspaces),
                            iconRes = R.drawable.ic_folder_outline,
                            enabled = true,
                            showChevron = true,
                            onClick = onOpenWorkspaces,
                        )
                    }
                    items(shortcutTools, key = { "tool_${it.id}" }) { tool ->
                        val iconRes = when (tool.id) {
                            "importCloud" -> R.drawable.ic_download
                            "skills" -> R.drawable.ic_extension
                            "scheduled" -> R.drawable.ic_schedule
                            else -> R.drawable.ic_grid
                        }
                        DrawerActionRow(
                            title = tool.title,
                            iconRes = iconRes,
                            enabled = tool.enabled,
                            onClick = { onAction(tool.id) },
                        )
                    }
                    item(key = "shortcuts_divider") {
                        HorizontalDivider(
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
                            color = MaterialTheme.colorScheme.outlineVariant,
                        )
                    }
                    item(key = "chats_heading") {
                        Text(
                            text = stringResource(R.string.chats),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp).semantics { heading() },
                        )
                    }
                }

                for (group in cloudGroups) {
                    val expanded = !showsSearch || hasQuery || group.id !in foldedGroups
                    if (showsSearch) item(key = "group_${group.id}") {
                        DrawerCloudGroupHeader(
                            title = group.repository ?: stringResource(R.string.no_project_chats),
                            iconRes = if (group.repository != null) R.drawable.ic_git_branch else R.drawable.ic_cloud_outline,
                            expanded = expanded,
                            canCreate = newChatTool?.enabled == true,
                            newChatDescription = if (group.repository != null) {
                                stringResource(R.string.new_chat_in_project, group.repository)
                            } else {
                                stringResource(R.string.start_cloud_conversation)
                            },
                            onToggle = {
                                if (!hasQuery) {
                                    foldedGroups = if (expanded) foldedGroups + group.id else foldedGroups - group.id
                                }
                            },
                            onNewChat = { onNewCloudChat(group.repository) },
                        )
                    }
                    if (expanded) {
                        items(group.chats, key = { it.id }) { chat ->
                            DrawerChatRow(
                                chat = chat,
                                labels = history?.labels,
                                indented = showsSearch,
                                open = open,
                                onClick = { onOpenChat(chat.id) },
                                onAction = { onHistoryAction(chat.id, it) },
                            )
                        }
                    }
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
                                OutlinedButton(onClick = { onAction("retry") }) {
                                    Text(stringResource(R.string.retry))
                                }
                            }
                        }
                    }
                } else if (filteredChats.isEmpty()) {
                    item(key = "empty") {
                        Text(
                            text = stringResource(
                                if (!hasQuery) R.string.no_cloud_conversations
                                else R.string.no_matching_conversations
                            ),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                        )
                    }
                }
            }

            // Footer: New conversation capsule (left) + circular account/settings button (right).
            if (!showsSearch) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                        if (newChatTool != null) {
                            Button(
                                onClick = { onAction(newChatTool.id) },
                                enabled = newChatTool.enabled,
                                shape = CircleShape,
                                contentPadding = PaddingValues(horizontal = 20.dp, vertical = 12.dp),
                                modifier = Modifier.heightIn(min = 48.dp),
                            ) {
                                Icon(
                                    painter = painterResource(R.drawable.ic_edit_square),
                                    contentDescription = null,
                                    modifier = Modifier.size(19.dp),
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = newChatTool.title,
                                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                    if (settingsTool != null) {
                        Surface(
                            onClick = { onAction(settingsTool.id) },
                            enabled = settingsTool.enabled,
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.surfaceContainerHigh,
                            contentColor = MaterialTheme.colorScheme.onSurface,
                            modifier = Modifier
                                .size(48.dp)
                                .alpha(if (settingsTool.enabled) 1f else 0.45f)
                                .semantics {
                                    contentDescription = settingsTool.title
                                    if (catalog.account.isNotEmpty()) stateDescription = catalog.account
                                },
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                if (catalog.account.isEmpty()) {
                                    Icon(
                                        painter = painterResource(R.drawable.ic_settings),
                                        contentDescription = null,
                                        modifier = Modifier.size(21.dp),
                                    )
                                } else {
                                    AccountAvatar(name = catalog.account, url = catalog.avatar, size = 34.dp)
                                }
                            }
                        }
                    } else if (catalog.account.isNotEmpty()) {
                        Text(
                            text = catalog.account,
                            style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SidebarCircleButton(
    iconRes: Int,
    description: String,
    onClick: () -> Unit,
    tint: Color = MaterialTheme.colorScheme.onSurface,
) {
    Surface(
        onClick = onClick,
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        contentColor = tint,
        modifier = Modifier
            .size(44.dp)
            .semantics { contentDescription = description },
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                painter = painterResource(iconRes),
                contentDescription = null,
                modifier = Modifier.size(20.dp),
            )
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
            .heightIn(min = 44.dp)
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
            modifier = Modifier.size(21.dp),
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
private fun DrawerCloudGroupHeader(
    title: String,
    iconRes: Int,
    expanded: Boolean,
    canCreate: Boolean,
    newChatDescription: String,
    onToggle: () -> Unit,
    onNewChat: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 42.dp)
            .padding(top = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .heightIn(min = 42.dp)
                .clip(RoundedCornerShape(10.dp))
                .clickable(role = Role.Button, onClick = onToggle)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(
                painter = painterResource(iconRes),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp),
            )
            Text(
                text = title,
                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            Icon(
                painter = painterResource(R.drawable.ic_chevron_right),
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier
                    .size(16.dp)
                    .graphicsLayer { rotationZ = if (expanded) 90f else 0f },
            )
        }
        if (canCreate) {
            IconButton(
                onClick = onNewChat,
                modifier = Modifier.size(38.dp),
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_edit_square),
                    contentDescription = newChatDescription,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(17.dp),
                )
            }
        }
    }
}

private enum class ChatPopup { Menu, Rename, Delete }

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun DrawerChatRow(
    chat: RecentChat,
    labels: HistoryLabels?,
    indented: Boolean,
    open: Boolean,
    onClick: () -> Unit,
    onAction: (HistoryAction) -> Unit,
) {
    val view = LocalView.current
    val editable = open && chat.editable && labels != null
    var popup by remember(chat.id, editable) { mutableStateOf<ChatPopup?>(null) }
    Box {
        val click = Modifier.combinedClickable(
            role = Role.Button, onClick = onClick,
            onLongClick = if (!editable) null else ({
                view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                popup = ChatPopup.Menu
            }),
        )
        DrawerChatContent(chat, click, indented)
        if (editable) {
            ConsoleDropdownMenu(popup == ChatPopup.Menu, onDismissRequest = { popup = null }) {
                ConsoleMenuItem(
                    text = { Text(if (chat.pinned) labels.unpin else labels.pin) },
                    icon = if (chat.pinned) R.drawable.ic_unpin else R.drawable.ic_pin,
                ) {
                    popup = null
                    onAction(if (chat.pinned) HistoryAction.Unpin else HistoryAction.Pin)
                }
                ConsoleMenuItem(text = { Text(labels.rename) }, icon = R.drawable.ic_edit_square) {
                    popup = ChatPopup.Rename
                }
                ConsoleMenuItem(text = { Text(labels.archive) }, icon = R.drawable.ic_archive, enabled = chat.removable) {
                    popup = null
                    onAction(HistoryAction.Archive)
                }
                ConsoleMenuItem(
                    text = { Text(labels.delete) }, icon = R.drawable.ic_trash,
                    enabled = chat.removable, destructive = true,
                ) {
                    popup = ChatPopup.Delete
                }
            }
            if (popup == ChatPopup.Rename || popup == ChatPopup.Delete) {
                val deleting = popup == ChatPopup.Delete
                var title by remember { mutableStateOf(chat.title) }
                AlertDialog(
                    onDismissRequest = { popup = null },
                    title = { Text(if (deleting) labels.deleteTitle else labels.rename) },
                    text = {
                        if (deleting) Text("${chat.title}\n\n${labels.deleteBody}")
                        else OutlinedTextField(title, { title = it }, singleLine = true)
                    },
                    confirmButton = {
                        TextButton(enabled = if (deleting) chat.removable else title.isNotBlank(), onClick = {
                            popup = null
                            onAction(if (deleting) HistoryAction.Delete else HistoryAction.Rename(title.trim()))
                        }) {
                            if (deleting) Text(labels.delete, color = MaterialTheme.colorScheme.error)
                            else Text(labels.save)
                        }
                    },
                    dismissButton = { TextButton(onClick = { popup = null }) { Text(labels.cancel) } },
                )
            }
        }
    }
}

@Composable
private fun DrawerChatContent(chat: RecentChat, click: Modifier, indented: Boolean) {
    val background = if (chat.current) MaterialTheme.colorScheme.surfaceContainerHigh else Color.Transparent
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(background)
            .semantics { selected = chat.current }
            .then(click)
            .padding(
                start = if (indented) 34.dp else 12.dp,
                end = 12.dp,
                top = 9.dp,
                bottom = 9.dp,
            ),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (chat.current) {
            Box(
                modifier = Modifier
                    .size(width = 3.dp, height = 16.dp)
                    .clip(CircleShape)
                    .background(MaterialTheme.colorScheme.primary),
            )
        }
        if (chat.pinned) {
            Icon(painterResource(R.drawable.ic_pin), null, Modifier.size(16.dp), MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(
            text = chat.title,
            style = MaterialTheme.typography.bodyMedium.copy(
                fontWeight = if (chat.current) FontWeight.Medium else FontWeight.Normal,
            ),
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}
