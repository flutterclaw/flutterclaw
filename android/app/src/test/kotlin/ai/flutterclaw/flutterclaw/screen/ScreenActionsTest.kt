package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenDirection
import ai.flutterclaw.fc_native.ScreenFinger
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.fc_native.ScreenScroll
import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction
import android.view.accessibility.AccessibilityWindowInfo
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/** What an agent sees of several windows, how long it waits, and the ways it touches and types. */
@OptIn(ExperimentalCoroutinesApi::class)
class ScreenActionsTest : ScreenTest() {
    private fun texts() = run { snapshot(50, false) }.elements.mapNotNull { it.text }

    private fun button(text: String?, bounds: Rect = Rect(0, 0, 100, 40), vararg inside: AccessibilityNodeInfo) =
        node(text = text, bounds = bounds, children = inside) { isClickable = true }

    @Test
    fun `a menu is read before the page it lies on, and a page behind a dialog is not`() {
        showBar()
        val page = window(node(text = "Inbox"))
        val menu = window(node(text = "Delete"), Rect(100, 100, 200, 200), isActive = false)
        shadowOf(service).setWindows(listOf(menu, page))
        val both = run { snapshot(50, false) }
        assertEquals(listOf("Delete" to 0L, "Inbox" to 1L), both.elements.map { it.text to it.window })
        assertFalse(both.isDialog)

        val dialog = window(node(text = "Really?"), Rect(50, 100, 270, 300))
        shadowOf(service).setWindows(listOf(dialog, window(node(text = "Inbox"), isActive = false)))
        assertEquals(listOf("Really?"), texts())
        assertTrue(run { snapshot(50, false) }.isDialog)
    }

    @Test
    fun `beside an allowed app nothing of another one is read or touched`() {
        showBar(MAIL)
        val mail = window(node(text = "Inbox"), Rect(0, 0, 320, 230))
        val other = window(node("com.other", "Private"), Rect(0, 240, 320, 470), isActive = false)
        shadowOf(service).setWindows(listOf(mail, other))
        assertEquals(listOf("Inbox"), texts())
        assertEquals("notFound", failure { touch(at(50, 400), MAIL) })
        run { allowApps(listOf(MAIL, "com.other")) }
        assertEquals(listOf("Inbox", "Private"), texts())

        run { allowApps(emptyList()) }
        val nothing = run { snapshot(50, false) }
        assertEquals(MAIL to false, nothing.packageName to nothing.isAllowed)
        assertTrue(nothing.elements.isEmpty())
        assertEquals("notFound", failure { touch(at(50, 200), MAIL) })
    }

    @Test
    fun `the keyboard is closed only when it is open`() {
        showBar(MAIL)
        val keys = window(node("com.keys"), Rect(0, 300, 320, 470), AccessibilityWindowInfo.TYPE_INPUT_METHOD, false)
        shadowOf(service).setWindows(listOf(keys, window(node(text = "Inbox"))))
        assertTrue(run { snapshot(50, false) }.isKeyboardOpen)
        run { press(ScreenKey.HIDE_KEYBOARD, null) }
        assertEquals(listOf(AccessibilityService.GLOBAL_ACTION_BACK), shadowOf(service).globalActionsPerformed)
        // Now it would leave the page.
        show(node(text = "Inbox"))
        run { press(ScreenKey.HIDE_KEYBOARD, null) }
        assertEquals(1, shadowOf(service).globalActionsPerformed.size)
    }

    @Test
    fun `a password takes no text`() {
        showBar(MAIL)
        show(node(text = "x") { isEditable = true; isPassword = true })
        val id = run { snapshot(50, false) }.elements.single().id
        assertEquals("protected", failure { setText(id, "secret", false, false, MAIL) })
        assertEquals("protected", failure { setText(id, "secret", true, false, MAIL) })
    }

