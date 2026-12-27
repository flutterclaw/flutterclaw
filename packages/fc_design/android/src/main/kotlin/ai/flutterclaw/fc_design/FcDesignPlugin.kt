package ai.flutterclaw.fc_design

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** What the design system needs from Android and Flutter does not offer. */
class FcDesignPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}
