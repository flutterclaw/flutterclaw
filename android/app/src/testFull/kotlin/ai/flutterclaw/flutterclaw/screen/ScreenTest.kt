package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenEvent
import ai.flutterclaw.flutterclaw.FullApplication
import ai.flutterclaw.flutterclaw.R
import android.graphics.Rect
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import java.time.Duration
import kotlin.test.assertNotNull
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import org.junit.Before
import org.junit.runner.RunWith
import org.robolectric.Robolectric.buildService
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowWindowManagerImpl

/** A phone on which the user switched on screen control, and what its screen shows. */
@RunWith(RobolectricTestRunner::class)
@Config(application = FullApplication::class)
@OptIn(ExperimentalCoroutinesApi::class)
abstract class ScreenTest {
    protected val application: FullApplication = ApplicationProvider.getApplicationContext()
    protected var isOnScreen = true
    protected val control =
        ScreenControl(application, worker = Dispatchers.Main.immediate, isOnScreen = { isOnScreen })
    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    protected val events = mutableListOf<ScreenEvent>()
    protected lateinit var service: ScreenService

    @Before
    fun switchOn() {
        // AndroidX asks for it before Android 13, and only its manifest declares it.
        shadowOf(application).grantPermissions("${application.packageName}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION")
        scope.launch { control.events().collect { events += it } }
        service = buildService(ScreenService::class.java).create().get()
        control.connected(service)
    }

    protected fun settle(millis: Long = 0) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis))

    protected fun <T> begin(action: suspend ScreenControl.() -> T): Deferred<T> =
        scope.async { control.action() }.also { settle() }

    protected fun <T> run(action: suspend ScreenControl.() -> T): T {
        val result = begin(action)
        settle(5_000)
        return result.getCompleted()
    }

    protected fun failure(action: suspend ScreenControl.() -> Any?): String {
        val result = begin(action)
        settle(10_000)
        return (assertNotNull(result.getCompletionExceptionOrNull()) as NativeError).code
    }

    protected fun showBar() = run { showControlBar("Lola", "Opens the mail", LABELS) }

    protected fun touchOutside() {
        val event = MotionEvent.obtain(0, 0, MotionEvent.ACTION_OUTSIDE, 0f, 0f, 0)
        bar.dispatchTouchEvent(event)
        settle()
    }

    protected fun line() = bar.findViewById<TextView>(R.id.control_step).text.toString()

    protected fun press(id: Int) = bar.findViewById<View>(id).performClick()

    protected val bars
        get() = Shadow.extract<ShadowWindowManagerImpl>(service.getSystemService(WindowManager::class.java))
            .views.filter { it.findViewById<View>(R.id.control_stop) != null }

    protected val bar: View get() = bars.last()

    @Suppress("DEPRECATION") // The constructor came with Android 11.
    protected fun node(
        app: String = MAIL,
        text: String? = null,
        bounds: Rect = Rect(0, 0, 100, 100),
        vararg children: AccessibilityNodeInfo,
        change: AccessibilityNodeInfo.() -> Unit = {},
    ): AccessibilityNodeInfo = AccessibilityNodeInfo.obtain().apply {
        packageName = app
        className = "android.widget.TextView"
        this.text = text
        isVisibleToUser = true
        isEnabled = true
        setBoundsInScreen(bounds)
        change()
        shadowOf(this).setRefreshReturnValue(true)
        children.forEach { shadowOf(this).addChild(it) }
    }

    protected fun show(root: AccessibilityNodeInfo, type: Int = AccessibilityWindowInfo.TYPE_APPLICATION) {
        val window = Shadow.newInstanceOf(AccessibilityWindowInfo::class.java)
        shadowOf(window).apply {
            setRoot(root)
            setType(type)
            setActive(true)
            setBoundsInScreen(Rect(0, 0, 320, 470))
        }
        shadowOf(root).setAccessibilityWindowInfo(window)
        shadowOf(service).setWindows(listOf(window))
    }

    protected companion object {
        val LABELS = ScreenBarLabels(stop = "Stop", goOn = "Continue", paused = "Paused", asking = "Waiting for you")
        const val MAIL = "com.mail"
        const val SYSTEM_UI = "com.android.systemui"
    }
}
