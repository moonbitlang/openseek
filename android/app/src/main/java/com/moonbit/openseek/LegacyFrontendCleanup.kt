package com.moonbit.openseek

import android.app.DownloadManager
import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.core.content.edit
import java.io.File
import kotlin.concurrent.thread
import kotlin.io.path.ExperimentalPathApi
import kotlin.io.path.deleteRecursively

/** Older APKs could download Browser releases independently of APK updates. */
internal object LegacyFrontendCleanup {
    private const val PREFS = "frontend_update"
    private const val COMPLETE = "legacy_frontend_removed"

    fun start(app: Context, state: SharedPreferences) {
        if (state.getBoolean(COMPLETE, false)) return
        thread(name = "frontend-cleanup", isDaemon = true) {
            try {
                // Stop the old downloader before removing its destination and forgetting its ID.
                val id = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getLong("download_id", -1)
                if (id > 0) app.getSystemService(DownloadManager::class.java).remove(id)
                val prefsRemoved = app.deleteSharedPreferences(PREFS)
                if (removeFiles(app.filesDir, app.getExternalFilesDir(null)) && prefsRemoved) {
                    state.edit { putBoolean(COMPLETE, true) }
                }
            } catch (e: Exception) {
                Log.w("FrontendCleanup", "Will retry removing old Browser releases on next launch", e)
            }
        }
    }

    @OptIn(ExperimentalPathApi::class)
    internal fun removeFiles(files: File, externalFiles: File?): Boolean {
        files.toPath().resolve("frontend").deleteRecursively()
        // External storage can be temporarily unavailable. Leave the migration pending.
        if (externalFiles == null) return false
        externalFiles.toPath().resolve("frontend").deleteRecursively()
        return true
    }
}
