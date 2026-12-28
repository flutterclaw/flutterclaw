package ai.flutterclaw.fc_native.notices

import ai.flutterclaw.fc_native.NoticeAgent
import ai.flutterclaw.fc_native.NoticeButton
import ai.flutterclaw.fc_native.NoticeTint
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.RunHidden
import ai.flutterclaw.fc_native.RunPhase
import ai.flutterclaw.fc_native.RunSpec
import android.app.Notification
import android.app.NotificationManager
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.annotation.Config

class RunsTest : PhoneTest() {
    private val manager = application.getSystemService(NotificationManager::class.java)
    private val run = RunSpec(
        id = "r",
        agent = NoticeAgent("lola", "Lola", listOf(0xFF7FB2FF, 0xFF6A4BE0, 0xFF2A1466), 0xFF445566),
        title = "Book a table",
        step = "Looks for restaurants",
        stepsDone = 1,
        stepsTotal = 4,
        phase = RunPhase.WORKING,
        startedAtMillis = 5_000,
        tint = NoticeTint(0xFF112233, 0xFFAABBCC),
        orbColors = emptyList(),
        buttons = emptyList(),
        payload = "p",
    )

    private val shown get() = manager.activeNotifications.find { it.tag == "run:r" }?.notification
    private val step get() = shown?.extras?.getString(Notification.EXTRA_TEXT)

    @Test
    fun `a live update of Android 16`() {
        assertTrue(native.runs.show(run))
        val notice = assertNotNull(shown)
        assertEquals("android.app.Notification\$ProgressStyle", notice.extras.getString(Notification.EXTRA_TEMPLATE))
        assertEquals("1/4", notice.shortCriticalText)
        assertTrue(notice.extras.getBoolean("android.requestPromotedOngoing"))
        assertTrue(notice.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertTrue(notice.extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER))
    }

    @Test
    @Config(sdk = [26, 34])
    fun `a bar on older phones`() {
        native.runs.show(run)
        val extras = assertNotNull(shown).extras
        assertEquals(4 to 1, extras.getInt(Notification.EXTRA_PROGRESS_MAX) to extras.getInt(Notification.EXTRA_PROGRESS))
    }

    @Test
    fun `many steps are shown once a second, a question at once`() {
        native.runs.show(run.copy(step = "1"))
        native.runs.show(run.copy(step = "2"))
        native.runs.show(run.copy(step = "3"))
        assertEquals("1", step)
        pass(Duration.ofMillis(1100))
        assertEquals("3", step)
        native.runs.show(run.copy(step = "?", phase = RunPhase.NEEDS_YOU))
        assertEquals("?", step)
    }

    @Test
    fun `it is known whether the user is asked something`() {
        val button = NoticeButton("b", "Stop", isDestructive = false, needsUnlock = false, opensApp = false)
        fun isAsked() = OpenQuestions.areShown(application)
        native.runs.show(run.copy(buttons = listOf(button)))
        assertFalse(isAsked())
        native.runs.show(run.copy(buttons = listOf(button), phase = RunPhase.NEEDS_YOU))
        assertTrue(isAsked())
        // Also right after the process died.
        newProcess()
        assertTrue(isAsked())
        native.runs.end(run.copy(phase = RunPhase.DONE), 0)
        assertFalse(isAsked())
    }

    @Test
    fun `the end replaces what still waited`() {
        native.runs.show(run)
        native.runs.show(run.copy(step = "late"))
        native.runs.end(run.copy(step = "Done", phase = RunPhase.DONE), 30)
        pass(Duration.ofSeconds(2))
        assertEquals("Done", step)
        assertEquals(30_000, shown?.timeoutAfter)
        assertTrue(shown!!.flags and Notification.FLAG_ONGOING_EVENT == 0)
        native.runs.end(run, 0)
        assertNull(shown)
    }

    @Test
    fun `what the user swiped away does not come back`() {
        native.runs.show(run)
        shown!!.deleteIntent.send()
        settle()
        manager.cancelAll()
        assertEquals(listOf(RunHidden("r")), listen(native.noticeEvents.events).heard)
        assertFalse(native.runs.show(run.copy(step = "next")))
        native.runs.end(run.copy(phase = RunPhase.DONE), 30)
        assertNull(shown)
        // That was no reason to start Dart.
        assertEquals(0, startedEngines)
    }

    @Test
    fun `a new process removes what the old one showed`() {
        native.runs.show(run)
        newProcess()
        native.runs.clear()
        assertNull(shown)
    }
}
