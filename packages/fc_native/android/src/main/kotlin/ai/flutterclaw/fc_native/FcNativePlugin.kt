package ai.flutterclaw.fc_native

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** Registers the platform channels defined in `pigeons/`. */
class FcNativePlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}
