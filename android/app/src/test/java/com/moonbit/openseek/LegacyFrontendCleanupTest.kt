package com.moonbit.openseek

import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class LegacyFrontendCleanupTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun removesOnlyOldBrowserReleasesAndArchives() {
        val files = temp.newFolder("files")
        val external = temp.newFolder("external")
        temp.newFolder("files", "frontend", "0.2.79", "releases", "current", "assets")
        temp.newFile("files/frontend/0.2.79/releases/current/assets/frontend.js")
        temp.newFolder("external", "frontend")
        temp.newFile("external/frontend/pending.tar.gz")
        val other = temp.newFile("files/frontend-other")
        temp.newFolder("external", "updates")
        val apk = temp.newFile("external/updates/update.apk")

        assertTrue(LegacyFrontendCleanup.removeFiles(files, external))
        assertFalse(File(files, "frontend").exists())
        assertFalse(File(external, "frontend").exists())
        assertTrue(other.isFile)
        assertTrue(apk.isFile)
    }

    @Test fun retriesUnavailableStorageEvenAfterInternalCleanup() {
        val files = temp.newFolder("files")
        val external = temp.newFolder("external")
        val partial = temp.newFolder("files", "frontend", "0.2.79", "partial")
        val archives = temp.newFolder("external", "frontend")

        assertFalse(LegacyFrontendCleanup.removeFiles(files, null))
        assertFalse(partial.exists())
        assertTrue(LegacyFrontendCleanup.removeFiles(files, external))
        assertFalse(archives.exists())
        assertTrue(LegacyFrontendCleanup.removeFiles(files, external))
    }
}
