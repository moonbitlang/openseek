package com.moonbit.openseek

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConsoleBridgeParserTest {
    @Test fun parsesUpdateCatalogWithDevicesProjectsAndMenu() {
        val raw = """
            {
              "event": "update",
              "theme": "dark",
              "canvas": [25, 25, 25],
              "commands": ["Export", "Files"],
              "menu": {"x": 14, "y": 8, "size": 40},
              "data": {
                "chats": [{"id": "chat-1", "title": "Hello", "current": true, "channel": null}],
                "tools": [{"id": "skills", "title": "Skills", "enabled": true}, {"id": "settings", "title": "Settings", "enabled": true}],
                "remote": {
                  "loading": false,
                  "error": null,
                  "devices": [
                    {"id": "remote.a", "name": "MacBook", "hostname": "mbp-1", "online": true, "projectNotice": null},
                    {"id": "remote.b", "name": "MacBook", "hostname": "mbp-2", "online": false, "projectNotice": {"kind": "incompatible", "text": "Update host"}}
                  ],
                  "projects": [
                    {"id": "proj-1", "title": "openseek", "channel": "remote.a", "current": false, "canCreate": true, "hasMore": true, "chats": []}
                  ]
                },
                "canCreate": true,
                "canImport": true,
                "canRetry": false,
                "inWorkspace": false,
                "notice": "",
                "account": "alice",
                "avatar": "https://example.com/a.png"
              }
            }
        """.trimIndent()

        val event = ConsoleBridgeParser.parse(raw) as ConsoleBridgeEvent.Update
        assertEquals("dark", event.theme)
        assertEquals(listOf(25, 25, 25), event.canvasRgb)
        assertEquals(listOf("Export", "Files"), event.commands)
        assertEquals(40f, event.menu!!.size)

        val catalog = event.catalog!!
        assertEquals("alice", catalog.account)
        assertEquals(RecentChatId.Legacy("chat-1"), catalog.chats.single().id)
        assertEquals(2, catalog.remote.devices.size)
        assertEquals("MacBook · mbp-1", catalog.remote.displayName(catalog.remote.devices[0]))
        assertEquals(ProjectNotice.Kind.INCOMPATIBLE, catalog.remote.devices[1].projectNotice?.kind)
        assertEquals(1, catalog.remote.projects.size)
        assertTrue(catalog.remote.projects[0].hasMore)
    }

    @Test fun parsesCloudHistoryWithAccountScopedIdsAndAnEmptySnapshot() {
        val raw = """
            [{"id":{"account":"123","session":"a"},"title":"Same title","current":false},
             {"id":{"account":"123","session":"b"},"title":"Same title","current":true}]
        """.trimIndent()
        assertEquals(listOf(
            RecentChat(RecentChatId.Cloud("123", "a"), "Same title", false),
            RecentChat(RecentChatId.Cloud("123", "b"), "Same title", true),
        ), ConsoleBridgeParser.parseCloudHistory(raw)?.chats)
        assertEquals(emptyList<RecentChat>(), ConsoleBridgeParser.parseCloudHistory("[]")?.chats)
        assertNull(ConsoleBridgeParser.parseCloudHistory("""[{"id":"chat-1","title":"Legacy","current":false}]"""))
        assertNull(ConsoleBridgeParser.parseCloudHistory(raw.replace("true", "\"true\"")))
    }

    @Test fun parsesSettingsAndSkillsPanels() {
        val settingsRaw = """
            {
              "event": "panel",
              "mode": "settings",
              "data": {
                "title": "MCP",
                "section": "settings-panel-connectors",
                "heading": "Cloud Connectors",
                "close": "c-1",
                "theme": "light",
                "overview": false,
                "hosted": false,
                "identity": {"name": "alice", "avatar": null},
                "sections": [{"id": "s-1", "sourceID": "settings-tab-general", "label": "General", "kind": "button", "selected": false, "disabled": false, "danger": false}],
                "actions": [],
                "rows": [
                  {
                    "id": "r-1",
                    "title": "GitHub",
                    "detail": "Connect account",
                    "values": [],
                    "avatar": null,
                    "statuses": [
                      {"text": "ABCD-1234", "kind": "code"},
                      {"text": "Connected", "kind": "success"}
                    ],
                    "controls": [
                      {"id": "b-1", "sourceID": "", "label": "Authorize", "kind": "link", "selected": false, "disabled": false, "danger": false}
                    ]
                  }
                ],
                "alerts": [],
                "picker": null
              }
            }
        """.trimIndent()
        val settingsEvent = ConsoleBridgeParser.parse(settingsRaw) as ConsoleBridgeEvent.Panel
        val settings = (settingsEvent.panel as ConsolePanel.Settings).page
        assertFalse(settings.overview)
        assertFalse(settings.showsWebContent)
        assertEquals("MCP", settings.title)
        assertEquals("Cloud Connectors", settings.heading)
        assertEquals(2, settings.rows[0].statuses.size)
        assertEquals(SettingsStatus.Kind.CODE, settings.rows[0].statuses[0].kind)
        assertEquals(SettingsStatus.Kind.SUCCESS, settings.rows[0].statuses[1].kind)
        assertEquals("link", settings.rows[0].controls[0].kind)

        val skillsRaw = """
            {
              "event": "panel",
              "mode": "list",
              "data": {
                "title": "Skills",
                "detail": false,
                "theme": "system",
                "close": {"id": "k-close", "label": "Close", "disabled": false, "selected": false},
                "refresh": {"id": "k-refresh", "label": "Refresh", "disabled": false, "selected": false},
                "tabs": [{"id": "k-tab-1", "label": "Installed", "disabled": false, "selected": true}]
              }
            }
        """.trimIndent()
        val skillsEvent = ConsoleBridgeParser.parse(skillsRaw) as ConsoleBridgeEvent.Panel
        val skills = (skillsEvent.panel as ConsolePanel.Skills).page
        assertEquals("Skills", skills.title)
        assertNotNull(skills.refresh)
        assertEquals(1, skills.tabs.size)

        val cleared = ConsoleBridgeParser.parse("""{"event":"panel","mode":null,"data":null}""") as ConsoleBridgeEvent.Panel
        assertNull(cleared.panel)
    }

    @Test fun rejectsMalformedOrOutOfRangeCanvasRgb() {
        val nullChannels = ConsoleBridgeParser.parse(
            """{"event":"update","theme":"light","canvas":[null,null,null],"commands":[],"menu":null,"data":null}"""
        ) as ConsoleBridgeEvent.Update
        assertNull(nullChannels.canvasRgb)

        val outOfRange = ConsoleBridgeParser.parse(
            """{"event":"update","theme":"light","canvas":[256,0,-1],"commands":[],"menu":null,"data":null}"""
        ) as ConsoleBridgeEvent.Update
        assertNull(outOfRange.canvasRgb)
    }
}
