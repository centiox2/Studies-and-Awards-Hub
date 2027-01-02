package com.clienttracker.client_tracker

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * What this phone is: its memory, processor and model, for Insights and
 * security › Devices (lib/services/device_facts.dart).
 */
object DeviceFacts {
    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "sahub/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "facts" -> {
                    val memory = ActivityManager.MemoryInfo()
                    (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
                        .getMemoryInfo(memory)
                    val processor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}"
                    } else {
                        Build.HARDWARE
                    }
                    result.success(
                        mapOf(
                            "memory_mb" to memory.totalMem / (1024 * 1024),
                            "processor" to processor,
                            "maker" to Build.MANUFACTURER,
                            "model" to Build.MODEL,
                            "system" to "Android ${Build.VERSION.RELEASE}",
                        ),
                    )
                }
                else -> result.notImplemented()
            }
        }
    }
}
