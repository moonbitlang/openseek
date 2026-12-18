package com.moonbit.openseek

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal sealed interface InlineSurfaceState {
    val token: String

    data class Message(val id: String, val role: String, val text: String, val meta: String)
    data class Project(val id: String, val label: String, val detail: String, val selected: Boolean)
    data class Change(val id: String, val path: String, val detail: String, val open: FormControl)

    data class Subagent(
        override val token: String, val title: String, val close: FormControl,
        val loading: Boolean, val error: String?, val messages: List<Message>,
    ) : InlineSurfaceState

    data class ArtifactFollowup(
        override val token: String, val title: String, val message: String, val prompt: String,
        val cancel: FormControl, val confirm: FormControl,
    ) : InlineSurfaceState

    data class ProjectMenu(
        override val token: String, val title: String, val query: String, val close: FormControl,
        val addProject: FormControl?, val projects: List<Project>,
    ) : InlineSurfaceState

    data class ReviewChanges(
        override val token: String, val title: String, val close: FormControl, val changes: List<Change>,
    ) : InlineSurfaceState

    companion object {
        fun decode(data: JSONObject?): InlineSurfaceState? = decodeSurfaceSnapshot(data) {
            val token = id("token")
            val title = text("title")
            when (text("kind")) {
                "subagent" -> Subagent(
                    token, title, getJSONObject("close").overlayControl(), bool("loading"), nullableText("error"),
                    objects("messages") { Message(it.id(), it.text("role"), it.text("text"), it.text("meta")) },
                )
                "artifactFollowup" -> ArtifactFollowup(
                    token, title, text("message"), text("prompt"),
                    getJSONObject("cancel").overlayControl(), getJSONObject("confirm").overlayControl(),
                )
                "projectMenu" -> ProjectMenu(
                    token, title, text("query"), getJSONObject("close").overlayControl(),
                    optionalObject("addProject")?.overlayControl(),
                    objects("projects") { Project(it.id(), it.text("label"), it.text("detail"), it.bool("selected")) },
                )
                "reviewChanges" -> ReviewChanges(
                    token, title, getJSONObject("close").overlayControl(),
                    objects("changes") { Change(it.id(), it.text("path"), it.text("detail"), it.getJSONObject("open").overlayControl()) },
                )
                else -> null
            }
        }
    }
}

@Composable
internal fun ConsoleInlineSurfaceOverlay(
    surface: InlineSurfaceState,
    instanceKey: String,
    onEdit: (id: String, value: String) -> Unit,
    onAction: (id: String) -> Unit,
) {
    key(instanceKey) {
        when (surface) {
            is InlineSurfaceState.Subagent -> SubagentTranscript(surface, onAction)
            is InlineSurfaceState.ArtifactFollowup -> ArtifactFollowupDialog(surface, onAction)
            is InlineSurfaceState.ProjectMenu -> InlineSheet(surface.title, surface.close, onAction) {
                ProjectMenuContent(surface, onEdit, onAction)
            }
            is InlineSurfaceState.ReviewChanges -> InlineSheet(surface.title, surface.close, onAction) {
                ReviewChangesContent(surface.changes, onAction)
            }
        }
    }
}

@Composable
private fun SubagentTranscript(surface: InlineSurfaceState.Subagent, onAction: (String) -> Unit) {
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            ConsoleTopBar(
                title = surface.title,
                leading = {
                    ConsoleBarButton(R.drawable.ic_close, surface.close.label, { onAction(surface.close.id) }, surface.close.enabled)
                },
                trailing = {},
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            if (surface.loading) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally).padding(16.dp))
            surface.error?.let { FormBanner(it, error = true) }
            LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(surface.messages, key = { it.id }) { message ->
                    ConsoleGroupCard {
                        SelectionContainer {
                            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(message.role, style = MaterialTheme.typography.titleSmall)
                                if (message.meta.isNotEmpty()) Text(message.meta, style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(message.text, style = MaterialTheme.typography.bodyLarge)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ArtifactFollowupDialog(surface: InlineSurfaceState.ArtifactFollowup, onAction: (String) -> Unit) {
    AlertDialog(
        onDismissRequest = { onAction(surface.cancel.id) },
        title = { Text(surface.title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(surface.message)
                Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh, shape = MaterialTheme.shapes.small) {
                    SelectionContainer {
                        Text(surface.prompt, Modifier.fillMaxWidth().padding(12.dp), fontFamily = FontFamily.Monospace)
                    }
                }
            }
        },
        dismissButton = { SurfaceActionButton(surface.cancel, onAction) },
        confirmButton = { SurfaceActionButton(surface.confirm, onAction) },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun InlineSheet(
    title: String,
    close: FormControl,
    onAction: (String) -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val dismiss = { onAction(close.id) }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(Modifier.fillMaxWidth().imePadding().padding(bottom = 12.dp)) {
            FormHeader(title) { ConsoleBarButton(R.drawable.ic_close, close.label, dismiss, close.enabled) }
            content()
        }
    }
}

@Composable
private fun ColumnScope.ProjectMenuContent(
    surface: InlineSurfaceState.ProjectMenu,
    onEdit: (String, String) -> Unit,
    onAction: (String) -> Unit,
) {
    SurfaceTextInput(surface.token, surface.query, { onEdit("query", it) }) { value, change ->
        OutlinedTextField(
            value = value, onValueChange = change, singleLine = true,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            label = { Text(stringResource(R.string.search)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        )
    }
    LazyColumn(Modifier.weight(1f, fill = false)) {
        items(surface.projects, key = { it.id }) { project ->
            Row(
                Modifier.fillMaxWidth().selectable(project.selected, role = Role.Button) { onAction(project.id) }
                    .heightIn(min = 48.dp).padding(horizontal = 20.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f)) {
                    Text(project.label, style = MaterialTheme.typography.bodyLarge)
                    if (project.detail.isNotEmpty()) Text(project.detail, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (project.selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
            }
        }
    }
    surface.addProject?.let { add ->
        Box(Modifier.padding(horizontal = 12.dp)) { SurfaceActionButton(add, onAction) }
    }
}

@Composable
private fun ReviewChangesContent(changes: List<InlineSurfaceState.Change>, onAction: (String) -> Unit) {
    LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(changes, key = { it.id }) { change ->
            ConsoleGroupCard {
                Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(change.path, style = MaterialTheme.typography.titleSmall)
                    SelectionContainer {
                        Text(change.detail, Modifier.horizontalScroll(rememberScrollState()),
                            fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                    }
                    Box(Modifier.align(Alignment.End)) { SurfaceActionButton(change.open, onAction) }
                }
            }
        }
    }
}
