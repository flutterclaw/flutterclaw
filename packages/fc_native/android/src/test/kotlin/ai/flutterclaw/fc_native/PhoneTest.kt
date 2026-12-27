package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.engine.FcActivity
import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.AssetManager
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.loader.FlutterLoader
import java.nio.ByteBuffer
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import org.junit.After
import org.junit.Before
import org.junit.runner.RunWith
import org.robolectric.Robolectric.buildActivity
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.shadows.ShadowApplication

/** A process on a phone, with everything of the package in it except Dart itself. */
@RunWith(RobolectricTestRunner::class)
abstract class PhoneTest {
    internal val application: Application = ApplicationProvider.getApplicationContext()
    internal val shadow: ShadowApplication get() = shadowOf(application)
    internal val native get() = FcNative.of(application)

    /** How many engines started `main()`. */
    internal val startedEngines get() = FakeFlutterJni.started
    internal val destroyedEngines get() = FakeFlutterJni.destroyed

    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())

    @Before
    fun startProcess() {
        FakeFlutterJni.started = 0
        FakeFlutterJni.destroyed = 0
        val flutter = FlutterInjector.Builder()
            .setFlutterJNIFactory(object : FlutterJNI.Factory() {
                override fun provideFlutterJNI(): FlutterJNI = FakeFlutterJni()
            })
            .setFlutterLoader(FakeFlutterLoader())
            .build()
        // The loader has just read the one before.
        FlutterInjector.reset()
        FlutterInjector.setInstance(flutter)
        // AndroidX asks for it before Android 13, and only its manifest declares it.
        shadow.grantPermissions("${application.packageName}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION")
        application.applicationInfo.nativeLibraryDir = "/nothing/here"
        // The launcher has to know the activity, as the app declares it.
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val component = ComponentName(application, TestActivity::class.java)
        shadowOf(application.packageManager).run {
            addActivityIfNotPresent(component)
            addIntentFilterForActivity(
                component,
                IntentFilter(launcher.action).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
            )
        }
    }

    @After
    fun endProcess() {
        scope.cancel()
        newProcess()
        FlutterInjector.reset()
    }

    /** What is on disk stays, everything else is gone. */
    internal fun newProcess() = FcNative.forget()

    /** The user opens the app. Nothing is drawn: that needs the native half of the engine. */
    internal fun open(intent: Intent? = null): ActivityController<TestActivity> =
        buildActivity(TestActivity::class.java, intent).create().start().postCreate(null).resume()

    /** Listens as Dart does. */
    @OptIn(ExperimentalCoroutinesApi::class)
    internal fun <T> listen(events: Flow<T>): Listening<T> {
        val heard = mutableListOf<T>()
        val job = scope.async { events.collect { heard += it } }
        settle()
        if (job.isCompleted) job.getCompleted()
        return Listening(heard, job)
    }

    internal class Listening<T>(val heard: List<T>, val job: Job)

    internal fun pass(time: Duration) = shadowOf(Looper.getMainLooper()).idleFor(time)

    internal fun settle() = shadowOf(Looper.getMainLooper()).idle()
}

/** What the app declares. */
class TestActivity : FcActivity() {
    val engine get() = flutterEngine
    val choices get() = listOf(initialRoute, cachedEngineId, shouldDestroyEngineWithHost())
}

/** An engine without its native half. */
internal class FakeFlutterJni : FlutterJNI() {
    private var isAttached = false

    override fun isAttached() = isAttached

    override fun attachToNative() {
        isAttached = true
    }

    override fun detachFromNativeAndReleaseResources() {
        isAttached = false
        destroyed++
    }

    override fun runBundleAndSnapshotFromLibrary(
        bundlePath: String,
        entrypointFunctionName: String?,
        pathToEntrypointFunction: String?,
        assetManager: AssetManager,
        entrypointArgs: List<String>?,
        engineId: Long,
    ) {
        started++
    }

    override fun getIsSoftwareRenderingEnabled() = false

    override fun dispatchEmptyPlatformMessage(channel: String, responseId: Int) = Unit

    override fun dispatchPlatformMessage(channel: String, message: ByteBuffer?, position: Int, responseId: Int) = Unit

    override fun updateDisplayMetrics(displayId: Int, width: Float, height: Float, density: Float) = Unit

    override fun updateRefreshRate() = Unit

    override fun setAccessibilityFeatures(flags: Int) = Unit

    override fun setSemanticsEnabled(enabled: Boolean) = Unit

    override fun onSurfaceDestroyed() = Unit

    override fun notifyLowMemoryWarning() = Unit

    companion object {
        var started = 0
        var destroyed = 0
    }
}

private class FakeFlutterLoader : FlutterLoader() {
    override fun startInitialization(context: Context) = Unit

    override fun ensureInitializationComplete(context: Context, arguments: Array<out String>?) = Unit

    override fun initialized() = true

    override fun findAppBundlePath() = "flutter_assets"

    override fun automaticallyRegisterPlugins() = false
}
