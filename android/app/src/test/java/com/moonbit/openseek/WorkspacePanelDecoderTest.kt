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
        confirmation: String = "null",
    ) = JSONObject("""{
        "token":"w1","presentationId":"panel-1","title":"Workspace","close":$close,
        "tabs":[$tabs],"launcher":[$launcher],"content":[$content],"confirmation":$confirmation
    }""")

    private fun tab(kind: String, active: Boolean = false, closeable: Boolean = false): String {
        val action = if (closeable) "\"close:$kind\"" else "null"
        return """{"id":"tab:$kind","label":"$kind","kind":"$kind","active":$active,"closeable":$closeable,"closeAction":$action}"""
    }

    @Test fun decodesAllTabKindsLauncherAndFormInWireOrder() {
        val kinds = listOf("files", "changes", "search", "github", "jobs", "workflows", "file", "diff")
        val tabs = kinds.joinToString { tab(it, active = it == "github", closeable = it == "file" || it == "diff") }
        val launcher = kinds.take(6).joinToString { button(it, it, enabled = it != "jobs") }
        val content = """{"kind":"section","title":"GitHub"},
            {"kind":"button","id":"refresh","title":"Refresh","enabled":true}"""
        val state = requireNotNull(WorkspacePanelState.decode(panel(tabs, launcher, content)))
        assertEquals("w1", state.token)
        assertEquals("Workspace", state.title)
        assertEquals(closeControl, state.close)
        assertEquals(WorkspaceTabKind.entries, state.tabs.map { it.kind })
        assertEquals(WorkspaceTab("tab:github", "github", WorkspaceTabKind.GITHUB, true, false, null), state.tabs[3])
        assertEquals(WorkspaceTab("tab:file", "file", WorkspaceTabKind.FILE, false, true, "close:file"), state.tabs[6])
        assertEquals(kinds.take(6).map { FormControl(it, it, it != "jobs", false) }, state.launcher)
        assertEquals(FormPage("w1", listOf(
            FormItem.Section("GitHub"), FormItem.Button("refresh", "Refresh", "", true, false),
        )), state.contentForm)
        assertNull(state.confirmation)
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
        assertNull(WorkspacePanelState.decode(JSONObject("""{
            "token":"w1","presentationId":"panel-1","title":"Workspace","section":"terminal","close":$close,
            "tabs":[],"launcher":[],"content":[],"confirmation":null
        }""")))
        assertNull(WorkspacePanelState.decode(panel(content = """{"kind":"unknown","title":"Bad"}""")))
    }

    @Test fun decodesActiveSectionAndSelectedLauncherControls() {
        val state = requireNotNull(WorkspacePanelState.decode(JSONObject("""{
            "token":"w2","presentationId":"panel-2","title":"Changes","section":"changes","badge":"3","close":$close,
            "tabs":[],
            "launcher":[
                {"id":"files","label":"Files","enabled":true,"kind":"button"},
                {"id":"changes","label":"Changes","enabled":true,"kind":"button","selected":true,"badge":"3"},
                {"id":"search","label":"Search","enabled":true,"kind":"button"}
            ],
            "search":null,
            "list":{
                "loading":false,
                "empty":null,
                "error":null,
                "groups":[{
                    "title":null,
                    "rows":[{
                        "id":"ws:0",
                        "title":"update.mbt",
                        "detail":"desktop/frontend",
                        "monoDetail":true,
                        "icon":"code",
                        "indent":0,
                        "badge":"M",
                        "badgeTone":"modified",
                        "disclosure":"chevron",
                        "loading":false,
                        "enabled":true
                    }]
                }]
            },
            "content":[],"confirmation":null
        }""")))
        assertEquals(WorkspaceTabKind.CHANGES, state.section)
        assertEquals(WorkspaceTabKind.CHANGES, state.activeSection)
        assertEquals("3", state.badge)
        assertEquals("3", state.launcher[1].badge)
        assertNull(state.search)
        assertEquals(1, requireNotNull(state.list).groups.single().rows.size)
        assertEquals("update.mbt", requireNotNull(state.list).groups.single().rows.single().title)
        assertEquals(listOf(false, true, false), state.launcher.map { it.selected })

        val searchState = requireNotNull(WorkspacePanelState.decode(JSONObject("""{
            "token":"w3","presentationId":"panel-2","title":"Search","section":"search","close":$close,
            "tabs":[],
            "launcher":[
                {"id":"files","label":"Files","enabled":true,"kind":"button"},
                {"id":"search","label":"Search","enabled":true,"kind":"button","selected":true}
            ],
            "search":{
                "id":"searchQuery",
                "placeholder":"Search files or code…",
                "value":"ConsoleWorkspace",
                "submit":${button("searchSubmit", "Search")}
            },
            "content":[],"confirmation":null
        }""")))
        assertEquals(WorkspaceTabKind.SEARCH, searchState.activeSection)
        assertEquals(
            WorkspaceSearch(
                id = "searchQuery",
                placeholder = "Search files or code…",
                value = "ConsoleWorkspace",
                submit = FormControl("searchSubmit", "Search", true, false),
            ),
            searchState.search,
        )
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

    @Test fun decodesLoadingAndReadyDocumentToolbarSnapshots() {
        val loading = requireNotNull(ConsoleDocumentState.decode(JSONObject("""{
            "presentationId":"p1","token":"t0","file":"file:///moonbit-intro.typ",
            "loading":true,"title":"moonbit-intro.typ","close":$close
        }""")))
        assertEquals("t0", loading.token)
        assertEquals("moonbit-intro.typ", loading.title)
        assertEquals(true, loading.loading)
        assertEquals(emptyList<FormControl>(), loading.launcher)
        assertNull(loading.tools)

        val ready = requireNotNull(ConsoleDocumentState.decode(JSONObject("""{
            "presentationId":"p1","token":"t1","file":"file:///moonbit-intro.typ",
            "version":"text:v1","title":"moonbit-intro.typ","close":$close,
            "launcher":[
                ${button("files", "Files")},
                {"id":"changes","label":"Changes","enabled":true,"kind":"button","badge":"2"}
            ],
            "zoomOut":${button("zoomOut", "Zoom out")},"zoomIn":${button("zoomIn", "Zoom in")},
            "reset":${button("reset", "100%")},"fit":${button("fit", "Fit width")},
            "zoom":100,"fitWidth":true,"paging":null,
            "search":{"id":"query","label":"Find","value":"rgb","count":"1 / 2",
                "previous":${button("previousMatch", "Previous", false)},
                "next":${button("nextMatch", "Next", true)}},
            "extra":[{"id":"ignoreComments","label":"Ignore comments","enabled":true,"kind":"button","selected":true}],"warning":null
        }""")))
        val tools = requireNotNull(ready.tools)
        val zoom = requireNotNull(tools.zoom)
        assertEquals("text:v1", tools.version)
        assertEquals(100, zoom.zoom)
        assertEquals(true, zoom.fitWidth)
        assertEquals("1 / 2", requireNotNull(tools.search).count)
        assertEquals(
            listOf(
                FormControl("files", "Files", true, false),
                FormControl("changes", "Changes", true, false, badge = "2"),
            ),
            ready.launcher,
        )
        assertEquals(listOf(FormControl("ignoreComments", "Ignore comments", true, false, selected = true)), tools.extra)

        val imageOnly = requireNotNull(ConsoleDocumentState.decode(JSONObject("""{
            "presentationId":"p1","token":"t2","file":"file:///diagram.png",
            "version":"image:v1","title":"diagram.png","close":$close,
            "zoomOut":${button("zoomOut", "Zoom out")},"zoomIn":${button("zoomIn", "Zoom in")},
            "reset":${button("reset", "100%")},"fit":${button("fit", "Fit width")},
            "zoom":100,"fitWidth":true,"paging":null,
            "search":null,"extra":[],"warning":null
        }""")))
        assertNull(requireNotNull(imageOnly.tools).search)

        val noticeOnly = requireNotNull(ConsoleDocumentState.decode(JSONObject("""{
            "presentationId":"p1","token":"t3","file":"file:///archive.bin",
            "version":"notice:binary:archive.bin","title":"archive.bin","close":$close,
            "paging":null,"search":null,"extra":[],"warning":null
        }""")))
        val noticeTools = requireNotNull(noticeOnly.tools)
        assertNull(noticeTools.zoom)
        assertNull(noticeTools.search)
        assertNull(noticeTools.paging)
    }
}
