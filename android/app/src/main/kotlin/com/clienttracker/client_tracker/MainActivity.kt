package com.clienttracker.client_tracker

import android.content.ContentResolver
import android.content.Intent
import android.os.Parcelable
import android.os.SystemClock
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Share → S&A Hub: photos, papers (PDF, Word, Excel…) or text arrive here
 * and are handed to the app over the "client_tracker/share" channel. Files
 * are copied into the app's cache (the share only lends access to them);
 * the app deletes the copies once they've been read.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    /** sahub:// links: the one the app was opened with, until asked for. */
    private var links: MethodChannel? = null
    private var initialLink: String? = null

    /** A share that arrived before the app was ready to take it. */
    private var pending: Map<String, Any?>? = null

    // Bound both running and queued shares from external senders.
    private val io = ThreadPoolExecutor(
        2, 2, 0, TimeUnit.SECONDS, ArrayBlockingQueue(2),
    )

    /** Shares still being copied, and an "initialShare" call waiting on them. */
    private var copying = 0
    private var waiting: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Instant notifications: the channel, and the phone's Firebase token.
        PushSetup.createChannel(this)
        PushSetup.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        UpdateInstall.register(this, flutterEngine.dartExecutor.binaryMessenger)
        ShareOut.register(this, flutterEngine.dartExecutor.binaryMessenger)
        ScanPages.register(this, flutterEngine.dartExecutor.binaryMessenger)
        DeviceUnlock.register(this, flutterEngine.dartExecutor.binaryMessenger)
        DeviceFacts.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "client_tracker/share",
        ).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    // The share the app was opened with, once (after it has
                    // been copied, if that's still going on).
                    "initialShare" ->
                        if (copying > 0) {
                            waiting?.success(null)
                            waiting = result
                        } else {
                            result.success(pending)
                            pending = null
                        }
                    else -> result.notImplemented()
                }
            }
        }
        File(cacheDir, "shared").listFiles()?.forEach { file ->
            if (file.name.startsWith("shared_") &&
                file.lastModified() < System.currentTimeMillis() - CACHE_MAX_AGE_MS
            ) file.delete()
        }
        links = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sahub/links",
        ).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialLink" -> {
                        result.success(initialLink)
                        initialLink = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // The home-screen widget: the app hands over your open tasks.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sahub/widget",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val json = call.arguments as? String
                    if (json == null || json.length > MAX_WIDGET_JSON) {
                        result.error("bad_args", "Expected a short JSON string", null)
                    } else {
                        TodayWidget.save(applicationContext, json)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        readShare(intent, initial = true)
        readLink(intent, initial = true)
    }

    /**
     * A sahub:// link (another app, a chat, the home-screen widget), or a
     * tapped notification's: "link" from Firebase, "payload" from the app's
     * own (flutter_local_notifications).
     */
    private fun readLink(intent: Intent?, initial: Boolean) {
        if (intent == null) return
        // Opened again from the recent apps: that tap was handled before.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val data = when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            "SELECT_NOTIFICATION" -> intent.getStringExtra("payload")
            else -> intent.getStringExtra("link")
        } ?: return
        if (!data.startsWith("sahub://") || data.length > MAX_LINK) return
        // Handled: not again (e.g. on rotate).
        intent.action = null
        intent.removeExtra("link")
        if (initial || links == null) {
            initialLink = data
        } else {
            links?.invokeMethod("link", data)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readShare(intent, initial = false)
        readLink(intent, initial = false)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (ScanPages.returned(this, requestCode, resultCode, data)) return
        if (DeviceUnlock.returned(requestCode, resultCode)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onStart() {
        UpdateInstall.shown(applicationContext)
        super.onStart()
    }

    /** Before the app is told, which may then ask for an update to go in. */
    override fun onStop() {
        UpdateInstall.hidden()
        super.onStop()
    }

    override fun onDestroy() {
        io.shutdownNow()
        super.onDestroy()
    }

    /** Hands a read share to the app (on the main thread). */
    private fun deliver(share: Map<String, Any?>?, initial: Boolean) {
        val ch = channel
        val w = waiting
        when {
            w != null && copying == 0 -> {
                waiting = null
                w.success(share ?: pending)
                pending = null
            }
            share == null -> {}
            initial || ch == null -> pending = share
            else -> ch.invokeMethod("share", share)
        }
    }

    private fun readShare(intent: Intent?, initial: Boolean) {
        if (intent == null) return
        // Opened again from the recent apps: that share was taken before.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val type = intent.type ?: return
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND ->
                if (streamOf(intent) != null) {
                    listOfNotNull(streamOf(intent))
                } else if (type.startsWith("text/")) {
                    intent.action = null
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                        ?.takeIf { it.isNotBlank() }
                        ?.take(MAX_TEXT)
                    deliver(
                        text?.let { mapOf("files" to emptyList<Any>(), "text" to it) },
                        initial,
                    )
                    return
                } else {
                    return
                }
            Intent.ACTION_SEND_MULTIPLE -> streamsOf(intent)
            else -> return
        }
        // Handled: don't hand the same share over again (e.g. on rotate).
        intent.action = null
        if (uris.isEmpty()) return
        copying++
        try {
            io.execute {
                val share = files(uris)
                runOnUiThread {
                    copying--
                    if (isDestroyed) {
                        (share?.get("files") as? List<*>)?.forEach { f ->
                            ((f as? Map<*, *>)?.get("path") as? String)
                                ?.let { File(it).delete() }
                        }
                    } else {
                        deliver(share, initial)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            copying--
        }
    }

    /** Copies what was shared; how many were left out (too many, too big
     *  or not readable) goes with it, for the app to say. */
    private fun files(uris: List<Uri>): Map<String, Any?> {
        var total = 0L
        val files = mutableListOf<Map<String, String>>()
        for (uri in uris.take(MAX_FILES)) {
            val left = MAX_TOTAL_BYTES - total
            if (left <= 0) break
            val name = nameOf(uri)
            val file = copyToCache(uri, name, minOf(MAX_FILE_BYTES, left)) ?: continue
            total += file.length()
            files.add(mapOf("path" to file.absolutePath, "name" to name))
        }
        return mapOf("files" to files, "text" to null, "left_out" to uris.size - files.size)
    }

    /** What the file is called there, with the ending its kind has; never a
     *  path. */
    private fun nameOf(uri: Uri): String {
        val said = try {
            contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
            )?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        } catch (_: Exception) {
            null
        }
        val clean = (said ?: "")
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ").trim().takeLast(MAX_NAME)
        val ending = try {
            MimeTypeMap.getSingleton()
                .getExtensionFromMimeType(contentResolver.getType(uri))
        } catch (_: Exception) {
            null
        }
        return when {
            clean.isEmpty() -> "Shared file" + (ending?.let { ".$it" } ?: "")
            clean.contains('.') || ending == null -> clean
            else -> "$clean.$ending"
        }
    }

    @Suppress("DEPRECATION")
    private fun streamOf(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri
        }

    @Suppress("DEPRECATION")
    private fun streamsOf(intent: Intent): List<Uri> =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)?.filterIsInstance<Uri>()
        } ?: emptyList()

    /** Copies a shared file into the cache, at most [limit] bytes. Nothing
     *  is left behind if the copy fails, comes out empty or is too big. */
    private fun copyToCache(uri: Uri, name: String, limit: Long): File? {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return null
        if (isOwnProvider(uri)) return null
        var file: File? = null
        return try {
            val dir = File(cacheDir, "shared").apply { mkdirs() }
            val ext = name.substringAfterLast('.', "")
                .filter { it.isLetterOrDigit() }.take(8).lowercase()
            val out = File.createTempFile("shared_", if (ext.isEmpty()) null else ".$ext", dir)
            file = out
            var copied = 0L
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { output ->
                    val buf = ByteArray(64 * 1024)
                    val deadline = SystemClock.elapsedRealtime() + COPY_TIMEOUT_MS
                    while (true) {
                        if (Thread.currentThread().isInterrupted ||
                            SystemClock.elapsedRealtime() >= deadline
                        ) throw IOException("Shared file copy timed out")
                        val n = input.read(buf)
                        if (n < 0) break
                        copied += n
                        if (copied > limit) throw IOException("Shared file too large")
                        output.write(buf, 0, n)
                    }
                }
            }
            if (copied > 0) {
                out
            } else {
                out.delete()
                null
            }
        } catch (e: Exception) {
            file?.delete()
            null
        }
    }

    /** A "shared file" served by this app itself: another app could point
     *  one at S&A Hub's own private files (which it can't read, but this
     *  app can), so it's never read. This app's own providers always
     *  resolve here; other apps' may not (Android 11+ hides most of them),
     *  so only a provider found to be ours is refused. */
    @Suppress("DEPRECATION")
    private fun isOwnProvider(uri: Uri): Boolean {
        val authority = uri.authority ?: return true
        if (authority.startsWith(packageName)) return true
        return try {
            packageManager.resolveContentProvider(authority, 0)?.packageName ==
                packageName
        } catch (_: Exception) {
            true
        }
    }

    private companion object {
        /** At most this many files from one share. */
        const val MAX_FILES = 20
        const val COPY_TIMEOUT_MS = 15_000L
        const val CACHE_MAX_AGE_MS = 60 * 60 * 1000L

        /** Bigger files are left out: the app says so. */
        const val MAX_FILE_BYTES = 50L * 1024 * 1024

        /** All files of one share together. */
        const val MAX_TOTAL_BYTES = 100L * 1024 * 1024

        /** The end of a long name, with its ending. */
        const val MAX_NAME = 120

        /** Shared text (an M-Pesa SMS is a few hundred characters). */
        const val MAX_TEXT = 20_000

        /** A link is short; anything longer isn't one of ours. */
        const val MAX_LINK = 500

        /** The widget's tasks (a handful of titles). */
        const val MAX_WIDGET_JSON = 64 * 1024
    }
}
