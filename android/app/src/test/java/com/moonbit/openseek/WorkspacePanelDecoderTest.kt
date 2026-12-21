package com.moonbit.openseek

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WorkspacePanelDecoderTest {
    private fun button(id: String, label: String, enabled: Boolean = true, kind: String = "button") =
        """{"id":"$id","label":"$label","enabled":$enabled,"kind":"$kind"}"""

    private val close = button("close", "Close")
    private val closeControl = FormControl("close", "Close", true, false)

    private fun panel(
        tabs: String = "", launcher: String = "", content: String = "",
        viewer: String = "null", confirmation: String = "null",
    ) = JSONObject("""{
        "token":"w1","presentationId":"panel-1","title":"Workspace","close":$close,
        "tabs":[$tabs],"launcher":[$launcher],"content":[$content],"viewer":$viewer,"confirmation":$confirmation
    }""")

    private fun tab(kind: String, active: Boolean = false, closeable: Boolean = false): String {
        val action = if (closeable) "\"close:$kind\"" else "null"
        return """{"id":"tab:$kind","label":"$kind","kind":"$kind","active":$active,"closeable":$closeable,"closeAction":$action}"""
    }

    @Test fun decodesAllTabKindsLauncherAndFormInWireOrder() {
        val kinds = listOf("files", "changes", "search", "github", "jobs", "workflows", "file", "diff")
        val tabs = kinds.joinToString { tab(it, active = it == "file", closeable = it == "file" || it == "diff") }
        val launcher = kinds.take(6).joinToString { button(it, it, enabled = it != "jobs") }
        val content = """{"kind":"section","title":"Changes"},
            {"kind":"button","id":"file:main.kt","title":"main.kt","enabled":true}"""
        val state = requireNotNull(WorkspacePanelState.decode(panel(tabs, launcher, content)))
        assertEquals("w1", state.token)
        assertEquals("Workspace", state.title)
        assertEquals(closeControl, state.close)
        assertEquals(WorkspaceTabKind.entries, state.tabs.map { it.kind })
        assertEquals(WorkspaceTab("tab:files", "files", WorkspaceTabKind.FILES, false, false, null), state.tabs.first())
        assertEquals(WorkspaceTab("tab:file", "file", WorkspaceTabKind.FILE, true, true, "close:file"), state.tabs[6])
        assertEquals(kinds.take(6).map { FormControl(it, it, it != "jobs", false) }, state.launcher)
        assertEquals(FormPage("w1", listOf(
            FormItem.Section("Changes"), FormItem.Button("file:main.kt", "main.kt", "", true, false),
        )), state.contentForm)
        assertNull(state.viewer)
        assertNull(state.confirmation)
    }

    @Test fun decodesEditableCodeWithConflictAndActionsWithoutAForm() {
        val viewer = """{
            "kind":"code","path":"src/app.kt","language":"kotlin","content":"val x = 1",
            "editable":true,"truncated":false,"dirty":true,"conflict":"Changed on disk",
            "saveAction":${button("write", "Save", false)},"previewAction":${button("preview", "Preview")},
            "shareAction":${button("send", "Share")},"downloadAction":${button("fetch", "Download")}
        }"""
        val state = requireNotNull(WorkspacePanelState.decode(panel(viewer = viewer)))
        assertNull(state.contentForm)
        assertEquals(WorkspaceViewer(
            WorkspaceViewerKind.CODE, "src/app.kt", "kotlin", "val x = 1", false, true, true, "Changed on disk",
            FormControl("write", "Save", false, false), FormControl("preview", "Preview", true, false),
            FormControl("send", "Share", true, false), FormControl("fetch", "Download", true, false),
        ), state.viewer)
    }

    private fun viewer(kind: String, content: String? = null) = """{
        "kind":"$kind","path":"file","language":null,"content":${content?.let { JSONObject.quote(it) }},
        "editable":false,"truncated":true,"dirty":false,"conflict":null,
        "saveAction":null,"previewAction":null,"shareAction":null,"downloadAction":null
    }"""

    @Test fun decodesReadOnlyViewerKindsAlongsideFormItems() {
        for ((wire, kind, content) in listOf(
            Triple("markdown", WorkspaceViewerKind.MARKDOWN, "# Heading"),
            Triple("diff", WorkspaceViewerKind.DIFF, "@@ -1 +1 @@\n-old\n+new"),
            Triple("image", WorkspaceViewerKind.IMAGE, "data:image/png;base64,AA=="),
            Triple("image", WorkspaceViewerKind.IMAGE, "https://example.org/file.png"),
            Triple("binary", WorkspaceViewerKind.BINARY, null),
        )) {
            val data = panel(content = """{"kind":"text","title":"Files"}""", viewer = viewer(wire, content))
            val state = requireNotNull(WorkspacePanelState.decode(data))
            assertEquals(FormItem.Text("Files", "", false), state.contentForm?.items?.single())
            assertEquals(WorkspaceViewer(kind, "file", null, content, true, false, false, null,
                null, null, null, null), state.viewer)
        }
    }

    @Test fun checkoutConfirmationPreservesDestructiveChoiceAndCancel() {
        val dialog = """{"title":"Checkout","message":"Local changes","actions":[
            ${button("stash", "Stash")},${button("discard", "Discard", kind = "destructive")},
            ${button("carry", "Carry")},${button("cancel", "Cancel")}
        ]}"""
        val state = requireNotNull(WorkspacePanelState.decode(panel(confirmation = dialog)))
        assertEquals(WorkspaceConfirmation("Checkout", "Local changes", listOf(
            FormControl("stash", "Stash", true, false), FormControl("discard", "Discard", true, true),
            FormControl("carry", "Carry", true, false), FormControl("cancel", "Cancel", true, false),
        )), state.confirmation)
    }

    @Test fun rejectsUnknownKindsAndMalformedNonemptyContent() {
        assertNull(WorkspacePanelState.decode(panel(tabs = tab("terminal"))))
        assertNull(WorkspacePanelState.decode(panel(viewer = viewer("html"))))
        assertNull(WorkspacePanelState.decode(panel(content = """{"kind":"unknown","title":"Bad"}""")))
    }

    private fun inline(kind: String, fields: String) = InlineSurfaceState.decode(JSONObject("""{
        "token":"i1","presentationId":"inline-1","title":"Title","kind":"$kind",$fields
    }"""))

    @Test fun subagentPreservesMessageMetadataLoadingAndError() {
        val messages = """[{"id":"m1","role":"assistant","text":"Result","meta":"tool"}]"""
        assertEquals(InlineSurfaceState.Subagent("i1", "Title", closeControl, false, null,
            listOf(InlineSurfaceState.Message("m1", "assistant", "Result", "tool"))),
            inline("subagent", """"close":$close,"loading":false,"error":null,"messages":$messages"""))
        assertEquals(InlineSurfaceState.Subagent("i1", "Title", closeControl, true, null, emptyList()),
            inline("subagent", """"close":$close,"loading":true,"error":null,"messages":[]"""))
        assertEquals(InlineSurfaceState.Subagent("i1", "Title", closeControl, false, "Failed", emptyList()),
            inline("subagent", """"close":$close,"loading":false,"error":"Failed","messages":[]"""))
    }

    @Test fun artifactFollowupPreservesPromptAndDisabledConfirmation() {
        val state = inline("artifactFollowup", """"message":"Send?","prompt":"Fix this",
            "cancel":${button("abort", "Cancel")},"confirm":${button("submit", "Send", false)}""")
        assertEquals(InlineSurfaceState.ArtifactFollowup("i1", "Title", "Send?", "Fix this",
            FormControl("abort", "Cancel", true, false), FormControl("submit", "Send", false, false)), state)
    }

    @Test fun projectMenuIncludesSelectionAndOptionalAddAction() {
        val fields = """"close":$close,"query":"op","projects":[
            {"id":"select:repo","label":"Open","detail":"/repo","selected":true}]"""
        val menu = InlineSurfaceState.ProjectMenu("i1", "Title", "op", closeControl, null,
            listOf(InlineSurfaceState.Project("select:repo", "Open", "/repo", true)))
        assertEquals(menu, inline("projectMenu", """$fields,"addProject":null"""))
        assertEquals(menu.copy(addProject = FormControl("add", "Add", true, false)),
            inline("projectMenu", """$fields,"addProject":${button("add", "Add")}"""))
    }

    @Test fun reviewChangesPreservesOpenControlAndDiff() {
        val state = inline("reviewChanges", """"close":$close,"changes":[
            {"id":"c1","path":"main.kt","detail":"-a\n+b","open":${button("open:1", "Open")}}]""")
        assertEquals(InlineSurfaceState.ReviewChanges("i1", "Title", closeControl, listOf(
            InlineSurfaceState.Change("c1", "main.kt", "-a\n+b", FormControl("open:1", "Open", true, false)),
        )), state)
    }

    @Test fun rejectsUnknownInlineSurfaceKind() {
        assertNull(inline("unknown", """"close":$close"""))
    }
}
