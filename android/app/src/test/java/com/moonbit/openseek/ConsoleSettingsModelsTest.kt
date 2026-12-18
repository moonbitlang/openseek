package com.moonbit.openseek

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConsoleSettingsModelsTest {
    private fun appearance() = javaClass.getResourceAsStream("/protocol.json")!!.bufferedReader().use {
        JSONObject(it.readText()).getJSONObject("settingsAppearance").getJSONObject("data")
    }

    @Test fun appearanceUsesSnapshotSelectionAndWireOptionIds() {
        val page = requireNotNull(SettingsAppearancePage.decode(appearance()))
        assertEquals("appearance-1", page.token)
        val group = page.groups.single()
        assertEquals("Theme and typography", group.title)
        assertEquals(
            AppearanceRow("theme", "Theme", "Choose a theme", listOf(
                AppearanceOption("theme:system", "System", true),
                AppearanceOption("theme:dark", "Dark", false),
            )),
            group.rows.single(),
        )
    }

    @Test fun appearanceRejectsEmptyGroups() {
        assertNull(SettingsAppearancePage.decode(appearance().put("groups", JSONArray())))
    }

    @Test fun appearanceRequiresExplicitSelectionForEveryOption() {
        val data = appearance()
        data.getJSONArray("groups").getJSONObject(0).getJSONArray("rows").getJSONObject(0)
            .getJSONArray("options").getJSONObject(1).remove("selected")
        assertNull(SettingsAppearancePage.decode(data))
    }

    private fun form(token: String, items: String) = requireNotNull(FormPage.decode(JSONObject(
        """{"token":"$token","presentationId":"settings-1","items":[$items]}""",
    )))

    private fun general(controls: String) = form("general-1", """
        {"kind":"section","title":"Account"},
        {"kind":"text","title":"alice","detail":"Signed in"},
        $controls,
        {"kind":"section","title":"Preferences"},
        {"kind":"picker","id":"language","title":"Language","enabled":true,
         "options":[{"id":"language:system","label":"System","selected":true}]}
    """)

    @Test fun generalIdleOffersDeletionButNotConfirmation() {
        val page = general("""
            {"kind":"button","id":"signOut","title":"Sign out","enabled":true,"danger":true},
            {"kind":"button","id":"deleteAccount","title":"Delete account","enabled":true,"danger":true}
        """)
        assertEquals(listOf(
            FormItem.Button("signOut", "Sign out", "", true, true),
            FormItem.Button("deleteAccount", "Delete account", "", true, true),
        ), page.items.filterIsInstance<FormItem.Button>())
    }

    @Test fun generalConfirmingPreservesWarningFailureAndCancel() {
        val page = general("""
            {"kind":"text","title":"Delete account","detail":"This cannot be undone."},
            {"kind":"text","title":"Sign in again to continue.","error":true},
            {"kind":"button","id":"confirmDeleteAccount","title":"Delete account","enabled":true,"danger":true},
            {"kind":"button","id":"cancelDeleteAccount","title":"Cancel","enabled":true,"danger":false}
        """)
        assertEquals(listOf(
            FormItem.Text("Delete account", "This cannot be undone.", false),
            FormItem.Text("Sign in again to continue.", "", true),
            FormItem.Button("confirmDeleteAccount", "Delete account", "", true, true),
            FormItem.Button("cancelDeleteAccount", "Cancel", "", true, false),
        ), page.items.subList(2, 6))
    }

    @Test fun generalDeletingHasOnlyDisabledConfirmation() {
        val page = general("""
            {"kind":"text","title":"Delete account","detail":"This cannot be undone."},
            {"kind":"button","id":"confirmDeleteAccount","title":"Deleting account…","enabled":false,"danger":true}
        """)
        assertEquals(FormItem.Button("confirmDeleteAccount", "Deleting account…", "", false, true),
            page.items.filterIsInstance<FormItem.Button>().single())
    }

    @Test fun engineKeepsPasswordPresenceWithoutEchoingAKey() {
        val page = form("engine-1", """
            {"kind":"section","title":"API and models"},
            {"kind":"notice","title":"Could not save settings","error":true},
            {"kind":"picker","id":"provider","title":"Endpoint","enabled":true,
             "options":[{"id":"provider:custom","label":"Custom","selected":true}]},
            {"kind":"field","id":"url","title":"Endpoint URL","input":"url","value":"https://example.org/v1","enabled":true},
            {"kind":"field","id":"key:custom","title":"API key","input":"password","enabled":true,"hasValue":true},
            {"kind":"button","id":"saveKey","title":"Save key","enabled":true}
        """)
        assertEquals(listOf(FormItem.Notice("Could not save settings", true)), page.notices)
        val fields = page.items.filterIsInstance<FormItem.Field>()
        assertEquals("https://example.org/v1", fields.first().value)
        assertEquals(FormItem.Field("key:custom", "API key", "", FormFieldInput.PASSWORD, true, null, true), fields.last())
    }

    @Test fun engineAuthorizationHasLinkAndEmptyPasswordCallback() {
        val page = form("engine-2", """
            {"kind":"text","title":"Finish sign-in"},
            {"kind":"link","title":"Open","url":"https://example.org/authorize"},
            {"kind":"button","id":"cancelAuth","title":"Cancel sign-in","enabled":true},
            {"kind":"field","id":"callback","title":"Callback","input":"password","enabled":true,"hasValue":false}
        """)
        assertEquals(FormItem.Link("Open", "https://example.org/authorize"), page.items.filterIsInstance<FormItem.Link>().single())
        assertFalse(page.items.filterIsInstance<FormItem.Field>().single().hasValue)
    }

    @Test fun dataArchiveKeepsFilterChatActionsAndDeletionPrompt() {
        val page = form("data-1", """
            {"kind":"section","title":"Privacy"},
            {"kind":"toggle","id":"sharing","title":"Help improve MoonBit 365","on":false,"enabled":false},
            {"kind":"archive","title":"Archived chats","archive":{
              "summary":["Archived chats","1 chat"],"empty":null,
              "filter":{"id":"filter","label":"Search chats","value":"note"},
              "groups":[{"id":"0","title":"Cloud","rows":[{
                "id":"c1","title":"Notes","badge":"Cloud",
                "open":{"kind":"button","id":"open:c1","label":"Notes","enabled":false},
                "actions":[{"kind":"button","id":"restore:c1","label":"Restore","enabled":false},
                           {"kind":"destructive","id":"delete:c1","label":"Delete","enabled":false}]
              }]}],
              "confirmation":{"title":"Delete chat?","message":"Permanently delete Notes?",
                "cancel":{"kind":"button","id":"cancel","label":"Cancel","enabled":true},
                "confirm":{"kind":"destructive","id":"confirm","label":"Delete permanently","enabled":true}}
            }}
        """)
        val archive = page.items.filterIsInstance<FormItem.Archive>().single().archive
        assertEquals(listOf("Archived chats", "1 chat"), archive.summary)
        assertEquals(ArchiveFilter("filter", "Search chats", "note"), archive.filter)
        val chat = archive.groups.single().rows.single()
        assertEquals("Cloud", chat.badge)
        assertEquals(FormControl("open:c1", "Notes", false, false), chat.open)
        assertEquals(listOf("restore:c1", "delete:c1"), chat.actions.map { it.id })
        assertTrue(chat.actions.last().danger)
        assertEquals(ArchiveConfirmation(
            "Delete chat?", "Permanently delete Notes?",
            FormControl("cancel", "Cancel", true, false), FormControl("confirm", "Delete permanently", true, true),
        ), archive.confirmation)
    }
}
