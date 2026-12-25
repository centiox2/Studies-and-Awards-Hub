package com.clienttracker.client_tracker

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Lends files from the converter's folder (res/xml/converted_files.xml). */
class ConvertedFiles : FileProvider()

/**
 * File converter › Share: hands files the app has just made to the app the
 * person picks. Only files in the converter's own cache folder.
 */
object ShareOut {
    fun register(activity: Activity, messenger: BinaryMessenger) {
        // Copies from the last time the app ran.
        File(activity.cacheDir, "converted").listFiles()?.forEach { file ->
            if (file.lastModified() < System.currentTimeMillis() - DAY_MS) {
                file.deleteRecursively()
            }
        }
        MethodChannel(messenger, "sahub/share_out").setMethodCallHandler { call, result ->
            when (call.method) {
                "files" -> try {
                    val paths = (call.arguments as List<*>).map { it as String }
                    share(activity, paths)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("not_shared", e.javaClass.simpleName, null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun share(activity: Activity, paths: List<String>) {
        val folder = File(activity.cacheDir, "converted").canonicalFile
        val uris = ArrayList<Uri>()
        val types = HashSet<String>()
        for (path in paths) {
            val file = File(path).canonicalFile
            require(file.startsWith(folder) && file.isFile)
            uris.add(
                FileProvider.getUriForFile(
                    activity, "${activity.packageName}.converted", file,
                ),
            )
            types.add(
                MimeTypeMap.getSingleton()
                    .getMimeTypeFromExtension(file.extension.lowercase())
                    ?: "application/octet-stream",
            )
        }
        require(uris.isNotEmpty())
        val send = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE)
                .putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        send.type = types.singleOrNull() ?: "*/*"
        val lent = ClipData.newRawUri("", uris[0])
        uris.drop(1).forEach { lent.addItem(ClipData.Item(it)) }
        send.clipData = lent
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(Intent.createChooser(send, null))
    }

    private const val DAY_MS = 24 * 60 * 60 * 1000L
}
