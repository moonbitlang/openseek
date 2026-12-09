package com.moonbit.openseek

import org.junit.Assert.*
import org.junit.Test

class ConsoleOriginTest {
    @Test fun applicationOwnershipDoesNotDependOnRoutesOrQueryParameters() {
        for (path in listOf(
            "/console/android/index.html",
            "/",
            "/an-arbitrary-future-route?key=value#section",
            "/device/device-a/chat/session/session-1?key=value#section",
        )) {
            assertTrue(path, ConsoleOrigin.contains(ConsoleOrigin.ORIGIN + path))
        }
        assertTrue(ConsoleOrigin.contains("https://${ConsoleOrigin.HOST}:443/another-route"))
        assertTrue(ConsoleOrigin.contains("HTTPS://MOONBIT365.COM/another-route"))
    }

    @Test fun applicationDocumentsAreTheFrontendsCloudAndDevicePages() {
        for (path in listOf("/cloud", "/cloud/session/s1", "/cloud/draft/d1", "/device/device-a/chat",
            "/device/device-a/chat/session/session-1")) {
            assertTrue(path, ConsoleOrigin.servesDocument(path))
        }
        for (path in listOf(null, "/", "/cloudy", "/console/android/index.html",
            "/assets/frontend.js", "/v2/devices", "/v2/auth/login")) {
            assertFalse(path, ConsoleOrigin.servesDocument(path))
        }
    }

    @Test fun onlyTheApplicationHttpsOriginIsAccepted() {
        for (url in listOf(
            null,
            "not a URL",
            "/console/android/index.html",
            "http://${ConsoleOrigin.HOST}/",
            "https://${ConsoleOrigin.HOST}:444/",
            "https://${ConsoleOrigin.HOST}.example/",
            "https://${ConsoleOrigin.HOST}@example.com/",
            "https://example.com@${ConsoleOrigin.HOST}/",
            "javascript:alert(1)",
            "file:///console/android/index.html",
        )) {
            assertFalse(url, ConsoleOrigin.contains(url))
        }
    }

    @Test fun restorableUrlStripsQueryAndFragmentForConsolePagesOnly() {
        assertEquals(
            "${ConsoleOrigin.ORIGIN}/cloud/session/s1",
            ConsoleOrigin.restorableUrl("${ConsoleOrigin.ORIGIN}/cloud/session/s1?foo=bar#top"),
        )
        assertEquals(
            "${ConsoleOrigin.ORIGIN}/device/dev-1/chat",
            ConsoleOrigin.restorableUrl("${ConsoleOrigin.ORIGIN}/device/dev-1/chat?x=1"),
        )
        assertNull(ConsoleOrigin.restorableUrl("${ConsoleOrigin.ORIGIN}/console/android/index.html"))
        assertNull(ConsoleOrigin.restorableUrl("https://evil.example/cloud"))
    }
}
