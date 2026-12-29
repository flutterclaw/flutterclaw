package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenDirection
import ai.flutterclaw.fc_native.ScreenFinger
import ai.flutterclaw.fc_native.ScreenKey
import ai.flutterclaw.fc_native.ScreenScroll
import android.accessibilityservice.AccessibilityService
import android.graphics.Point
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * One action in an app the user allowed. Whatever touches or types checks first what is there now:
 * something can have come between, such as the question for a permission.
 */
internal class Operation(
    private val service: ScreenService,
    private val guarded: ProtectedApps,
    private val reader: ScreenReader,
    private val supervision: Supervision,
    private val screen: Point,
    private val allowed: Set<String>,
) {
    private val hands = Hands(service, ::checkTurn)

    suspend fun tap(id: Long, isLong: Boolean, expected: String) {
        inFront(expected)
        val node = known(id)
        val middle = Hands.middle(ScreenReader.boundsOf(node))
        onMain { TouchMark.show(service, middle) }
        if (hands.click(node, isLong)) return
        val at = ScreenFinger(
            middle.x.toLong(), middle.y.toLong(), middle.x.toLong(), middle.y.toLong(), 0, 0,
            if (isLong) LONG_TAP_MILLIS else TAP_MILLIS,
        )
        touch(listOf(at), expected)
    }

    suspend fun touch(fingers: List<ScreenFinger>, expected: String) {
        val points = fingers.flatMap { listOf(it.from, it.to) }
        if (points.isEmpty() || points.any { it.x !in 0 until screen.x || it.y !in 0 until screen.y }) {
            throw NativeError("failed", "The point is not on the screen")
        }
        // A finger that has come down beside the bar can move over it.
        val isFree = onMain { supervision.makeRoomFor(fingers.map { it.from }) }
        fingers.forEach { checkTarget(it.from) }
        // What is carried is let go in the window under it.
        fingers.filter { it.holdMillis > 0 }.forEach { checkTarget(it.to) }
        inFront(expected)
        if (!isFree) throw NativeError("failed", "The bar of this app lies there")
        if (fingers.all { it.from == it.to }) onMain { TouchMark.show(service, fingers.first().from) }
        if (supervision.duringOwnTouch { hands.touch(fingers) }) return
        // Only a finger of the user interrupts ours.
        onMain { supervision.pause(ProtectedApps.appOf(expected)) }
        throw paused()
    }

    /** The point that is touched decides which app is asked for its protection. */
    private fun checkTarget(at: Point) {
        val target = service.otherWindows().firstOrNull { it.bounds().contains(at.x, at.y) }
            ?: throw NativeError("failed", "There is nothing at this point")
        val root = target.root ?: throw NativeError("failed", "The app does not say what is there")
        val name = guarded.nameToTouch(root)
        if (target.type != AccessibilityWindowInfo.TYPE_INPUT_METHOD) return checkAllowed(name)
        // The keys of the keyboard are another way to fill in a password.
        if (selectedField()?.let(ScreenReader::isPassword) == true) throw forbidden()
    }

    /** With [isSecret] the user has allowed [text] for this field, also when it hides what is in it. */
    suspend fun write(id: Long, text: String, isAdded: Boolean, isSecret: Boolean, expected: String): Boolean {
        inFront(expected)
        val field = known(id)
        val typist = Typist(service, ::checkTurn)
        if (!isSecret) {
            if (ScreenReader.isPassword(field)) throw forbidden()
            return typist.write(field, text, isAdded)
        }
        typist.writeHidden(field, text)
        return true
    }

    fun scroll(id: Long?, direction: ScreenDirection, expected: String): ScreenScroll {
        val root = inFront(expected)
        return hands.scroll(id?.let(::known) ?: root, direction, isWhole = id == null)
    }

    fun press(key: ScreenKey, expected: String?) {
        when (key) {
            // These lead out of an app that is not for agents as well, so nobody is stuck in one.
            ScreenKey.BACK -> hands.press(AccessibilityService.GLOBAL_ACTION_BACK)
            ScreenKey.HOME -> hands.press(AccessibilityService.GLOBAL_ACTION_HOME)
            ScreenKey.RECENTS -> hands.press(AccessibilityService.GLOBAL_ACTION_RECENTS)
            ScreenKey.NOTIFICATIONS -> hands.press(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS)
            ScreenKey.QUICK_SETTINGS -> hands.press(AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS)
            // As long as the keyboard is open, back only closes it.
            ScreenKey.HIDE_KEYBOARD ->
                if (service.isKeyboardOpen()) hands.press(AccessibilityService.GLOBAL_ACTION_BACK)
            ScreenKey.ENTER -> hands.enter(field(expected))
            ScreenKey.DELETE -> type(KeyEvent.KEYCODE_DEL, expected)
            ScreenKey.TAB -> type(KeyEvent.KEYCODE_TAB, expected)
            ScreenKey.UP -> type(KeyEvent.KEYCODE_DPAD_UP, expected)
            ScreenKey.DOWN -> type(KeyEvent.KEYCODE_DPAD_DOWN, expected)
            ScreenKey.LEFT -> type(KeyEvent.KEYCODE_DPAD_LEFT, expected)
            ScreenKey.RIGHT -> type(KeyEvent.KEYCODE_DPAD_RIGHT, expected)
        }
    }

    private fun type(code: Int, expected: String?) {
        if (ScreenReader.isPassword(field(expected))) throw forbidden()
        Typist(service, ::checkTurn).press(code)
    }

    private fun field(expected: String?): AccessibilityNodeInfo {
        inFront(expected)
        return selectedField() ?: throw NativeError("failed", "No field is selected")
    }

    private fun selectedField() = service.activeWindow().root?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)

    private fun known(id: Long): AccessibilityNodeInfo {
        service.refreshCopies()
        val windows = service.reachableWindows().mapNotNull { it.root }.filter { guarded.nameOrNull(it) in allowed }
        val (node, root) = reader.element(id, windows)
        // On a divided screen this need not be the window in front.
        checkAllowed(guarded.nameToTouch(root))
        // A window can hold a part of another app.
        val app = node.packageName?.toString()
        if (app != root.packageName?.toString()) checkAllowed(app.orEmpty().also(guarded::check))
        return node
    }

    private fun checkAllowed(name: String) {
        if (name !in allowed) throw NativeError("notFound", "Another app is there")
    }

    /** The page in front, when it is still that of the app the agent has looked at. */
    private fun inFront(expected: String?): AccessibilityNodeInfo {
        val root = service.activeWindow().content()
        val name = guarded.nameToTouch(root)
        if (name != expected) throw NativeError("notFound", "Another app is in front now")
        checkAllowed(name)
        return root
    }

    private fun checkTurn() {
        if (!supervision.isAgentsTurn) throw paused()
    }

    private fun forbidden() = NativeError("protected", "Agents cannot fill in passwords")

    private suspend fun <T> onMain(action: suspend () -> T) = withContext(Dispatchers.Main.immediate) { action() }

    private companion object {
        const val TAP_MILLIS = 60L
        const val LONG_TAP_MILLIS = 700L
    }
}

internal fun paused() = NativeError("paused", "The user has the phone")
