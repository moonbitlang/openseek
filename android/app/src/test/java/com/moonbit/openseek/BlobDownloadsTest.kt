package com.moonbit.openseek

import org.junit.Assert.*
import org.junit.Test

class BlobDownloadsTest {
    private val codec = BlobDownloadStateCodec
    private val path = "/cache/downloads/staged"
    private val export = PendingExportMeta("request-1", "document-1")
    private val saved = ExportSaveOutcome.Saved("chosen.html")
    private val failed = ExportSaveOutcome.Failed("Write failed")
    private val outcomes = listOf(saved, ExportSaveOutcome.Saved(null), ExportSaveOutcome.Cancelled, failed)

    @Test fun plainDownloadRestoresFromPathAlone() {
        val state = PendingDownloadState(path)
        val fields = codec.encode(state)
        assertEquals(mapOf("awaiting" to path), fields)
        assertEquals(state, codec.decode(fields::get))
        assertNull(codec.decode { null })
    }

    @Test fun exportRestoresBothIdentifiersWithItsFile() {
        val state = PendingDownloadState(path, export)
        val fields = codec.encode(state)
        assertEquals(state, codec.decode(fields::get))
        assertNull(codec.decode((fields - codec.AWAITING)::get))
    }

    @Test fun incompleteOrBlankIdentifiersKeepTheFileButNotTheExport() {
        val fields = codec.encode(PendingDownloadState(path, export))
        val plain = PendingDownloadState(path)
        for (key in listOf(codec.AWAITING_REQUEST_ID, codec.AWAITING_DOCUMENT_ID)) {
            assertEquals(plain, codec.decode((fields - key)::get))
            assertEquals(plain, codec.decode((fields + (key to "  "))::get))
        }
        for (invalid in listOf(export.copy(requestId = ""), export.copy(documentId = " "))) {
            assertEquals(codec.encode(plain), codec.encode(PendingDownloadState(path, invalid)))
        }
    }

    @Test fun onlyTheOriginatingDocumentCanReceiveTheResult() {
        assertTrue(codec.shouldReportToDocument(export, export.documentId))
        assertFalse(codec.shouldReportToDocument(export, null))
        assertFalse(codec.shouldReportToDocument(export, "document-2"))
    }

    @Test fun plainDownloadsToastSuccessAndFailureButNotCancellation() {
        val toasts = mutableListOf<ExportSaveOutcome>()
        for (outcome in listOf(saved, ExportSaveOutcome.Cancelled, failed)) {
            routeDownloadOutcome(null, outcome, { export.documentId },
                { _, _, _, _ -> error("Plain download reported to page") }, toasts::add)
        }
        assertEquals(listOf(saved, failed), toasts)
    }

    @Test fun replacedOrMissingDocumentGetsNoCallbackAndHostShowsEachOutcomeOnce() {
        for (active in listOf(null, "document-2")) {
            val toasts = mutableListOf<ExportSaveOutcome>()
            for (outcome in outcomes) {
                routeDownloadOutcome(export, outcome, { active },
                    { _, _, _, _ -> error("Export reported to another document") }, toasts::add)
            }
            assertEquals(outcomes, toasts)
        }
    }

    @Test fun matchingPageGetsFirstChanceAndOnlyRejectedResultsToast() {
        for (outcome in outcomes) {
            for (consumed in listOf(true, false)) {
                val toasts = mutableListOf<ExportSaveOutcome>()
                val settlements = mutableListOf<(Boolean) -> Unit>()
                routeDownloadOutcome(export, outcome, { export.documentId }, { requestId, documentId, result, settle ->
                    assertEquals(export.requestId, requestId)
                    assertEquals(export.documentId, documentId)
                    assertEquals(outcome, result)
                    settlements.add(settle)
                }, toasts::add)
                assertTrue(toasts.isEmpty())
                settlements.single()(consumed)
                assertEquals(if (consumed) emptyList() else listOf(outcome), toasts)
            }
        }
    }
}
