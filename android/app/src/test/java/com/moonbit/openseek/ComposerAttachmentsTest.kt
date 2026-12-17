package com.moonbit.openseek

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ComposerAttachmentsTest {
    private val knownExtensions = mapOf(
        "docx" to "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" to "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx" to "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "pdf" to "application/pdf",
        "csv" to "text/csv",
        "png" to "image/png",
        "jpg" to "image/jpeg",
    )

    private val knownMimes = knownExtensions.entries.associate { (ext, mime) -> mime to ext }

    @Test fun wildcardAcceptAllowsAllOfficeAndImageTypes() {
        val types = parseAcceptedMimeTypes("*/*") { knownExtensions[it] }
        assertArrayEquals(arrayOf("*/*"), types)
        assertTrue(acceptsImages(types))
        for ((ext, expectedMime) in knownExtensions) {
            val resolved = resolveAttachmentMimeType(
                name = "report.$ext",
                resolverType = "application/octet-stream",
                acceptedTypes = types,
                paste = false,
                extensionToMime = { knownExtensions[it] },
            )
            assertEquals("extension .$ext", expectedMime, resolved)
        }
        // Unknown extensions fall back to application/octet-stream under */*
        assertEquals(
            "application/octet-stream",
            resolveAttachmentMimeType(
                name = "main.mbt",
                resolverType = null,
                acceptedTypes = types,
                paste = false,
                extensionToMime = { knownExtensions[it] },
            ),
        )
    }

    @Test fun pasteStillRequiresImageUnderWildcardAccept() {
        val types = arrayOf("*/*")
        assertEquals(
            "image/png",
            resolveAttachmentMimeType(
                name = "shot.png",
                resolverType = "image/png",
                acceptedTypes = types,
                paste = true,
                extensionToMime = { knownExtensions[it] },
            ),
        )
        assertNull(
            resolveAttachmentMimeType(
                name = "deck.pptx",
                resolverType = knownExtensions["pptx"],
                acceptedTypes = types,
                paste = true,
                extensionToMime = { knownExtensions[it] },
            ),
        )
    }

    @Test fun typeWildcardAndMimeParametersMatchCorrectly() {
        val imageOnly = parseAcceptedMimeTypes("image/*, .pdf") { knownExtensions[it] }
        assertTrue(acceptsImages(imageOnly))
        assertTrue(acceptsMimeType("image/webp", imageOnly))
        assertTrue(acceptsMimeType("application/pdf; charset=binary", imageOnly))
        assertFalse(acceptsMimeType("text/csv", imageOnly))
        assertFalse(acceptsMimeType("imagex/png", imageOnly))
        // Trailing space in filename and wildcard resolver MIME are normalized safely
        assertEquals(
            knownExtensions["pptx"],
            resolveAttachmentMimeType(
                name = "report.pptx ",
                resolverType = "application/octet-stream",
                acceptedTypes = arrayOf("*/*"),
                paste = false,
                extensionToMime = { knownExtensions[it] },
            ),
        )
        assertEquals(
            "application/octet-stream",
            resolveAttachmentMimeType(
                name = "blob",
                resolverType = "*/*",
                acceptedTypes = arrayOf("*/*"),
                paste = false,
                extensionToMime = { knownExtensions[it] },
            ),
        )
        assertNull(
            resolveAttachmentMimeType(
                name = null,
                resolverType = "image/*",
                acceptedTypes = arrayOf("*/*"),
                paste = true,
                extensionToMime = { knownExtensions[it] },
            ),
        )
    }

    @Test fun fallbackNameNeverProducesNullExtension() {
        assertEquals(
            "slides.pptx",
            fallbackAttachmentName("slides.pptx", knownExtensions["pptx"]!!) { knownMimes[it] },
        )
        assertEquals(
            "Attachment.pdf",
            fallbackAttachmentName(null, "application/pdf") { knownMimes[it] },
        )
        assertEquals(
            "Attachment",
            fallbackAttachmentName(null, "application/octet-stream") { knownMimes[it] },
        )
        assertEquals(
            "Attachment",
            fallbackAttachmentName("   ", "application/x-unknown") { knownMimes[it] },
        )
    }
}
