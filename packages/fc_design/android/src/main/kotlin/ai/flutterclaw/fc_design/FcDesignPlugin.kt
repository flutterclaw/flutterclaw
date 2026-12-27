package ai.flutterclaw.fc_design

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

/** What the design system needs from Android and Flutter does not offer. */
class FcDesignPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null
    private var look: SystemLook? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val channel = MethodChannel(binding.binaryMessenger, "ai.flutterclaw/design/system")
        val look = SystemLook(binding.applicationContext) { channel.invokeMethod("changed", it) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> result.success(look.read())
                // Bars and dialogs are drawn by Flutter here, which knows already.
                "appearance" -> result.success(null)
                else -> result.notImplemented()
            }
        }
        look.start()
        this.channel = channel
        this.look = look
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        look?.stop()
        channel?.setMethodCallHandler(null)
        look = null
        channel = null
    }
}
