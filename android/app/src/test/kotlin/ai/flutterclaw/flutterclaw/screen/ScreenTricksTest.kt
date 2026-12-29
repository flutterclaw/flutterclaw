package ai.flutterclaw.flutterclaw.screen

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What an app or an unlucky moment could make of a touch or a picture that nobody has allowed. */
class ScreenTricksTest : ScreenTest() {
    private val clicked = mutableListOf<String>()

    private fun button(
        name: String,
        top: Int = 0,
        app: String = MAIL,
        vararg inside: String,
    ): AccessibilityNodeInfo {
        val words = inside.map { node(app, it) }.toTypedArray()
        val bounds = Rect(0, top, 320, top + 40)
        return node(app, if (inside.isEmpty()) name else null, bounds, *words) { isClickable = true }.also {
            shadowOf(it).setOnPerformActionListener { _, _ -> clicked.add(name) }
        }
    }

    private fun hidden() = run { control.hidden(service) }

    @Test
    fun `a picture shows only the allowed apps and the thin bars of the system`() {
        showBar(MAIL)
        val whole = Rect(0, 0, 320, 470)
        val mail = window(node(text = "Inbox"), whole)
        fun beside(app: String, bounds: Rect, type: Int) = window(node(app, "123 456"), bounds, type, isActive = false)
        fun black(vararg above: AccessibilityWindowInfo): List<Rect> {
            shadowOf(service).setWindows(above.toList() + mail)
            return hidden()
        }
        assertEquals(emptyList(), black(beside(SYSTEM_UI, Rect(0, 0, 320, 24), AccessibilityWindowInfo.TYPE_SYSTEM)))
        // A message that comes in lies in the same window, and can have a code in it.
        val news = Rect(0, 0, 320, 120)
        assertEquals(listOf(news), black(beside(SYSTEM_UI, news, AccessibilityWindowInfo.TYPE_SYSTEM)))
        // Keyboards offer the last code, and what was copied.
        val keys = Rect(0, 300, 320, 470)
        assertEquals(listOf(keys), black(beside("com.keys", keys, AccessibilityWindowInfo.TYPE_INPUT_METHOD)))
        val bubble = Rect(200, 100, 300, 200)
        assertEquals(listOf(bubble), black(beside("com.other", bubble, AccessibilityWindowInfo.TYPE_SYSTEM)))

        run { allowApps(listOf(MAIL, SYSTEM_UI)) }
        assertEquals(emptyList(), black(beside(SYSTEM_UI, news, AccessibilityWindowInfo.TYPE_SYSTEM)))
    }

    @Test
    fun `a row is known by its name and not by what all rows say`() {
        showBar(MAIL)
        fun row(name: String, top: Int) = button(name, top, inside = arrayOf(name, "mobile", "Call", "Message"))
        show(node(children = arrayOf(row("Ana", 0), row("Eve", 50))))
        val ana = run { snapshot(50, false) }.elements.first { it.isClickable }.id
        show(node(children = arrayOf(row("Bob", 0), row("Eve", 50))))
        assertEquals("notFound", failure { tapElement(ana, false, MAIL) })
        // The one that says the most of it, and not the nearest.
        show(node(children = arrayOf(row("Bob", 0), row("Eve", 50), row("Ana", 100))))
        run { tapElement(ana, false, MAIL) }
        assertEquals(listOf("Ana"), clicked)
    }

    @Test
    fun `the same words in another app are something else`() {
        showBar(MAIL, "com.other")
        show(node(children = arrayOf(button("Send"))))
        val send = run { snapshot(50, false) }.elements.first { it.isClickable }.id
        val mail = window(node(text = "Inbox"), Rect(0, 0, 320, 230))
        val same = button("Send", 250, "com.other")
        val other = window(node("com.other", children = arrayOf(same)), Rect(0, 240, 320, 470))
        shadowOf(service).setWindows(listOf(mail, other))
        assertEquals("notFound", failure { tapElement(send, false, MAIL) })
        assertTrue(clicked.isEmpty())
    }

