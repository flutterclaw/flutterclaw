package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenControlEnded
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.fc_native.ScreenQuestion
import ai.flutterclaw.fc_native.ScreenQuestionAnswered
import ai.flutterclaw.fc_native.ScreenQuestionButton
import ai.flutterclaw.fc_native.ScreenReply
import ai.flutterclaw.flutterclaw.R
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import org.junit.Test
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Whose turn it is on the screen: that of the agent, or that of the user. */
@OptIn(ExperimentalCoroutinesApi::class)
class ScreenTurnsTest : ScreenTest() {
    private val question = ScreenQuestion(
        id = "q1",
        title = "Send this?",
        text = "To: Vera",
        buttons = listOf(
            ScreenQuestionButton("once", "Allow once", opensApp = false),
            ScreenQuestionButton("open", "Open", opensApp = true),
        ),
    )

    private fun isVisible(id: Int) = bar.findViewById<View>(id).visibility == View.VISIBLE

    private fun answers(): List<Button> {
        val group = bar.findViewById<ViewGroup>(R.id.control_answers)
        return (0 until group.childCount).map { group.getChildAt(it) as Button }
    }

    @Test
    fun `a finger of the user pauses it, and the button goes on`() {
        show(node(text = "Inbox"))
        showBar()
        assertFalse(run { awaitTurn() })
        val swipe = begin { touch(way(50, 300, 50, 200, 300), MAIL) }
        // The echo of our own touch does not count.
        touchOutside()
        assertEquals("Opens the mail", line())
        shadowOf(service).gesturesDispatched.single().let { it.callback().onCancelled(it.description()) }
        settle()
        assertEquals("paused", (swipe.getCompletionExceptionOrNull() as NativeError).code)
        assertEquals("Paused", line())
        assertTrue(isVisible(R.id.control_go_on))

        val turn = begin { awaitTurn() }
        assertEquals("paused", (begin { snapshot(10, false) }.getCompletionExceptionOrNull() as NativeError).code)
        assertFalse(turn.isCompleted)
        press(R.id.control_go_on)
        settle()
        assertTrue(turn.getCompleted())
        assertFalse(run { awaitTurn() })
        assertEquals("Opens the mail", line())
        assertEquals(1, run { snapshot(10, false) }.elements.size)
        assertEquals(emptyList(), events.filterIsInstance<ScreenControlEnded>())
    }

    @Test
    fun `it goes on by itself where the agent was, and nowhere else`() {
        show(node(text = "Inbox"))
        showBar()
        settle(1_000)
        touchOutside()
        settle(Supervision.QUIET_MILLIS - 1_000)
        touchOutside()
        settle(Supervision.QUIET_MILLIS - 1_000)
        assertEquals("Paused", line())
        settle(1_000)
        assertEquals("Opens the mail", line())

        touchOutside()
        show(node("com.other", "Notes"))
        settle(2 * Supervision.QUIET_MILLIS)
        assertEquals("Paused", line())
        press(R.id.control_go_on)
        assertTrue(run { awaitTurn() })
    }

    @Test
    fun `it does not go on in a call that came before the user touched anything`() {
        show(node(text = "Inbox"))
        showBar()
        run { snapshot(10, false) }
        show(node("com.google.android.dialer", "Ana is calling"))
        settle(1_000)
        touchOutside()
        settle(2 * Supervision.QUIET_MILLIS)
        assertEquals("Paused", line())
        // The call is over, and the user goes on in the app of the agent.
        show(node(text = "Inbox"))
        touchOutside()
        settle(Supervision.QUIET_MILLIS)
        assertEquals("Opens the mail", line())
    }

    @Test
    fun `reading along in our own app does not pause it`() {
        show(node(application.packageName, "Chat"))
        showBar()
        settle(1_000)
        touchOutside()
        assertEquals("Opens the mail", line())
    }

