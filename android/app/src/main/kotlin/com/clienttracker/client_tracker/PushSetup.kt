package com.clienttracker.client_tracker

import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Instant notifications (Firebase Cloud Messaging). Firebase is set up
 * from the details the app was built with (lib/services/push_setup.dart),
 * not a google-services.json, and only when they were given. With the app
 * closed Android shows the notifications itself, in the channel of the
 * sound chosen in Settings (lib/services/alert_sound.dart).
 */
object PushSetup {
    /** Every channel with a sound starts with this. */
    private const val CHANNELS = "sahub_alerts"
    private const val FIRST_CHANNEL = "sahub_alerts_v2_system"

    /** To the app, while it's open. */
    private var channel: MethodChannel? = null
    private var player: MediaPlayer? = null

    /**
     * A channel for the first notification on a new phone (Android 8 and
     * later); the app then keeps the one for the chosen sound.
     */
    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.notificationChannels.any { it.id.startsWith(CHANNELS) }) return
        manager.createNotificationChannel(
            NotificationChannel(
                FIRST_CHANNEL,
                "Tasks and reminders",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Tasks given to you or returned, @mentions and to-do reminders."
                setSound(
                    Settings.System.DEFAULT_NOTIFICATION_URI,
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                enableVibration(true)
            },
        )
    }

    /** Tells the app (when it's open), on the main thread. */
    fun tell(method: String) {
        Handler(Looper.getMainLooper()).post { channel?.invokeMethod(method, null) }
    }

    /** The phone is on silent, vibrate or Do not disturb. */
    private fun silent(context: Context): Boolean {
        val audio = context.getSystemService(AudioManager::class.java)
        val manager = context.getSystemService(NotificationManager::class.java)
        return audio?.ringerMode != AudioManager.RINGER_MODE_NORMAL ||
            (manager?.currentInterruptionFilter ?: 0) >
            NotificationManager.INTERRUPTION_FILTER_ALL
    }

    /** A notification's sound with the app open (closed: the channel's). */
    private fun play(context: Context, name: String, volume: Float): Boolean {
        // "system": the phone's own.
        val own = name == "system"
        val id = context.resources.getIdentifier("sahub_$name", "raw", context.packageName)
        if (id == 0 && !own) return false
        player?.release()
        player = null
        val next = MediaPlayer()
        return try {
            if (own) {
                next.setDataSource(context, Settings.System.DEFAULT_NOTIFICATION_URI)
            } else {
                context.resources.openRawResourceFd(id).use {
                    next.setDataSource(it.fileDescriptor, it.startOffset, it.length)
                }
            }
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            next.setVolume(volume, volume)
            next.setOnCompletionListener {
                it.release()
                if (player === it) player = null
            }
            next.prepare()
            next.start()
            player = next
            true
        } catch (_: Exception) {
            next.release()
            false
        }
    }

    fun register(context: Context, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "sahub/push")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "playSound" -> {
                    val name = call.argument<String>("name")
                    val volume = call.argument<Double>("volume") ?: 1.0
                    val anyway = call.argument<Boolean>("anyway") ?: false
                    result.success(
                        name != null && (anyway || !silent(context)) &&
                            play(context, name, volume.toFloat()),
                    )
                }
                // What Settings says about this phone.
                "phoneState" -> {
                    val activity = context.getSystemService(ActivityManager::class.java)
                    result.success(
                        mapOf(
                            "silent" to silent(context),
                            "restricted" to (
                                Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                                    activity?.isBackgroundRestricted == true
                            ),
                        ),
                    )
                }
                // The app's page in Android's settings (its battery use).
                "openAppSettings" -> {
                    try {
                        context.startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", context.packageName, null),
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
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

/**
 * Firebase's messages. With the app closed or behind another one, Android
 * shows them itself; with it open they come here, and the app asks for
 * what's new (and shows it in its own way).
 */
class PushMessages : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) = PushSetup.tell("message")

    /** Firebase gave this phone a new token: the app registers it. */
    override fun onNewToken(token: String) = PushSetup.tell("newToken")
}
