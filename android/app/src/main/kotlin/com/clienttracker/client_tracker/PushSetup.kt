package com.clienttracker.client_tracker

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Instant notifications (Firebase Cloud Messaging). Firebase is set up
 * from the details the app was built with (lib/services/push_setup.dart),
 * not a google-services.json, and only when they were given. With the app
 * closed Android shows the notifications itself, in the "sahub_alerts"
 * channel (AndroidManifest.xml).
 */
object PushSetup {
    const val CHANNEL_ID = "sahub_alerts"

    /** The channel S&A Hub's notifications go in (Android 8 and later). */
    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Tasks and reminders",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Tasks given to you or returned, @mentions and to-do reminders."
            },
        )
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "sahub/push").setMethodCallHandler { call, result ->
            when (call.method) {
                // This phone's Firebase token (null when the app was built
                // without Firebase's details).
                "token" -> {
                    val apiKey = call.argument<String>("apiKey")
                    val appId = call.argument<String>("appId")
                    val projectId = call.argument<String>("projectId")
                    val senderId = call.argument<String>("senderId")
                    if (apiKey.isNullOrBlank() || appId.isNullOrBlank() ||
                        projectId.isNullOrBlank() || senderId.isNullOrBlank()
                    ) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    try {
                        if (FirebaseApp.getApps(context).isEmpty()) {
                            FirebaseApp.initializeApp(
                                context,
                                FirebaseOptions.Builder()
                                    .setApiKey(apiKey)
                                    .setApplicationId(appId)
                                    .setProjectId(projectId)
                                    .setGcmSenderId(senderId)
                                    .build(),
                            )
                        }
                        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                            if (task.isSuccessful) {
                                result.success(task.result)
                            } else {
                                result.error("token_failed", task.exception?.message, null)
                            }
                        }
                    } catch (e: Exception) {
                        result.error("firebase_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
