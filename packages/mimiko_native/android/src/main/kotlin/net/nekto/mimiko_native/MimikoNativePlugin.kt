package net.nekto.mimiko_native

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Регистрирует канал `net.nekto.mimiko/platform` в каждом FlutterEngine
 * (UI, фоновом AudioService и WorkManager), а ActivityAware-методы связывает
 * при подключении окна.
 */
class MimikoNativePlugin :
    FlutterPlugin,
    ActivityAware,
    PluginRegistry.NewIntentListener {

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null

    interface HostBridge {
        fun onEngineAttached()
        fun onMethodCall(
            call: MethodCall,
            result: MethodChannel.Result,
            activity: Activity?,
        ): Boolean

        fun onActivityIntent(
            intent: Intent?,
            isReattach: Boolean,
            channel: MethodChannel?,
        )
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            val bridge = hostBridge
            if (bridge != null && bridge.onMethodCall(call, result, activity)) {
                return@setMethodCallHandler
            }
            result.notImplemented()
        }
        hostBridge?.onEngineAttached()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachActivity(binding, isReattach = false)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachActivity(binding, isReattach = true)
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    override fun onNewIntent(intent: Intent): Boolean {
        hostBridge?.onActivityIntent(intent, isReattach = false, channel = channel)
        return false
    }

    private fun attachActivity(binding: ActivityPluginBinding, isReattach: Boolean) {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = binding
        activity = binding.activity
        binding.addOnNewIntentListener(this)
        hostBridge?.onActivityIntent(
            binding.activity.intent,
            isReattach = isReattach,
            channel = channel,
        )
    }

    private fun detachActivity() {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
        activity = null
    }

    companion object {
        const val CHANNEL_NAME = "net.nekto.mimiko/platform"

        @Volatile
        var hostBridge: HostBridge? = null
    }
}
