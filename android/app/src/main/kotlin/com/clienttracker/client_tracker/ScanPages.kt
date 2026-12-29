package com.clienttracker.client_tracker

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * Scans papers with the phone's own scanner (Google Play services): it finds
 * the page, takes the photo and straightens it, all on the phone. The app
 * gets the pages as JPEG copies in its cache, and deletes them once read.
 */
object ScanPages {
    private const val CHANNEL = "sahub/scan"
    private const val REQUEST = 7341
    private const val MAX_PAGES = 60
    private const val MAX_PAGE_BYTES = 40L * 1024 * 1024
    private const val MAX_AGE_MS = 60 * 60 * 1000L

    private val main = Handler(Looper.getMainLooper())
    private var waiting: MethodChannel.Result? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        clear(activity)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scan" -> start(activity, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun start(activity: Activity, result: MethodChannel.Result) {
        // One that never came back (the screen was closed under it).
        waiting?.success(null)
        waiting = result
        val options = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setPageLimit(MAX_PAGES)
            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
            .build()
        try {
            GmsDocumentScanning.getClient(options).getStartScanIntent(activity)
                .addOnSuccessListener { sender ->
                    try {
                        activity.startIntentSenderForResult(
                            sender, REQUEST, null, 0, 0, 0,
                        )
                    } catch (e: Exception) {
                        fail(e)
                    }
                }
                .addOnFailureListener { fail(it) }
        } catch (e: Exception) {
            fail(e)
        }
    }

    private fun fail(e: Exception) {
        // Its name is shortened in the published app: what it says, too.
        waiting?.error("unavailable", "${e.javaClass.simpleName}: ${e.message}", null)
        waiting = null
    }

    /** True when it was the scanner that came back. */
    fun returned(activity: Activity, request: Int, code: Int, data: Intent?): Boolean {
        if (request != REQUEST) return false
        val result = waiting ?: return true
        waiting = null
        val pages = if (code == Activity.RESULT_OK) {
            GmsDocumentScanningResult.fromActivityResultIntent(data)?.pages
                ?.map { it.imageUri }.orEmpty()
        } else {
            emptyList()
        }
        if (pages.isEmpty()) {
            result.success(emptyList<String>())
            return true
        }
        val context = activity.applicationContext
        thread(name = "scan-pages") {
            val folder = File(context.cacheDir, "scans").apply { mkdirs() }
            val made = mutableListOf<String>()
            var problem: Exception? = null
            for (uri in pages.take(MAX_PAGES)) {
                try {
                    made.add(copy(context.contentResolver.openInputStream(uri), folder, uri))
                } catch (e: Exception) {
                    problem = e
                    break
                }
            }
            main.post {
                if (problem == null) {
                    result.success(made)
                } else {
                    // Never part of what was scanned as if it was all of it.
                    made.forEach { File(it).delete() }
                    result.error("copy", problem.javaClass.simpleName, null)
                }
            }
        }
        return true
    }

    private fun copy(input: java.io.InputStream?, folder: File, from: Uri): String {
        val out = File.createTempFile("scan_", ".jpg", folder)
        try {
            (input ?: throw java.io.IOException("No page at ${from.scheme}")).use { i ->
                out.outputStream().use { o ->
                    val buffer = ByteArray(64 * 1024)
                    var all = 0L
                    while (true) {
                        val n = i.read(buffer)
                        if (n < 0) break
                        all += n
                        if (all > MAX_PAGE_BYTES) throw java.io.IOException("Page too large")
                        o.write(buffer, 0, n)
                    }
                    if (all == 0L) throw java.io.IOException("Empty page")
                }
            }
            return out.absolutePath
        } catch (e: Exception) {
            out.delete()
            throw e
        }
    }

    /** Copies left behind when the app was closed before reading them. */
    private fun clear(activity: Activity) {
        val old = System.currentTimeMillis() - MAX_AGE_MS
        File(activity.cacheDir, "scans").listFiles()?.forEach {
            if (it.lastModified() < old) it.delete()
        }
    }
}
