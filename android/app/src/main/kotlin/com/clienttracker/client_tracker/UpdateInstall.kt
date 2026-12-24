package com.clienttracker.client_tracker

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Lends files from the updates folder (res/xml/update_files.xml). */
class UpdateFiles : FileProvider()

/**
 * New versions of the app: the app downloads and checks one, and it's handed
 * to Android's installer here. Android asks the person, takes only an APK
 * signed with the same key, and keeps the app's data.
 */
object UpdateInstall {
    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "sahub/update").setMethodCallHandler { call, result ->
            when (call.method) {
                // Released for 64-bit phones only.
                "supported" -> result.success(Build.SUPPORTED_64_BIT_ABIS.isNotEmpty())
                "costly" -> result.success(costly(activity))
                "install" -> try {
                    install(activity, call.arguments as String)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("not_started", e.javaClass.simpleName, null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Mobile data, or Wi-Fi that counts as it (a shared phone). */
    private fun costly(context: Context): Boolean =
        (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
            .isActiveNetworkMetered

    private fun install(activity: Activity, path: String) {
        val file = File(path).canonicalFile
        val folder = File(activity.filesDir, "updates").canonicalFile
        require(file.parentFile == folder && file.extension == "apk" && file.isFile)
        val uri = FileProvider.getUriForFile(
            activity, "${activity.packageName}.updates", file,
        )
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                // Of its own: it goes on when this app is closed for it.
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}