    @Test
    fun `nothing is pressed on a page that a dialog lies on`() {
        showBar(MAIL)
        val page = window(node(children = arrayOf(button("Delete"))))
        shadowOf(service).setWindows(listOf(page))
        val delete = run { snapshot(50, false) }.elements.first { it.isClickable }.id
        val dialog = window(node(text = "Really?"), Rect(50, 100, 270, 300))
        shadowOf(page).setActive(false)
        shadowOf(service).setWindows(listOf(dialog, page))
        assertEquals("notFound", failure { tapElement(delete, false, MAIL) })
        assertTrue(clicked.isEmpty())
    }

    @Test
    fun `nothing is pressed on a page of the settings beside the app in front`() {
        showBar(MAIL, SETTINGS)
        val title = node(SETTINGS, "Töne") { viewIdResourceName = "$SETTINGS:id/collapsing_toolbar" }
        val settings = window(
            node(SETTINGS, children = arrayOf(title, button("Use service", 260, SETTINGS))),
            Rect(0, 240, 320, 470),
            isActive = false,
        )
        shadowOf(service).setWindows(listOf(window(node(text = "Inbox"), Rect(0, 0, 320, 230)), settings))
        val switch = run { snapshot(50, false) }.elements.first { it.isClickable }.id
        title.text = "Bedienungshilfen"
        // The window of a test gives out a copy of what it was made with.
        val guarded = window(
            node(SETTINGS, children = arrayOf(title, button("Use service", 260, SETTINGS))),
            Rect(0, 240, 320, 470),
            isActive = false,
        )
        shadowOf(service).setWindows(listOf(window(node(text = "Inbox"), Rect(0, 0, 320, 230)), guarded))
        assertTrue(failure { tapElement(switch, false, MAIL) } in setOf("protected", "notFound"))
        assertTrue(clicked.isEmpty())
    }

    @Test
    fun `whoever takes the phone while an app thinks is not written over`() {
        val done = mutableListOf<Int>()
        show(node(text = "Inbox"))
        showBar(MAIL)
        val field = node(text = "Hi") { isEditable = true; isFocused = true }
        shadowOf(field).setOnPerformActionListener { action, _ ->
            done += action
            // The app says yes and does nothing, and the user begins to type.
            touchOutside()
            true
        }
        val typist = Typist(service, control::checkAgentsTurn)
        assertEquals("paused", failure { typist.write(field, "Vera", false) })
        assertEquals(listOf(AccessibilityNodeInfo.ACTION_SET_TEXT), done)
        touchOutside()
        val hands = Hands(service, control::checkAgentsTurn)
        val send = button("Send")
        assertEquals("paused", failure { hands.click(send, false) })
        touchOutside()
        assertEquals("paused", failure { hands.press(1) })
        touchOutside()
        assertEquals("paused", failure { hands.touch(at(50, 300)) })
        assertTrue(clicked.isEmpty())
        assertTrue(shadowOf(service).gesturesDispatched.isEmpty())
        assertTrue(shadowOf(service).globalActionsPerformed.isEmpty())
    }

    @Test
    fun `nothing is carried into an app that is not allowed`() {
        showBar(MAIL)
        val mail = window(node(text = "Inbox"), Rect(0, 0, 320, 230))
        val other = window(node("com.other", "Private"), Rect(0, 240, 320, 470), isActive = false)
        shadowOf(service).setWindows(listOf(mail, other))
        assertEquals("notFound", failure { touch(way(50, 200, 50, 400, 500, hold = 600), MAIL) })
        assertTrue(shadowOf(service).gesturesDispatched.isEmpty())
    }

    @Test
    fun `a link in the app that is open already waits for its page`() {
        showBar(MAIL)
        show(node(text = "Ana"))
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
        val link = begin { openLink(MAIL, "mail://chat/bob") }
        settle(1_000)
        assertFalse(link.isCompleted)
        change()
        settle()
        assertTrue(link.isCompleted)
        // Not every app says that it has changed.
        val silent = begin { openLink(MAIL, "mail://chat/bob") }
        settle(1_600)
        assertTrue(silent.isCompleted)
    }

    @Test
    @Config(sdk = [26])
    fun `the key of the keyboard says what to do instead where Android has none`() {
        val field = node(text = "Hi") { isEditable = true; isFocused = true }
        assertEquals("failed", failure { Hands(service) {}.enter(field) })
    }
}
