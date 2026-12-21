package com.moonbit.openseek

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONObject

internal data class QuestionChoice(val action: FormControl, val selected: Boolean, val detail: String)

internal data class QuestionStep(
    val heading: String,
    val index: Int,
    val count: Int,
    val title: String,
    val choices: List<QuestionChoice>,
    val answer: String,
    val placeholder: String,
    val enabled: Boolean,
    val error: String?,
    val back: FormControl,
    val forward: FormControl,
    val skip: FormControl,
    val primary: FormControl,
)

internal data class QuestionPanel(val token: String, val request: String, val step: QuestionStep?) {
    companion object {
        fun decode(data: JSONObject?): QuestionPanel? = runCatching {
            val obj = requireNotNull(data)
            val steps = obj.objects("items") { row ->
                QuestionStep(
                    heading = row.text("heading"), index = row.get("index") as Int, count = row.get("count") as Int,
                    title = row.text("title"), choices = row.objects("choices") {
                        QuestionChoice(it.getJSONObject("action").overlayControl(), it.bool("selected"), it.text("detail"))
                    },
                    answer = row.text("answer"), placeholder = row.text("placeholder"),
                    enabled = row.bool("enabled"), error = row.nullableText("error"),
                    back = row.getJSONObject("back").overlayControl(),
                    forward = row.getJSONObject("forward").overlayControl(),
                    skip = row.getJSONObject("skip").overlayControl(),
                    primary = row.getJSONObject("primary").overlayControl(),
                )
            }
            QuestionPanel(obj.id("token"), obj.id("request"), steps.firstOrNull())
        }.getOrNull()
    }
}

internal class QuestionSession(
    private val send: (token: String, id: String, value: String?, done: (Boolean) -> Unit) -> Unit,
) {
    var panel by mutableStateOf<QuestionPanel?>(null)
        private set
    var sheetOpen by mutableStateOf(false)
        private set
    var draftAnswer by mutableStateOf("")
        private set
    var editFailureCount by mutableIntStateOf(0)
        private set

    private val queue = FormCommandQueue(
        currentToken = { panel?.token },
        send = send,
        onEditFailure = {
            draftAnswer = panel?.step?.answer.orEmpty()
            editFailureCount++
        },
    )

    fun update(next: QuestionPanel?) {
        val previous = panel
        panel = next
        // Tokens follow edits. The sheet belongs to a request, and queued answers to one step.
        val changedRequest = next == null || next.request != previous?.request
        if (changedRequest) sheetOpen = false
        if (changedRequest || next?.step?.index != previous?.step?.index) {
            queue.reset()
            draftAnswer = next?.step?.answer.orEmpty()
        }
    }

    fun openSheet() { sheetOpen = true }

    fun collapseSheet() {
        sheetOpen = false
        queue.cancelPendingActions()
    }

    fun editAnswer(text: String) {
        draftAnswer = text
        queue.edit("answer", text)
    }

    fun perform(id: String) = queue.perform(id)
}

@Composable
internal fun QuestionFloatingBar(session: QuestionSession, modifier: Modifier = Modifier) {
    val step = session.panel?.step ?: return
    if (session.sheetOpen) return
    ConsoleFloatingSurface(CircleShape, modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Row(Modifier.padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                Text(step.heading, style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(step.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            TextButton(onClick = session::openSheet) { Text(stringResource(R.string.open_question)) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun QuestionSheetOverlay(session: QuestionSession) {
    val panel = session.panel ?: return
    val step = panel.step ?: return
    if (!session.sheetOpen) return
    key(panel.request) {
        ModalBottomSheet(
            onDismissRequest = session::collapseSheet,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = ConsoleTheme.colors.groupedBackground,
        ) {
            Column(Modifier.fillMaxWidth().imePadding()) {
                FormHeader(step.heading) {
                    ConsoleBarButton(R.drawable.ic_close, stringResource(R.string.close), session::collapseSheet)
                }
                key(step.index) {
                    Column(
                        Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())
                            .padding(horizontal = 20.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (step.count > 1) QuestionPaging(step, session::perform)
                        Text(step.title, style = MaterialTheme.typography.titleLarge,
                            modifier = Modifier.semantics { heading() })
                        for (choice in step.choices) QuestionChoiceRow(choice) { session.perform(choice.action.id) }
                        // Keep selection and composing text across snapshot echoes, including token changes.
                        var field by remember(session.editFailureCount) { mutableStateOf(TextFieldValue(session.draftAnswer)) }
                        OutlinedTextField(
                            value = field,
                            onValueChange = { value ->
                                val changed = value.text != field.text
                                field = value
                                if (changed) session.editAnswer(value.text)
                            },
                            enabled = step.enabled,
                            placeholder = { Text(step.placeholder) },
                            minLines = 2, maxLines = 6,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        step.error?.let { FormBanner(it, error = true) }
                    }
                }
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    TextButton(onClick = { session.perform(step.skip.id) }, enabled = step.skip.enabled) {
                        Text(step.skip.label)
                    }
                    Button(onClick = { session.perform(step.primary.id) }, enabled = step.primary.enabled) {
                        Text(step.primary.label)
                    }
                }
            }
        }
    }
}

@Composable
private fun QuestionPaging(step: QuestionStep, perform: (String) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = { perform(step.back.id) }, enabled = step.back.enabled, modifier = Modifier.weight(1f)) {
            Text(step.back.label)
        }
        Text("${step.index + 1} / ${step.count}", style = MaterialTheme.typography.labelLarge)
        TextButton(onClick = { perform(step.forward.id) }, enabled = step.forward.enabled, modifier = Modifier.weight(1f)) {
            Text(step.forward.label)
        }
    }
}

@Composable
private fun QuestionChoiceRow(choice: QuestionChoice, onClick: () -> Unit) {
    Surface(
        onClick = onClick, enabled = choice.action.enabled, shape = MaterialTheme.shapes.medium,
        color = if (choice.selected) MaterialTheme.colorScheme.secondaryContainer else ConsoleTheme.colors.cardSurface,
        modifier = Modifier.fillMaxWidth().semantics { selected = choice.selected },
    ) {
        Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(choice.action.label)
                if (choice.detail.isNotEmpty()) Text(choice.detail, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (choice.selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
        }
    }
}