    @Test
    fun `whoever waits hears of the end`() {
        show(node(text = "Inbox"))
        showBar()
        settle(1_000)
        touchOutside()
        val turn = begin { awaitTurn() }
        press(R.id.control_stop)
        settle()
        assertEquals("stopped", (turn.getCompletionExceptionOrNull() as NativeError).code)
        assertEquals("stopped", failure { awaitTurn() })
        settle(2 * Supervision.QUIET_MILLIS)
        assertEquals(emptyList(), bars)
    }

    @Test
    fun `it rests while the user is asked somewhere`() {
        show(node(text = "Inbox"))
        showBar()
        settle(1_000)
        control.waitForUser(true)
        assertEquals("Waiting for you", line())
        assertFalse(isVisible(R.id.control_go_on))
        // They go to another app to answer.
        touchOutside()
        assertEquals("paused", failure { press(ScreenKey.BACK, null) })
        control.waitForUser(false)
        assertEquals("Opens the mail", line())
        assertTrue(run { awaitTurn() })
    }

    @Test
    fun `the bar asks, and takes one answer`() {
        show(node(text = "Inbox"))
        showBar()
        run { showQuestion(question) }
        assertTrue(isVisible(R.id.control_question))
        assertEquals("To: Vera", bar.findViewById<TextView>(R.id.control_question_text).text.toString())
        assertEquals(listOf("Allow once", "Open"), answers().map { it.text.toString() })
        assertEquals("paused", failure { snapshot(10, false) })
        assertEquals("paused", failure { screenshot(500, 80, emptyList()) })
        val once = answers().first()
        once.performClick()
        once.performClick()
        settle()
        assertEquals(listOf(ScreenQuestionAnswered("q1", "once", null)), events.filterIsInstance<ScreenQuestionAnswered>())
        assertFalse(isVisible(R.id.control_question))
        assertFalse(run { awaitTurn() })
    }

    @Test
    fun `a button leads to our app for the rest`() {
        shadowOf(application.packageManager).run {
            val main = ComponentName(application, "Main")
            addActivityIfNotPresent(main)
            addIntentFilterForActivity(
                main,
                IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
            )
        }
        showBar()
        run { showQuestion(question) }
        answers().last().performClick()
        settle()
        assertEquals(application.packageName, shadowOf(application).nextStartedActivity.component?.packageName)
        assertEquals("open", events.filterIsInstance<ScreenQuestionAnswered>().single().button)
        assertTrue(run { awaitTurn() })
    }

    @Test
    fun `a finger on its way to something else is no answer`() {
        showBar()
        begin { showQuestion(question) }
        assertTrue(answers().none { it.isEnabled })
        assertTrue(answers().all { it.filterTouchesWhenObscured })
        settle(BarQuestion.PAUSE_MILLIS)
        assertTrue(answers().all { it.isEnabled })
        control.hideQuestion("another")
        assertTrue(isVisible(R.id.control_question))
        control.hideQuestion("q1")
        assertFalse(isVisible(R.id.control_question))
        assertEquals("stopped", run { hideControlBar() }.let { failure { showQuestion(question) } })
    }

    @Test
    fun `the screen stays on as long as the bar is there`() {
        showBar()
        // Nothing else of ours lies above the app meanwhile.
        assertTrue(overApps.isOperated)
        val place = bar.layoutParams as WindowManager.LayoutParams
        assertTrue(place.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON != 0)
        control.hideControlBar()
        assertFalse(overApps.isOperated)
        assertEquals(emptyList(), bars)
    }

    private val field get() = bar.findViewById<EditText>(R.id.control_reply_text)
    private val send get() = bar.findViewById<Button>(R.id.control_reply_send)
    private val hasKeys
        get() = (bar.layoutParams as WindowManager.LayoutParams).flags and
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE == 0

    private fun asked(id: String = "q2", draft: String = "") =
        question.copy(id = id, reply = ScreenReply("reply", "Your answer", "Send", draft))

