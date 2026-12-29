package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.ScreenControlEnded
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService
import ai.flutterclaw.flutterclaw.R
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.provider.Settings
import android.os.PowerManager
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.TextView
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowWindowManagerImpl

/** Refuses the mark of a touch, as the system does when the service is about to end. */
@Implements(className = "android.view.WindowManagerImpl", isInAndroidSdk = false)
class NoWindowForMarks : ShadowWindowManagerImpl() {
    @Implementation
    override fun addView(view: View, params: ViewGroup.LayoutParams) {
        if (view !is ViewGroup) throw WindowManager.BadTokenException("Unable to add window")
        super.addView(view, params)
    }
}

/** Who may operate the phone, when that ends, and what an action does. */
@OptIn(ExperimentalCoroutinesApi::class)
class ScreenControlTest : ScreenTest() {
    private fun switchOnInSettings() = Settings.Secure.putString(
        application.contentResolver,
        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ComponentName(application, FlutterClawAccessibilityService::class.java).flattenToShortString(),
    )

    @Test
    fun `nothing works before the user sees who controls the phone`() {
        show(node(text = "Inbox"))
        assertEquals("stopped", failure { snapshot(10, false) })
        showBar()
        assertEquals("Lola", bar.findViewById<TextView>(R.id.control_agent).text)
        assertEquals("Inbox", run { snapshot(10, false) }.elements.single().text)
        control.updateControlBar("Reads")
        assertEquals("Reads", bar.findViewById<TextView>(R.id.control_step).text)
        control.hideControlBar()
        assertEquals("stopped", failure { touch(at(10, 10), MAIL) })
        assertEquals(emptyList(), events.filterIsInstance<ScreenControlEnded>())
    }

    @Test
    fun `the stop button ends it, once`() {
        showBar()
        bar.findViewById<View>(R.id.control_stop).performClick()
        control.hideControlBar()
        assertEquals(listOf("stop"), events.filterIsInstance<ScreenControlEnded>().map { it.reason })
        assertEquals("stopped", failure { press(ScreenKey.BACK, null) })
    }

    @Test
    fun `a click goes to what lies around the text`() {
        val clicked = mutableListOf<Int>()
        val label = node(text = "Send")
        val button = node(children = arrayOf(label)) { isClickable = true }
        shadowOf(button).setOnPerformActionListener { action, _ -> clicked.add(action) }
        show(node(children = arrayOf(button)))
        showBar()
        val id = run { snapshot(10, false) }.elements.single { it.text == "Send" }.id
        run { tapElement(id, false, MAIL) }
        assertEquals(listOf(AccessibilityNodeInfo.ACTION_CLICK), clicked)
        assertEquals("notFound", failure { tapElement(99, false, MAIL) })
    }

    @Test
    fun `an element that went away is not touched`() {
        val row = node(text = "Row") { isClickable = true }
        shadowOf(row).setRefreshReturnValue(false)
        show(node(children = arrayOf(row)))
        showBar()
        val id = run { snapshot(10, false) }.elements.single().id
        show(node(text = "Another page"))
        assertEquals("notFound", failure { tapElement(id, false, MAIL) })
    }

    @Test
    fun `a long screen is cut, and says so`() {
        show(node(children = Array(20) { node(text = "Row $it") }))
        showBar()
        val cut = run { snapshot(5, false) }
        assertEquals(5, cut.elements.size)
        assertTrue(cut.wasTruncated)
        assertFalse(run { snapshot(50, false) }.wasTruncated)
    }

    @Test
    fun `a tap is done when the finger is up`() {
        show(node(text = "Inbox"))
        showBar()
        val tap = begin { touch(at(50, 300), MAIL) }
        assertFalse(tap.isCompleted)
        shadowOf(service).gesturesDispatched.single().let { it.callback().onCompleted(it.description()) }
        settle()
        assertTrue(tap.isCompleted && tap.getCompletionExceptionOrNull() == null)
        assertEquals("failed", failure { touch(at(5_000, 10), MAIL) })
    }

