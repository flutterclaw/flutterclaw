package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.core.unpackExtras
import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.flags.FlutterEngineFlagsProviderImpl

/**
 * The window of the app. It borrows the engine of the process and leaves it running when it
 * goes, so a rotation or "Don't keep activities" costs nothing but a new view.
 *
 * The activity is exported and other apps can start it with any extras. None of the extras with
 * which Flutter lets an intent choose the entrypoint, the route or the engine has an effect here.
 */
open class FcActivity : FlutterFragmentActivity() {
    private val native by lazy { FcNative.of(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        intent?.unpackExtras()
        // First, because Dart may ask for the window as soon as it runs.
        native.ui.attach(this)
        // A saved state means that the intent was read before.
        if (savedInstanceState == null) native.launches.open(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.unpackExtras()
        setIntent(intent)
        native.launches.open(intent)
    }

    override fun onStart() {
        super.onStart()
        native.ui.start(this)
    }

    override fun onStop() {
        super.onStop()
        native.ui.stop(this)
    }

    /**
     * Every window that the app or a plugin opens from here passes through this. Only those that
     * bring something back, like the camera, have a number.
     */
    @Deprecated("Deprecated in Java")
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        if (requestCode >= 0) native.absences.openedWindow()
        @Suppress("DEPRECATION")
        super.startActivityForResult(intent, requestCode, options)
    }

    override fun onDestroy() {
        super.onDestroy()
        native.ui.detach(this)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        // Only debug builds read flags of `flutter run` from the intent.
        val arguments = FlutterEngineFlagsProviderImpl.INSTANCE.getFlags(intent)
        return native.engine.start(arguments.toTypedArray(), forUi = true)
    }

    /** Flutter destroys an engine that a fragment "made", and believes that of ours. */
    override fun createFlutterFragment(): FlutterFragment = super.createFlutterFragment().also {
        it.arguments = Bundle(it.arguments).apply { putBoolean(DESTROY_ENGINE, false) }
    }

    override fun shouldDestroyEngineWithHost() = false

    override fun getCachedEngineId(): String? = null

    override fun getCachedEngineGroupId(): String? = null

    override fun getDartEntrypointFunctionName() = "main"

    override fun getDartEntrypointArgs(): List<String>? = null

    override fun getInitialRoute(): String = "/"

    override fun getBackgroundMode() =
        FlutterActivityLaunchConfigs.BackgroundMode.opaque

    private companion object {
        /** `FlutterFragment.ARG_DESTROY_ENGINE_WITH_FRAGMENT`, which only its subclasses can see. */
        const val DESTROY_ENGINE = "destroy_engine_with_fragment"
    }
}
