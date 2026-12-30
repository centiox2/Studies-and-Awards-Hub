package com.clienttracker.client_tracker

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Settings › Your account › Ask who it is: the phone's own fingerprint,
 * face, PIN, pattern or password. The app is only told yes or no.
 */
object DeviceUnlock {
    private const val REQUEST = 7431

    /** The question that waits for an answer; one at a time. */
    private var asked: MethodChannel.Result? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "sahub/unlock").setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(if (keyguard(activity).isDeviceSecure) "yes" else "no")
                "ask" -> ask(activity, call.argument<String>("title") ?: "S&A Hub", result)
                else -> result.notImplemented()
            }
        }
    }

    private fun keyguard(context: Context) =
        context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    private fun ask(activity: Activity, title: String, result: MethodChannel.Result) {
        if (!keyguard(activity).isDeviceSecure) {
            result.success("cannot")
            return
        }
        // A question left open from before (the screen turned): it's over.
        answer("no")
        asked = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                prompt(activity, title)
            } else {
                @Suppress("DEPRECATION")
                val intent = keyguard(activity).createConfirmDeviceCredentialIntent(title, null)
                if (intent == null) {
                    answer("cannot")
                } else {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST)
                }
            }
        } catch (_: Exception) {
            answer("cannot")
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun prompt(activity: Activity, title: String) {
        val builder = BiometricPrompt.Builder(activity).setTitle(title)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setAllowedAuthenticators(
                Authenticators.BIOMETRIC_WEAK or Authenticators.DEVICE_CREDENTIAL,
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setDeviceCredentialAllowed(true)
        }
        val mine = asked
        builder.build().authenticate(
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) {
                    if (asked === mine) answer("yes")
                }

                // Closed, too many tries, no reader… (A finger that isn't
                // known is not an end: the question stays.)
                override fun onAuthenticationError(code: Int, words: CharSequence?) {
                    if (asked === mine) answer("no")
                }
            },
        )
    }

    /** True when [request] was this question's. */
    fun returned(request: Int, result: Int): Boolean {
        if (request != REQUEST) return false
        answer(if (result == Activity.RESULT_OK) "yes" else "no")
        return true
    }

    private fun answer(what: String) {
        val to = asked ?: return
        asked = null
        to.success(what)
    }
}
