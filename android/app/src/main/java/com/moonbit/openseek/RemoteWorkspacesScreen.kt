package com.moonbit.openseek

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun RemoteWorkspacesScreen(
    remote: CatalogRemote,
    refreshing: Boolean,
    darkTheme: Boolean = isSystemInDarkTheme(),
    onRefresh: () -> Unit,
    onAction: (CatalogProject, WorkspaceAction) -> Unit,
    onShowSidebar: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var selectedDeviceId by rememberSaveable { mutableStateOf<String?>(null) }
    var foldedProjects by remember { mutableStateOf<Set<Pair<String, String>>>(emptySet()) }

    val deviceIds = remember(remote.devices) { remote.devices.map { it.id } }
    LaunchedEffect(deviceIds) {
        if (selectedDeviceId != null && selectedDeviceId !in deviceIds) {
            selectedDeviceId = null
        }
    }

    val projects = remember(remote.projects, selectedDeviceId) {
        remote.projects.filter { selectedDeviceId == null || it.channel == selectedDeviceId }
    }
    val devicesWithNotices = remember(remote.devices, selectedDeviceId, projects.isEmpty()) {
        remote.devices.filter { device ->
            val notice = device.projectNotice ?: return@filter false
            (selectedDeviceId == null || selectedDeviceId == device.id) &&
                (projects.isEmpty() || notice.kind != ProjectNotice.Kind.LOADING)
        }
    }
    val onlineColor = ConsoleTheme.colors.success

    Scaffold(
        modifier = modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            Column {
                CenterAlignedTopAppBar(
                    title = {
                        Text(
                            text = stringResource(R.string.remote_workspaces),
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    navigationIcon = {
                        IconButton(onClick = onShowSidebar) {
                            Icon(
                                painter = painterResource(R.drawable.ic_sidebar_left),
                                contentDescription = stringResource(R.string.open_sidebar),
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    },
                    actions = {
                        if (remote.canRefresh) IconButton(onClick = onRefresh, enabled = !refreshing) {
                            Icon(
                                painter = painterResource(R.drawable.ic_refresh),
                                contentDescription = stringResource(R.string.refresh),
                                modifier = Modifier.size(20.dp),
                            )
                        }
                        IconButton(onClick = onClose) {
                            Icon(
                                painter = painterResource(R.drawable.ic_close),
                                contentDescription = stringResource(R.string.back_to_chat),
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    },
                    colors = TopAppBarDefaults.centerAlignedTopAppBarColors(
                        containerColor = MaterialTheme.colorScheme.background,
                    ),
                )
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        },
    ) { innerPadding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = { if (remote.canRefresh) onRefresh() },
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .navigationBarsPadding(),
        ) {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 28.dp),
            ) {
                item(key = "device_filters") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        item(key = "filter_all") {
                            FilterChip(
                                selected = selectedDeviceId == null,
                                onClick = { selectedDeviceId = null },
                                label = { Text(stringResource(R.string.all)) },
                            )
                        }
                        items(remote.devices, key = { "filter_${it.id}" }) { device ->
                            val selected = selectedDeviceId == device.id
                            FilterChip(
                                selected = selected,
                                onClick = { selectedDeviceId = device.id },
                                leadingIcon = {
                                    if (device.projectNotice?.kind == ProjectNotice.Kind.INCOMPATIBLE) {
                                        Icon(
                                            painter = painterResource(R.drawable.ic_warning),
                                            contentDescription = null,
                                            tint = ConsoleTheme.colors.warning,
                                            modifier = Modifier.size(16.dp),
                                        )
                                    } else {
                                        Box(
                                            modifier = Modifier
                                                .size(8.dp)
                                                .clip(CircleShape)
                                                .background(
                                                    if (device.online) onlineColor
                                                    else MaterialTheme.colorScheme.onSurfaceVariant
                                                ),
                                        )
                                    }
                                },
                                label = {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Icon(
                                            painter = painterResource(R.drawable.ic_laptop),
                                            contentDescription = null,
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Text(
                                            text = remote.displayName(device),
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (!device.online) {
                                            Text(
                                                text = stringResource(R.string.offline),
                                                style = MaterialTheme.typography.labelSmall,
                                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            )
                                        }
                                    }
                                },
                            )
                        }
                    }
                }

                if (remote.error != null) {
                    item(key = "remote_error") {
                        Text(
                            text = remote.error,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 16.dp),
                        )
                    }
                }

                items(devicesWithNotices, key = { "notice_${it.id}" }) { device ->
                    val notice = device.projectNotice ?: return@items
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (selectedDeviceId == null && remote.devices.size > 1) {
                            Text(
                                text = remote.displayName(device),
                                style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                            )
                        }
                        if (notice.kind == ProjectNotice.Kind.LOADING) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                Text(
                                    text = notice.text,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        } else {
                            Text(
                                text = notice.text,
                                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                    }
                }

                if (projects.isNotEmpty()) {
                    item(key = "projects_heading") {
                        Text(
                            text = stringResource(R.string.projects),
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier
                                .padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 6.dp)
                                .semantics { heading() },
                        )
                    }

                    items(projects, key = { "project_${it.channel.length}:${it.channel}${it.id}" }) { project ->
                        val key = project.channel to project.id
                        val hasChats = project.chats.isNotEmpty() || project.hasMore
                        val expanded = hasChats && key !in foldedProjects
                        val host = remote.devices.firstOrNull { it.id == project.channel }
                        WorkspaceProjectSection(
                            project = project,
                            hostLabel = if (selectedDeviceId == null && remote.devices.size > 1 && host != null) {
                                remote.displayName(host)
                            } else {
                                null
                            },
                            hasChats = hasChats,
                            expanded = expanded,
                            onToggle = {
                                if (!hasChats) {
                                    onAction(project, WorkspaceAction.NewConversation)
                                } else {
                                    foldedProjects = if (expanded) foldedProjects + key else foldedProjects - key
                                }
                            },
                            onNewChat = { onAction(project, WorkspaceAction.NewConversation) },
                            onOpenChat = { chatId -> onAction(project, WorkspaceAction.OpenConversation(chatId)) },
                            onShowMore = { onAction(project, WorkspaceAction.ShowMore) },
                        )
                    }
                }

                if (projects.isEmpty() && devicesWithNotices.isEmpty() && remote.error == null) {
                    item(key = "empty_state") {
                        WorkspaceEmptyState(
                            remote = remote,
                            selectedDeviceId = selectedDeviceId,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun WorkspaceProjectSection(
    project: CatalogProject,
    hostLabel: String?,
    hasChats: Boolean,
    expanded: Boolean,
    onToggle: () -> Unit,
    onNewChat: () -> Unit,
    onOpenChat: (String) -> Unit,
    onShowMore: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 2.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 52.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(enabled = hasChats || project.canCreate, role = Role.Button, onClick = onToggle)
                    .padding(horizontal = 8.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(
                    painter = painterResource(
                        if (expanded || project.current) R.drawable.ic_folder else R.drawable.ic_folder_outline
                    ),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(22.dp),
                )
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = project.title,
                        style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.SemiBold),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (hostLabel != null) {
                        Text(
                            text = hostLabel,
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            IconButton(
                onClick = onNewChat,
                enabled = project.canCreate,
                modifier = Modifier.alpha(if (project.canCreate) 1f else 0.4f),
            ) {
                Icon(
                    painter = painterResource(R.drawable.ic_edit_square),
                    contentDescription = stringResource(R.string.new_chat_in_project, project.title),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp),
                )
            }
        }

        if (expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 34.dp, end = 4.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                project.chats.forEach { chat ->
                    val bg = if (chat.current) MaterialTheme.colorScheme.surfaceContainerHigh else Color.Transparent
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(bg)
                            .semantics { selected = chat.current }
                            .clickable(enabled = chat.canOpen, role = Role.Button) { onOpenChat(chat.id) }
                            .padding(horizontal = 10.dp, vertical = 10.dp),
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
                if (project.hasMore) {
                    TextButton(
                        onClick = onShowMore,
                        contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp),
                    ) {
                        Text(
                            text = stringResource(R.string.show_more),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun WorkspaceEmptyState(
    remote: CatalogRemote,
    selectedDeviceId: String?,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 28.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (remote.loading) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                Text(
                    text = stringResource(R.string.loading_devices),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        } else {
            val selectedDevice = remote.devices.firstOrNull { it.id == selectedDeviceId }
            val text = when {
                selectedDevice != null && selectedDevice.online -> stringResource(R.string.no_projects_on_computer)
                selectedDevice != null -> stringResource(R.string.computer_offline)
                remote.devices.isNotEmpty() && remote.devices.all { !it.online } -> stringResource(R.string.all_computers_offline)
                else -> stringResource(R.string.remote_setup_hint)
            }
            Text(
                text = text,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Spacer(Modifier.height(4.dp))
    }
}
