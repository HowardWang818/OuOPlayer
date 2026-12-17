package com.ouo.ouoplayer

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The phone's model and where the sound goes now: 回報問題 and 開發人員選項.
 * Every value of "info" is text (回報問題 reads it as Map<String, String>).
 */
class DevicePlugin(private val context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "ouo/device").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "info" -> result.success(
                        mapOf(
                            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
                            "os" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
                            "android" to Build.VERSION.RELEASE,
                            "sdk" to "${Build.VERSION.SDK_INT}",
                        )
                    )
                    "output" -> result.success(output())
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("device", e.message, null)
            }
        }
    }

    /** The route media plays on, then every output connected. */
    private fun output(): Map<String, Any?> {
        @Suppress("DEPRECATION")
        val router = context.getSystemService(Context.MEDIA_ROUTER_SERVICE) as MediaRouter
        val route = router.getSelectedRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO)
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter { it.type != AudioDeviceInfo.TYPE_BUILTIN_EARPIECE && it.type != AudioDeviceInfo.TYPE_TELEPHONY }
            .map { "${typeName(it.type)}${it.productName?.toString()?.takeIf { n -> n.isNotBlank() }?.let { n -> "（$n）" } ?: ""}" }
            .distinct()
        return mapOf(
            "route" to route?.getName(context)?.toString(),
            "outputs" to outputs,
            "music" to am.isMusicActive,
        )
    }

    private fun typeName(t: Int): String = when (t) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "手機喇叭"
        AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "有線耳機"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "藍牙"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "藍牙通話"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB"
        AudioDeviceInfo.TYPE_BUS -> "車用"
        AudioDeviceInfo.TYPE_HDMI -> "HDMI"
        AudioDeviceInfo.TYPE_REMOTE_SUBMIX -> "投放"
        else -> if (Build.VERSION.SDK_INT >= 31 && t == AudioDeviceInfo.TYPE_BLE_HEADSET) "藍牙 LE" else "其他($t)"
    }
}
