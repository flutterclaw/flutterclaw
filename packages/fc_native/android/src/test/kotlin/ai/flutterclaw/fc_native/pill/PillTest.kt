package ai.flutterclaw.fc_native.pill

import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.PillHidden
import ai.flutterclaw.fc_native.PillPhase
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.WorkPill
import ai.flutterclaw.fc_native.engine.OpenIntents
import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
import android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
import android.view.accessibility.AccessibilityEvent
import android.widget.TextView
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Before
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowSettings
import org.robolectric.shadows.ShadowWindowManagerImpl

class PillTest : PhoneTest() {
    private val work = WorkPill(
        id = "a",
        agent = "Lola",
        orbColors = listOf(0xFF7FB2FF, 0xFF6A4BE0, 0xFF2A1466),
        attention = 0xFFB26A00,
        step = "Reading a page",
        earlier = listOf("Searched the web", "Checked your calendar", "Read a file"),
        phase = PillPhase.WORKING,
        payload = "p",
        hideLabel = "Hide",
        moveLabel = "Move",
    )
    private val pill get() = native.pill

    private fun windowsOf(context: Context) =
        Shadow.extract<ShadowWindowManagerImpl>(context.getSystemService(WindowManager::class.java))
            .views.filterIsInstance<PillWindow>()

    private val shown get() = windowsOf(application).singleOrNull()
    private val place get() = shown!!.layoutParams as WindowManager.LayoutParams

    private fun line(id: Int) = shown!!.findViewById<TextView>(id).takeIf { it.visibility == View.VISIBLE }?.text?.toString()

    @Before
    fun allow() {
        ShadowSettings.setCanDrawOverlays(true)
        awake(true)
    }

    private fun awake(isAwake: Boolean) =
        shadowOf(application.getSystemService(PowerManager::class.java)).turnScreenOn(isAwake)