    @Test
    fun `a password the user has given is typed without the clipboard`() {
        showBar(MAIL)
        val taken = mutableListOf<Pair<Int, String?>>()
        val field = node(text = null) { isEditable = true; isPassword = true }
        shadowOf(field).setOnPerformActionListener { action, more ->
            taken += action to more?.getCharSequence(ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE)?.toString()
            action == AccessibilityNodeInfo.ACTION_SET_TEXT
        }
        show(field)
        val id = run { snapshot(50, false) }.elements.single().id
        assertTrue(run { setText(id, "example", false, true, MAIL) })
        assertEquals(listOf<Pair<Int, String?>>(AccessibilityNodeInfo.ACTION_SET_TEXT to "example"), taken)
    }

    @Test
    fun `a row that was used again for something else is looked for`() {
        val clicked = mutableListOf<String>()
        fun row(name: String, top: Int) = button(null, Rect(0, top, 320, top + 40), node(text = name)).also {
            shadowOf(it).setOnPerformActionListener { _, _ -> clicked.add(name) }
        }
        showBar()
        val name = node(text = "Vera")
        val vera = button(null, Rect(0, 0, 320, 40), name)
        show(node(children = arrayOf(vera)))
        val id = run { snapshot(50, false) }.elements.first { it.isClickable }.id
        // The list has moved, and Max stands in the row where Vera was.
        name.text = "Max"
        show(node(children = arrayOf(vera, row("Ana", 50), row("Vera", 100))))
        run { tapElement(id, false, MAIL) }
        assertEquals(listOf("Vera"), clicked)
        show(node(children = arrayOf(vera, row("Ana", 50))))
        assertEquals("notFound", failure { tapElement(id, false, MAIL) })
        assertEquals(listOf("Vera"), clicked)
    }

    @Test
    fun `an element knows what is around it`() {
        showBar()
        show(node(children = arrayOf(button(null, Rect(0, 0, 320, 40), node(text = "Vera"), node(text = "Hi")))))
        val elements = run { snapshot(50, false) }.elements
        assertEquals(listOf(null, 0L, 0L), elements.map { it.parent })
    }

    @Test
    fun `it goes on as soon as the app is still`() {
        show(node(text = "Inbox"))
        showBar()
        assertTrue(service.follows)
        val tap = begin { touch(at(50, 300), MAIL) }
        finish()
        assertTrue(tap.isCompleted)
        change()
        val look = begin { snapshot(50, true) }
        settle(150)
        assertFalse(look.isCompleted)
        change()
        settle(150)
        assertFalse(look.isCompleted)
        settle(60)
        assertTrue(look.isCompleted)

        begin { touch(at(50, 300), MAIL) }
        finish()
        val busy = begin { snapshot(50, true) }
        repeat(14) {
            change()
            settle(100)
        }
        assertFalse(busy.isCompleted)
        settle(150)
        assertTrue(busy.isCompleted)
        control.hideControlBar()
        assertFalse(service.follows)
    }

    @Test
    fun `it waits for a change that belongs to the app`() {
        show(node(text = "Inbox"))
        showBar()
        run { snapshot(50, false) }
        val waits = begin { awaitChange(3_000) }
        change(application.packageName)
        change(SYSTEM_UI)
        change(by = "android.widget.ProgressBar")
        settle(1_000)
        assertFalse(waits.isCompleted)
        change()
        settle()
        assertTrue(waits.getCompleted())
        run { snapshot(50, false) }
        assertFalse(run { awaitChange(500) })

        val interrupted = begin { awaitChange(3_000) }
        touchOutside()
        settle()
        assertEquals("paused", (interrupted.getCompletionExceptionOrNull() as NativeError).code)
    }

    @Test
    fun `something is picked up before it is carried`() {
        show(node(text = "Inbox"))
        showBar()
        val drag = begin { touch(way(50, 300, 50, 200, 500, hold = 600), MAIL) }
        finish()
        finish()
        assertFalse(drag.isCompleted)
        finish()
        assertTrue(drag.isCompleted && drag.getCompletionExceptionOrNull() == null)
        val strokes = shadowOf(service).gesturesDispatched.map { it.description().getStroke(0) }
        assertEquals(listOf(true, true, false), strokes.map { it.willContinue() })
        assertEquals(listOf(600L, 500L), strokes.take(2).map { it.duration })
    }

