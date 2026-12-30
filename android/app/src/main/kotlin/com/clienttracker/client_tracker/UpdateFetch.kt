package com.clienttracker.client_tracker

import android.app.DownloadManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import java.io.File

/**
 * Fetches a new version with Android's own download service. The phone stops
 * an app soon after another one is opened, and its connections with it; the
 * service carries on, also with the app closed. What arrives is checked by the
 * app (its size and SHA-256) before anything is done with it.
 */
object UpdateFetch {
    private const val PREFS = "sahub_update"
    private const val ID = "fetch_id"
    private const val SHA = "fetch_sha256"
    private const val ANYWHERE = "fetch_anywhere"

    /** Starts it, or finds it still going (or done). On mobile data only if
     *  the phone is on it now: the app asks before it gets here. */
    fun start(context: Context, url: String, sha: String, metered: Boolean): Boolean {
        val uri = Uri.parse(url)
        require(uri.scheme == "https" && uri.host == "github.com")
        val prefs = prefs(context)
        if (prefs.getString(SHA, null) == sha) {
            when (state(context).first) {
                // All of it is here already, whatever the phone is on now.
                "done" -> return true
                "going" -> if (!metered || prefs.getBoolean(ANYWHERE, false)) return true
            }
        }
        drop(context)
        val id = manager(context).enqueue(
            DownloadManager.Request(uri)
                .setTitle("S&A Hub update")
                .setMimeType("application/vnd.android.package-archive")
                .setNotificationVisibility(DownloadManager.Request.VISIBILITY_HIDDEN)
                .setAllowedOverMetered(metered)
                .setAllowedOverRoaming(false)
                .setDestinationInExternalFilesDir(context, null, "updates/${sha.take(12)}.apk"),
        )
        prefs.edit().putLong(ID, id).putString(SHA, sha).putBoolean(ANYWHERE, metered).apply()
        return true
    }

    /** "going", "done" or "failed", and how many bytes are in. */
    fun state(context: Context): Pair<String, Long> {
        val id = prefs(context).getLong(ID, -1)
        if (id < 0) return "failed" to 0
        manager(context).query(DownloadManager.Query().setFilterById(id))?.use {
            if (!it.moveToFirst()) return "failed" to 0
            val got = it.getLong(
                it.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR),
            )
            val status = it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
            return when (status) {
                DownloadManager.STATUS_SUCCESSFUL -> "done"
                DownloadManager.STATUS_FAILED -> "failed"
                else -> "going"
            } to maxOf(got, 0)
        }
        return "failed" to 0
    }

    /** Puts what arrived in [to], among the app's own files, and lets go of
     *  the download. */
    fun take(context: Context, to: File) {
        val from = manager(context).openDownloadedFile(prefs(context).getLong(ID, -1))
        ParcelFileDescriptor.AutoCloseInputStream(from).use { input ->
            to.outputStream().use { input.copyTo(it, 256 * 1024) }
        }
        drop(context)
    }

    /** Stops it, and deletes what there is of it. */
    fun drop(context: Context) {
        val prefs = prefs(context)
        val id = prefs.getLong(ID, -1)
        if (id >= 0) manager(context).remove(id)
        prefs.edit().remove(ID).remove(SHA).remove(ANYWHERE).apply()
    }

    private fun manager(context: Context) =
        context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}

/** It's in. If the app is still there behind another one, it's kept awake
 *  for a moment, which is long enough for it to check the download and leave
 *  it to the phone. Otherwise that's for when it's next opened. */
class UpdateFetched : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val going = goAsync()
        Handler(Looper.getMainLooper()).postDelayed({ going.finish() }, 8000)
    }
}