    private fun locked(isLocked: Boolean) =
        shadowOf(application.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(isLocked)

    private fun hear(action: String) {
        application.sendBroadcast(Intent(action))
        settle()
    }

    @Test
    fun `it shows the step and what was before, and leaves everything else to the app`() {
        assertTrue(pill.show(work))
        assertEquals("Reading a page", line(R.id.fc_pill_step))
        assertEquals("Searched the web", line(R.id.fc_pill_before))
        assertEquals("Checked your calendar", line(R.id.fc_pill_first))
        assertEquals("Lola: Reading a page", shown!!.contentDescription)
        assertEquals(TYPE_APPLICATION_OVERLAY, place.type)
        val free = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
        assertEquals(free, place.flags and free)
        assertEquals(0, place.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val before = shown
        pill.show(work.copy(step = "Writing"))
        assertEquals("Writing", line(R.id.fc_pill_step))
        assertEquals(before, shown)
    }

    @Test
    fun `without a permission there is none`() {
        ShadowSettings.setCanDrawOverlays(false)
        assertFalse(pill.isAllowed())
        assertFalse(pill.show(work))
        assertNull(shown)
    }

    @Test
    fun `the accessibility service is enough`() {
        ShadowSettings.setCanDrawOverlays(false)
        val service = buildService(Eyes::class.java).create().get()
        pill.show(work)
        native.overApps.service = service
        assertTrue(pill.isAllowed())
        val window = windowsOf(service).single()
        assertEquals(TYPE_ACCESSIBILITY_OVERLAY, (window.layoutParams as WindowManager.LayoutParams).type)
        native.overApps.service = null
        assertEquals(emptyList(), windowsOf(service))
    }

    @Test
    fun `it is not there while the phone is locked, operated or shows our app`() {
        pill.show(work)
        awake(false)
        hear(Intent.ACTION_SCREEN_OFF)
        assertNull(shown)
        awake(true)
        locked(true)
        hear(Intent.ACTION_SCREEN_ON)
        pill.show(work.copy(step = "Writing"))
        assertNull(shown)
        locked(false)
        hear(Intent.ACTION_USER_PRESENT)
        assertEquals("Writing", line(R.id.fc_pill_step))

        native.overApps.isOperated = true
        assertNull(shown)
        native.overApps.isOperated = false
        assertNotNull(shown)

        val app = open()
        assertNull(shown)
        app.pause().stop()
        assertNotNull(shown)
    }

    @Test
    fun `it says for a moment how it ended, and the next one waits`() {
        pill.show(work)
        pill.end(work.copy(step = "Done", phase = PillPhase.DONE))
        assertEquals(View.VISIBLE, shown!!.findViewById<View>(R.id.fc_pill_sign).visibility)
        pill.show(work.copy(id = "b", step = "Writing"))
        assertEquals("Done", line(R.id.fc_pill_step))
        pass(Duration.ofMillis(Pill.LINGER_MILLIS))
        assertEquals("Writing", line(R.id.fc_pill_step))
        assertEquals(View.GONE, shown!!.findViewById<View>(R.id.fc_pill_sign).visibility)
        // Not the one that is shown.
        pill.end(work)
        assertEquals("Writing", line(R.id.fc_pill_step))
        pill.hide()
        assertNull(shown)
        assertFalse(shadow.registeredReceivers.any { it.intentFilter.hasAction(Intent.ACTION_USER_PRESENT) })
    }

    @Test
    fun `an end that nobody saw is not shown later`() {
        pill.show(work)
        locked(true)
        hear(Intent.ACTION_SCREEN_ON)
        pill.end(work.copy(phase = PillPhase.DONE))
        locked(false)
        hear(Intent.ACTION_USER_PRESENT)
        assertNull(shown)
    }

    @Test
    fun `a tap opens the chat`() {
        pill.show(work)
        drag(0f to 0f)
        val intent = assertNotNull(shadow.nextStartedActivity)
        assertEquals(OpenIntents.Target.Notice("a", "p"), native.openIntents.read(intent))
    }

    @Test
    fun `a swipe takes it away for this work`() {
        val events = listen(pill.events())
        pill.show(work)
        drag(20f to 0f, 60f to 2f, 120f to 4f)
        settle()
        assertNull(shown)
        assertEquals(listOf(PillHidden("a")), events.heard)
        // What was on its way already.
        pill.show(work.copy(step = "Writing"))
        assertNull(shown)
        pill.show(work.copy(id = "b"))
        assertNotNull(shown)
        assertNull(shadow.nextStartedActivity)
    }

    @Test
    fun `it stays where it was dragged`() {
        pill.show(work)
        assertEquals(Gravity.RIGHT, place.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        val before = place.y
        drag(0f to 20f, 0f to 50f, slowly = true)
        assertEquals(before + 50, place.y)
        val margin = place.x
        drag(-40f to 0f, -300f to 0f, slowly = true)
        assertEquals(Gravity.LEFT, place.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        assertEquals(margin, place.x)
        pill.hide()
        pill.show(work)
        assertEquals(Gravity.LEFT, place.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        assertTrue(place.y in before + 48..before + 50)
    }

    @Test
    @Config(qualifiers = "ar-ldrtl")
    fun `it begins where a line ends`() {
        pill.show(work)
        assertEquals(Gravity.LEFT, place.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
    }

    @Test
    fun `a screen reader can do what a finger can`() {
        val events = listen(pill.events())
        pill.show(work)
        fun act(label: String) {
            val info = shown!!.createAccessibilityNodeInfo()
            assertTrue(shown!!.performAccessibilityAction(info.actionList.single { it.label == label }.id, null))
            settle()
        }
        act("Move")
        assertEquals(Gravity.LEFT, place.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        act("Hide")
        assertNull(shown)
        assertEquals(1, events.heard.size)
    }

    @Test
    fun `large letters get the room of the oldest step`() {
        application.resources.configuration.fontScale = 2f
        pill.show(work)
        assertEquals("Searched the web", line(R.id.fc_pill_before))
        assertNull(line(R.id.fc_pill_first))
    }

    /** From the middle of the pill over [points], which count from where it began. */
    private fun drag(vararg points: Pair<Float, Float>, slowly: Boolean = false) {
        val pause = if (slowly) 1_000L else 16L
        val window = shown!!
        window.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
        window.layout(0, 0, 120, 48)
        var time = 0L
        fun send(action: Int, point: Pair<Float, Float>) {
            val event = MotionEvent.obtain(0, time, action, 200 + point.first, 200 + point.second, 0)
            window.dispatchTouchEvent(event)
            time += pause
        }
        send(MotionEvent.ACTION_DOWN, 0f to 0f)
        points.forEach { send(MotionEvent.ACTION_MOVE, it) }
        if (slowly) send(MotionEvent.ACTION_MOVE, points.last())
        send(MotionEvent.ACTION_UP, points.last())
    }

    class Eyes : AccessibilityService() {
        override fun onAccessibilityEvent(event: AccessibilityEvent) = Unit

        override fun onInterrupt() = Unit
    }
}