    @Test
    fun `two fingers move at the same time`() {
        show(node(text = "Map"))
        showBar()
        begin {
            touch(listOf(ScreenFinger(150, 300, 50, 300, 0, 0, 400), ScreenFinger(170, 300, 270, 300, 0, 0, 400)), MAIL)
        }
        finish()
        assertEquals(2, shadowOf(service).gesturesDispatched.single().description().strokeCount)
    }

    @Test
    fun `a list says where it ends`() {
        val done = mutableListOf<Int>()
        val list = node(children = arrayOf(node(text = "Row"))) {
            isScrollable = true
            addAction(AccessibilityAction.ACTION_SCROLL_FORWARD)
            addAction(AccessibilityAction.ACTION_SCROLL_DOWN)
        }
        shadowOf(list).setOnPerformActionListener { action, _ -> done.add(action) }
        show(node(children = arrayOf(list)))
        showBar()
        assertEquals(ScreenScroll.MOVED, run { scroll(null, ScreenDirection.DOWN, MAIL) })
        assertEquals(listOf(AccessibilityAction.ACTION_SCROLL_DOWN.id), done)
        assertEquals(ScreenScroll.AT_END, run { scroll(null, ScreenDirection.UP, MAIL) })
        assertEquals(ScreenScroll.IMPOSSIBLE, run { scroll(null, ScreenDirection.LEFT, MAIL) })
        val row = run { snapshot(50, false) }.elements.single { it.text == "Row" }.id
        assertEquals(ScreenScroll.MOVED, run { scroll(row, ScreenDirection.DOWN, MAIL) })
        show(node(text = "Drawing"))
        assertEquals(ScreenScroll.IMPOSSIBLE, run { scroll(null, ScreenDirection.DOWN, MAIL) })
    }

    @Test
    fun `text is written in the way the app takes it, and only once`() {
        val done = mutableListOf<Int>()
        var takes = AccessibilityNodeInfo.ACTION_SET_TEXT
        showBar()
        val field = node(text = "Hi") { isEditable = true; isFocused = true }
        shadowOf(field).setOnPerformActionListener { action, arguments ->
            done += action
            when (action) {
                AccessibilityNodeInfo.ACTION_SET_TEXT -> if (takes == action) {
                    field.text = arguments!!.getCharSequence(ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE)
                }
                takes -> field.text = "pasted"
            }
            true
        }
        // The control would get a copy here, which does not change.
        val typist = Typist(service, control::checkAgentsTurn)
        assertTrue(run { typist.write(field, " Vera", true) })
        assertEquals("Hi Vera", field.text.toString())
        assertEquals(listOf(AccessibilityNodeInfo.ACTION_SET_TEXT), done)

        // This one ignores it without a word, and changes what is pasted.
        takes = AccessibilityNodeInfo.ACTION_PASTE
        assertFalse(run { typist.write(field, "Hello", false) })
        assertEquals("pasted", field.text.toString())
        assertEquals(1, done.count { it == AccessibilityNodeInfo.ACTION_PASTE })
        takes = 0
        assertEquals("failed", failure { typist.write(field, "Nobody", false) })
    }

    @Test
    fun `a link opens in the allowed app and in no other`() {
        showBar(MAIL)
        show(node(text = "Inbox"))
        assertEquals("protected", failure { openLink("com.other", "https://example.com") })
        assertEquals("protected", failure { openLink("com.android.settings", "https://example.com") })
        shadowOf(application.packageManager).run {
            val page = ComponentName(MAIL, "$MAIL.Page")
            addActivityIfNotPresent(page)
            addIntentFilterForActivity(
                page,
                IntentFilter(Intent.ACTION_VIEW).apply {
                    addCategory(Intent.CATEGORY_DEFAULT)
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    addDataScheme("mail")
                },
            )
        }
        run { openLink(MAIL, "mail://message/1") }
        val opened = shadowOf(application).nextStartedActivity
        assertEquals(MAIL to "mail://message/1", opened.`package` to opened.dataString)
        assertTrue(opened.hasCategory(Intent.CATEGORY_BROWSABLE))
    }
}
