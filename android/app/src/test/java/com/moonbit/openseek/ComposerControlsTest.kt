package com.moonbit.openseek

import com.moonbit.openseek.ComposerPanel.ToolbarControl
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ComposerControlsTest {
    private val controls = ComposerControls()

    private fun snapshot(items: String = "", editor: String = "editor", images: String = "null") = JSONObject(
        """{"token":"panel","editorToken":"$editor","images":$images,"items":[$items]}""",
    )

    private fun picker(id: String, enabled: Boolean = true) = """
        {"kind":"picker","id":"$id","title":"$id title","detail":"$id hint","enabled":$enabled,
         "options":[
           {"action":{"id":"$id:a","kind":"button","label":"A","enabled":$enabled},
            "selected":true,"group":"First","detail":"Description"},
           {"action":{"id":"$id:b","kind":"button","label":"B","enabled":false},
            "selected":false,"group":"Second","detail":null},
           {"action":{"id":"$id:c","kind":"button","label":"C","enabled":$enabled},
            "selected":false,"group":"","detail":""}
         ]}
    """

    @Test fun allPickerIdsKeepGroupsDistinctFromOptionDetails() {
        val ids = listOf("followup", "model", "reasoning", "approval", "other")
        controls.update(snapshot(ids.joinToString(",") { picker(it, enabled = it != "approval") }))
        val panel = requireNotNull(controls.forEditor("editor"))
        assertTrue(panel.rows.isEmpty())
        assertFalse(panel.hasAttachments)
        assertEquals(ids, panel.toolbar.map { it.id })
        for (control in panel.toolbar) {
            val picker = control as ToolbarControl.Picker
            assertEquals("${picker.id} title", picker.title)
            assertEquals("${picker.id} hint", picker.detail)
            assertEquals(picker.id != "approval", picker.enabled)
            val (first, second, third) = picker.options
            assertEquals("${picker.id}:a", first.action.id)
            assertEquals(!picker.enabled, first.action.disabled)
            assertTrue(first.selected)
            assertEquals("First", first.group)
            assertEquals("Description", first.detail)
            assertFalse(second.selected)
            assertTrue(second.action.disabled)
            assertEquals("Second", second.group)
            assertNull(second.detail)
            assertNull(third.group)
            assertNull(third.detail)
        }
    }

    @Test fun worktreeAndGitStayInServerOrderAmongPickers() {
        controls.update(snapshot("""
            ${picker("model")},
            {"kind":"button","id":"worktree","title":"Worktree","detail":"Bound","enabled":false,"danger":true},
            {"kind":"git","id":"git","title":"main","detail":"+8 −2","links":[
              {"label":"PR","url":"https://example.org/pr"},
              {"label":"CI","url":"https://example.org/pr/checks"}
            ]},
            ${picker("reasoning")}
        """))
        val toolbar = requireNotNull(controls.forEditor("editor")).toolbar
        assertEquals(listOf("model", "worktree", "git", "reasoning"), toolbar.map { it.id })
        assertEquals(ToolbarControl.ToggleButton("worktree", "Worktree", "Bound", enabled = false, danger = true), toolbar[1])
        val links = listOf(
            ComposerPanel.GitLink("PR", "https://example.org/pr"),
            ComposerPanel.GitLink("CI", "https://example.org/pr/checks"),
        )
        assertEquals(ToolbarControl.Git("git", "main", "+8 −2", links), toolbar[2])
    }

    @Test fun gitWithoutLinksIsStillAStatusControl() {
        controls.update(snapshot("""{"kind":"git","id":"git","title":"main","detail":"No changes","links":[]}"""))
        val git = requireNotNull(controls.forEditor("editor")).toolbar.single()
        assertEquals(ToolbarControl.Git("git", "main", "No changes", emptyList()), git)
    }

    @Test fun gitDestinationsMustBeHttpOrHttpsUrls() {
        fun allowed(url: String) = ComposerPanel.GitLink("PR", url).isWebLink()
        assertTrue(allowed("https://example.org/pr"))
        assertTrue(allowed("http://example.org/pr"))
        assertFalse(allowed("javascript:alert(1)"))
        assertFalse(allowed("file:///etc/hosts"))
        assertFalse(allowed("https:///missing-host"))
        assertFalse(allowed("https://invalid host"))
    }

    @Test fun completionWithoutGroupAndApprovalRemainContextRows() {
        controls.update(snapshot("""
            {"kind":"completion","id":"completion","title":"Pick","detail":"","actions":[],
             "options":[{"action":{"id":"completion:0","label":"File","kind":"button","enabled":true},
                         "selected":true,"detail":"src"}]},
            {"kind":"notice","id":"request:1","title":"Run","detail":"command","actions":[],
             "approval":{"message":false,"summary":"Run command","sending":true}},
            {"kind":"notice","id":"reading","title":"Reading","detail":"","actions":[]},
            ${picker("approval")}
        """))
        val panel = requireNotNull(controls.forEditor("editor"))
        assertEquals(listOf("completion", "request:1"), panel.rows.map { it.id })
        val option = requireNotNull(panel.rows.first().options).single()
        assertNull(option.group)
        assertEquals("src", option.detail)
        val approval = requireNotNull(panel.rows.last().approval)
        assertFalse(approval.message)
        assertTrue(approval.sending)
        assertEquals("Run command", approval.summary)
        assertEquals("reading", panel.pending.single().id)
        assertEquals("approval", panel.toolbar.single().id)
    }

    @Test fun elidedImagesBelongOnlyToTheCurrentEditor() {
        val chip = """{"kind":"chip","id":"image:0","title":"Photo","image":0,"changes":null,"open":null,
            "remove":{"id":"image:0:remove","label":"Remove","enabled":true,"kind":"button"}}"""
        controls.update(snapshot(chip, images = """["first"]"""))
        controls.update(snapshot(chip).put("token", "next"))
        val retained = requireNotNull(controls.forEditor("editor"))
        assertEquals("next", retained.token)
        assertEquals(listOf("first"), retained.images)
        assertEquals("first", retained.chips.single().source)

        controls.update(snapshot(chip, images = """["second"]"""))
        assertEquals("second", controls.forEditor("editor")?.chips?.single()?.source)
        controls.update(snapshot(editor = "other"))
        assertNull(controls.forEditor("editor"))
        assertTrue(requireNotNull(controls.forEditor("other")).images.isEmpty())

        controls.update(snapshot(editor = "other", images = """["third"]"""))
        controls.update(null)
        assertNull(controls.forEditor("other"))
        controls.update(snapshot(editor = "other"))
        assertTrue(requireNotNull(controls.forEditor("other")).images.isEmpty())
    }

    private fun banner(kind: String, action: String = "null") = ChatBannerState.decode(JSONObject(
        """{"token":"banner","kind":"$kind","title":"Title","detail":"Detail","action":$action}""",
    ))

    @Test fun bannerKindsAndActionsUseTheFormControlWireShape() {
        val archived = banner("archived", """{"id":"restore","label":"Restore","enabled":true,"kind":"button"}""")
        assertEquals(
            ChatBannerState("banner", ChatBannerKind.ARCHIVED, "Title", "Detail", ChatBannerAction("restore", "Restore", true, false)),
            archived,
        )
        val scheduled = banner("scheduled", """{"id":"view","label":"View task","enabled":false,"kind":"destructive"}""")
        assertEquals(ChatBannerKind.SCHEDULED, scheduled?.kind)
        assertEquals(ChatBannerAction("view", "View task", false, true), scheduled?.action)
        val unavailable = requireNotNull(banner("unavailable"))
        assertEquals(ChatBannerKind.UNAVAILABLE, unavailable.kind)
        assertNull(unavailable.action)
        assertNull(banner("unknown"))
        assertNull(ChatBannerState.decode(null))
    }

    @Test fun bottomBarVisibilityThenBannerTakePrecedenceOverTheEditor() {
        val editor = ComposerEditor(
            token = "editor", text = "", revision = 0, placeholder = "", covered = false, completion = false,
            history = false, prediction = false, goal = false, attach = null, actions = emptyList(), attachments = null,
        )
        val covered = editor.copy(covered = true)
        val banner = requireNotNull(banner("archived"))
        for (candidate in listOf(editor, covered, null)) {
            assertEquals(ComposerBottomBar.Hidden, resolveBottomBar(candidate, banner, visible = false))
            assertEquals(ComposerBottomBar.Hidden, resolveBottomBar(candidate, null, visible = false))
            assertEquals(ComposerBottomBar.ReadOnly(banner), resolveBottomBar(candidate, banner, visible = true))
        }
        assertEquals(ComposerBottomBar.Editable(editor), resolveBottomBar(editor, null, visible = true))
        assertEquals(ComposerBottomBar.Hidden, resolveBottomBar(covered, null, visible = true))
        assertEquals(ComposerBottomBar.Hidden, resolveBottomBar(null, null, visible = true))
    }
}