    @Test
    fun `an answer is written on the bar, which has the keys only for that long`() {
        showBar()
        run { showQuestion(asked()) }
        assertTrue(isVisible(R.id.control_reply))
        assertEquals("Your answer", field.hint.toString())
        assertFalse(send.isEnabled)
        assertFalse(hasKeys)
        field.performClick()
        assertTrue(hasKeys)
        field.setText("  At eight ")
        send.performClick()
        settle()
        assertEquals(
            listOf(ScreenQuestionAnswered("q2", "reply", "At eight")),
            events.filterIsInstance<ScreenQuestionAnswered>(),
        )
        assertFalse(hasKeys)
        assertFalse(isVisible(R.id.control_question))
        // The keyboard may have moved what the agent has seen.
        assertTrue(run { awaitTurn() })
    }

    @Test
    fun `what was written belongs to one question`() {
        showBar()
        run { showQuestion(asked()) }
        field.performClick()
        field.setText("At eight")
        control.hideQuestion("q2")
        assertFalse(hasKeys)
        run { showQuestion(asked("q3")) }
        assertEquals("", field.text.toString())
        run { showQuestion(asked("q3", draft = "At nine")) }
        assertEquals("At nine", field.text.toString())
        run { showQuestion(question) }
        assertFalse(isVisible(R.id.control_reply))
    }

    @Test
    fun `an answer is not sent before the question could be read`() {
        showBar()
        begin { showQuestion(asked(draft = "Yes")) }
        assertFalse(send.isEnabled)
        settle(BarQuestion.PAUSE_MILLIS)
        assertTrue(send.isEnabled)
    }

    @Test
    fun `back ends the writing and leaves the question`() {
        showBar()
        run { showQuestion(asked()) }
        assertFalse(field.back(KeyEvent.ACTION_UP))
        field.performClick()
        // What else could be pressed makes room for the keyboard.
        assertFalse(isVisible(R.id.control_answers))
        assertTrue(field.back(KeyEvent.ACTION_DOWN))
        assertTrue(hasKeys)
        assertTrue(field.back(KeyEvent.ACTION_UP))
        assertFalse(hasKeys)
        assertTrue(isVisible(R.id.control_answers))
        assertTrue(isVisible(R.id.control_question))
        // The next one is for the app below.
        assertFalse(field.back(KeyEvent.ACTION_UP))
        assertEquals("paused", failure { snapshot(10, false) })
    }

    private fun EditText.back(action: Int) =
        dispatchKeyEventPreIme(KeyEvent(action, KeyEvent.KEYCODE_BACK))

    @Test
    fun `the agent goes on when the system knows the app in front again`() {
        val inbox = node(text = "Inbox")
        show(inbox)
        showBar()
        run { snapshot(10, false) }
        run { showQuestion(asked()) }
        field.performClick()
        shadowOf(service).setWindows(listOf(window(inbox, isActive = false)))
        field.setText("At eight")
        send.performClick()
        settle(300)
        assertEquals(1, events.filterIsInstance<ScreenQuestionAnswered>().size)
        val turn = begin { awaitTurn() }
        assertFalse(turn.isCompleted)
        assertEquals("paused", (begin { snapshot(10, false) }.getCompletionExceptionOrNull() as NativeError).code)
        show(inbox)
        settle(100)
        assertTrue(turn.getCompleted())
        assertEquals(1, run { snapshot(10, false) }.elements.size)
    }

    @Test
    @Config(qualifiers = "w400dp-h800dp-port")
    fun `the question fits when the phone is turned`() {
        showBar()
        run { showQuestion(asked()) }
        val text = bar.findViewById<TextView>(R.id.control_question_text)
        val reply = bar.findViewById<LinearLayout>(R.id.control_reply)
        assertEquals(280, text.maxHeight)
        assertEquals(LinearLayout.VERTICAL, reply.orientation)
        RuntimeEnvironment.setQualifiers("w800dp-h400dp-land")
        application.onConfigurationChanged(application.resources.configuration)
        assertEquals(140, text.maxHeight)
        assertEquals(LinearLayout.HORIZONTAL, reply.orientation)
        assertEquals(440, bar.findViewById<View>(R.id.control_question).layoutParams.width)
        field.performClick()
        assertEquals(24, text.maxHeight)
    }
}