    @Test
    fun `a locked phone is left alone`() {
        showBar()
        application.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
        settle()
        assertEquals("lock", events.filterIsInstance<ScreenControlEnded>().single().reason)
        shadowOf(application.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        assertEquals("locked", failure { showControlBar("Lola", "", LABELS, false) })
    }

    @Test
    fun `a phone that sleeps wakes up when it may and its lock is only a swipe`() {
        val keyguard = shadowOf(application.getSystemService(KeyguardManager::class.java))
        val power = shadowOf(application.getSystemService(PowerManager::class.java))
        power.turnScreenOn(false)
        keyguard.setKeyguardLocked(true)
        assertEquals("locked", failure { showControlBar("Lola", "", LABELS, false) })
        // A code stays with the user, also when the agent may wake the phone.
        keyguard.setIsDeviceLocked(true)
        assertEquals("locked", failure { checkUnlocked(true) })
        assertEquals("locked", failure { showControlBar("Lola", "", LABELS, true) })
        assertNull(shadowOf(application).nextStartedActivity)

        keyguard.setIsDeviceLocked(false)
        val shown = begin { showControlBar("Lola", "", LABELS, true) }
        assertEquals(WakeActivity::class.java.name, shadowOf(application).nextStartedActivity.component?.className)
        assertFalse(shown.isCompleted)
        power.turnScreenOn(true)
        keyguard.setKeyguardLocked(false)
        settle(1_000)
        assertTrue(shown.isCompleted && shown.getCompletionExceptionOrNull() == null)

        control.hideControlBar()
        keyguard.setKeyguardLocked(true)
        assertEquals("locked", failure { showControlBar("Lola", "", LABELS, true) })
    }

    @Test
    fun `it knows whether the user switched it on`() {
        assertEquals(ScreenAccess.OFF, control.access())
        switchOnInSettings()
        assertEquals(ScreenAccess.ON, control.access())
        control.disconnected(service)
        assertEquals("off", failure { showControlBar("Lola", "", LABELS, false) })
        assertNull(shadowOf(application).nextStartedActivity)
        control.openAccessSettings()
        assertEquals(Settings.ACTION_ACCESSIBILITY_SETTINGS, shadowOf(application).nextStartedActivity.action)
    }

    @Test
    fun `it waits for a service that is on but not there yet`() {
        control.disconnected(service)
        switchOnInSettings()
        val shown = begin { showControlBar("Lola", "", LABELS, false) }
        // Android waits before it starts a process again that has just ended.
        settle(5_000)
        assertFalse(shown.isCompleted)
        control.connected(service)
        settle(500)
        assertTrue(shown.isCompleted && shown.getCompletionExceptionOrNull() == null)

        control.disconnected(service)
        val unwanted = begin { showControlBar("Lola", "", LABELS, false) }
        control.hideControlBar()
        control.connected(service)
        settle(500)
        assertEquals("stopped", (unwanted.getCompletionExceptionOrNull() as NativeError).code)
        assertEquals(emptyList(), bars)
    }

    @Test
    fun `there is one bar at a time`() {
        showBar()
        begin { showControlBar("Max", "", LABELS, false) }
        begin { showControlBar("Ana", "", LABELS, false) }
        settle(5_000)
        assertEquals(listOf("Ana"), bars.map { it.findViewById<TextView>(R.id.control_agent).text })
        control.hideControlBar()
        assertEquals(emptyList(), bars)
    }

    @Test
    fun `whoever is stopped hears of it, whatever became of the action`() {
        show(node(text = "Inbox"))
        showBar()
        val opens = begin { openApp(MAIL) }
        assertEquals("notFound", (opens.getCompletionExceptionOrNull() as NativeError).code)
        install("com.other")
        val waits = begin { openApp("com.other") }
        assertFalse(waits.isCompleted)
        bar.findViewById<View>(R.id.control_stop).performClick()
        settle(5_000)
        assertEquals("stopped", (waits.getCompletionExceptionOrNull() as NativeError).code)
    }

    private fun install(app: String) = shadowOf(application.packageManager).run {
        val main = ComponentName(app, "$app.Main")
        addActivityIfNotPresent(main)
        addIntentFilterForActivity(
            main,
            IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
        )
    }

    @Test
    fun `an app may take its time to open`() {
        show(node(text = "Inbox"))
        showBar()
        install("com.other")
        val opens = begin { openApp("com.other") }
        settle(6_000)
        assertFalse(opens.isCompleted)
        show(node("com.other", "Welcome"))
        settle(1_000)
        assertNull(opens.getCompletionExceptionOrNull())
        // One that never comes.
        show(node(text = "Inbox"))
        val never = begin { openApp("com.other") }
        settle(15_000)
        assertEquals("failed", (never.getCompletionExceptionOrNull() as NativeError).code)
        // A question of the system stands there instead, and the next look says so.
        val asks = begin { openApp("com.other") }
        show(node("com.android.permissioncontroller", "Allow"))
        settle(5_000)
        assertNull(asks.getCompletionExceptionOrNull())
    }

    @Test
    fun `nothing is touched when another app came to the front`() {
        show(node(text = "Send", change = { isClickable = true }))
        showBar()
        val id = run { snapshot(10, false) }.elements.single().id
        show(node("com.other", "Pay", change = { isClickable = true }))
        assertEquals("notFound", failure { tapElement(id, false, MAIL) })
        assertEquals("notFound", failure { touch(at(10, 10), MAIL) })
        assertEquals("notFound", failure { touch(way(10, 10, 10, 50, 100), MAIL) })
        assertEquals("notFound", failure { setText(id, "x", false, false, MAIL) })
        assertEquals("notFound", failure { press(ScreenKey.ENTER, MAIL) })
        assertTrue(shadowOf(service).gesturesDispatched.isEmpty())
        run { press(ScreenKey.BACK, null) }
    }

    @Test
    fun `an app opens without control of the screen, but not from behind without the service`() {
        val launcher = IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        shadowOf(application.packageManager).run {
            for (app in listOf("com.other", "com.android.keyguard")) {
                addActivityIfNotPresent(ComponentName(app, "$app.Main"))
                addIntentFilterForActivity(ComponentName(app, "$app.Main"), launcher)
            }
        }
        isOnScreen = false
        control.disconnected(service)
        assertEquals("background", failure { openApp("com.other") })
        assertNull(shadowOf(application).nextStartedActivity)
        // Android lets an app that may operate others do it at any time.
        control.connected(service)
        run { openAddress("https://example.com") }
        assertEquals("https://example.com", shadowOf(application).nextStartedActivity.dataString)
        run { openApp("com.other") }
        assertEquals("com.other", shadowOf(application).nextStartedActivity.component?.packageName)
        assertEquals("protected", failure { openApp("com.android.keyguard") })
        assertEquals("notFound", failure { openApp("com.nobody") })
    }

    @Test
    @Config(sdk = [26, 31, 34])
    fun `it works on older phones`() {
        show(node(text = "Inbox"))
        showBar()
        assertEquals("Inbox", run { snapshot(10, false) }.elements.single().text)
        control.hideControlBar()
    }

    @Test
    @Config(shadows = [NoWindowForMarks::class])
    fun `a touch counts although its mark cannot be shown`() {
        show(node(text = "Inbox"))
        showBar()
        val tap = begin { touch(at(50, 300), MAIL) }
        finish()
        assertNull(tap.getCompletionExceptionOrNull())
    }
}
