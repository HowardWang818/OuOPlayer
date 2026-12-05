package com.ouo.car

import android.content.Context
import androidx.car.app.connection.CarConnection
import androidx.lifecycle.Observer
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel

/**
 * Whether Android Auto is showing the phone right now, so lyrics can go to
 * the car and the phone's notification separately (both read the same media
 * session), and 連上車子時切回音樂.
 *
 * 1.27.0: a plugin (was set up by MainActivity), so it also tells when only
 * the media service started the app.
 */
class OuoCarPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private var connection: CarConnection? = null
    private var channel: EventChannel? = null
    private var observer: Observer<Int>? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        connection = CarConnection(binding.applicationContext)
        channel = EventChannel(binding.binaryMessenger, "ouo/car").also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        onCancel(null)
        channel?.setStreamHandler(null)
        channel = null
        connection = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val o = Observer<Int> { type -> events.success(type != CarConnection.CONNECTION_TYPE_NOT_CONNECTED) }
        observer = o
        connection?.type?.observeForever(o)
    }

    override fun onCancel(arguments: Any?) {
        observer?.let { connection?.type?.removeObserver(it) }
        observer = null
    }
}
