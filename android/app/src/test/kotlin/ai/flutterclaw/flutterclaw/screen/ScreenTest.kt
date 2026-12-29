package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenEvent
import ai.flutterclaw.fc_native.ScreenFinger
import ai.flutterclaw.fc_native.pill.OverApps
import ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService
import ai.flutterclaw.flutterclaw.FlutterClawApplication
import ai.flutterclaw.flutterclaw.R
import android.graphics.Rect
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import java.time.Duration
import java.util.IdentityHashMap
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
@Config(application = FlutterClawApplication::class)
@OptIn(ExperimentalCoroutinesApi::class)
abstract class ScreenTest {
    protected val application: FlutterClawApplication = ApplicationProvider.getApplicationContext()
    protected var isOnScreen = true

    /** How the settings of the phone call some of their pages. */
    protected var titles = mapOf(
        "accessibility_settings" to "Bedienungshilfen",
        "development_settings_title" to "Entwickleroptionen",
        "special_access" to "Spezieller App-Zugriff",
        "lock_settings_title" to "Displaysperre",
    )
    protected val overApps = OverApps()
    protected val control =
        ScreenControl(
            application,
            worker = Dispatchers.Main.immediate,
            isOnScreen = { isOnScreen },
            settings = SettingsGuard(application) { titles },
            overApps = overApps,
        )
    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    protected val events = mutableListOf<ScreenEvent>()
    protected lateinit var service: ScreenService

    @Before
    fun switchOn() {
        // AndroidX asks for it before Android 13, and only its manifest declares it.
        shadowOf(application).grantPermissions("${application.packageName}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION")
        scope.launch { control.events().collect { events += it } }
        service = buildService(FlutterClawAccessibilityService::class.java).create().get()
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

    protected fun showBar(vararg apps: String = arrayOf(MAIL, "com.other", SYSTEM_UI)) = run {
        showControlBar("Lola", "Opens the mail", LABELS, false)
        allowApps(apps.toList())
    }

    protected fun at(x: Long, y: Long) = way(x, y, x, y, 60)

    protected fun way(fromX: Long, fromY: Long, toX: Long, toY: Long, millis: Long, hold: Long = 0) =
        listOf(ScreenFinger(fromX, fromY, toX, toY, 0, hold, millis))

    /** Lets the last gesture come to its end. */
    protected fun finish(count: Int = 1) = repeat(count) {
        shadowOf(service).gesturesDispatched.last().let { it.callback().onCompleted(it.description()) }
        settle()
    }

    /** The app tells the system that something changed. */
    protected fun change(app: String = MAIL, by: String = "android.widget.TextView") {
        @Suppress("DEPRECATION")
        val event = AccessibilityEvent.obtain(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED)
        event.packageName = app
        event.className = by
        // The service itself belongs to the control of the application.
        control.heard(event)
    }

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
        inside[this] = children.toList()
    }

    /** A node gives out copies of its children. */
    private val inside = IdentityHashMap<AccessibilityNodeInfo, List<AccessibilityNodeInfo>>()

    protected fun show(root: AccessibilityNodeInfo, type: Int = AccessibilityWindowInfo.TYPE_APPLICATION) =
        shadowOf(service).setWindows(listOf(window(root, type = type)))

    private var windowIds = 0

    protected fun window(
        root: AccessibilityNodeInfo,
        bounds: Rect = Rect(0, 0, 320, 470),
        type: Int = AccessibilityWindowInfo.TYPE_APPLICATION,
        isActive: Boolean = true,
    ): AccessibilityWindowInfo {
        val window = Shadow.newInstanceOf(AccessibilityWindowInfo::class.java)
        shadowOf(window).apply {
            setRoot(root)
            setType(type)
            setActive(isActive)
            setBoundsInScreen(bounds)
            setId(++windowIds)
        }
        root.everything().forEach { shadowOf(it).setAccessibilityWindowInfo(window) }
        return window
    }

    private fun AccessibilityNodeInfo.everything(): List<AccessibilityNodeInfo> =
        listOf(this) + inside[this].orEmpty().flatMap { it.everything() }

    protected companion object {
        val LABELS = ScreenBarLabels(stop = "Stop", goOn = "Continue", paused = "Paused", asking = "Waiting for you")
        const val MAIL = "com.mail"
        const val SETTINGS = "com.android.settings"
        const val SYSTEM_UI = "com.android.systemui"
    }
}
