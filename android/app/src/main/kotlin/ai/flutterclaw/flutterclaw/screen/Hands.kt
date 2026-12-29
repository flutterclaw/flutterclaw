package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenDirection
import ai.flutterclaw.fc_native.ScreenFinger
import ai.flutterclaw.fc_native.ScreenScroll
import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.accessibilityservice.GestureDescription.StrokeDescription
import android.graphics.Path
import android.graphics.Point
import android.graphics.Rect
import android.os.Build
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Touches the screen for an agent, and says truthfully whether anything came of it. [checkTurn]
 * throws when the user has the phone: an app that hangs can keep us waiting for seconds before a
 * touch, in which they ended it.
 */
internal class Hands(private val service: AccessibilityService, private val checkTurn: () -> Unit) {
    /**
     * Often the text of a button is found, and the button is what lies around it. False when
     * nothing around it takes a click, so that somebody has to touch the place instead.
     */
    fun click(node: AccessibilityNodeInfo, isLong: Boolean): Boolean {
        val target = node.around { if (isLong) it.isLongClickable else it.isClickable } ?: return false
        if (!target.isEnabled) throw NativeError("failed", "The element is switched off")
        checkTurn()
        return target.performAction(
            if (isLong) AccessibilityNodeInfo.ACTION_LONG_CLICK else AccessibilityNodeInfo.ACTION_CLICK,
        )
    }

    /** What the key at the bottom right of the keyboard does. */
    fun enter(node: AccessibilityNodeInfo) {
        if (Build.VERSION.SDK_INT < 30) {
            throw NativeError("failed", "This Android has no Enter for agents. Tap the button on the page")
        }
        checkTurn()
        if (!node.performAction(AccessibilityAction.ACTION_IME_ENTER.id)) {
            throw NativeError("failed", "The field has no such key")
        }
    }

    fun press(action: Int) {
        checkTurn()
        if (!service.performGlobalAction(action)) throw NativeError("failed", "The phone did not take the key")
    }

    /**
     * Asks the list that [node] is in to scroll, or with [isWhole] the largest one in it. That is
     * exact, quick, and knows where the list ends.
     */
    fun scroll(node: AccessibilityNodeInfo, direction: ScreenDirection, isWhole: Boolean): ScreenScroll {
        val ways = WAYS.getValue(direction)
        fun offers(it: AccessibilityNodeInfo, way: Way) =
            it.isScrollable && it.actionList.any { action -> action.id == way.there || action.id == way.back } &&
                !(way.there in STEPS && isSideways(it))
        val lists = when {
            isWhole -> buildList { node.walk { it, _ -> if (it.isScrollable) add(it); true } }
                .sortedByDescending { ScreenReader.boundsOf(it).run { width().toLong() * height() } }
            else -> listOfNotNull(node.around { it.isScrollable })
        }
        for (way in ways) {
            val list = lists.firstOrNull { offers(it, way) } ?: continue
            if (list.actionList.none { it.id == way.there }) return ScreenScroll.AT_END
            checkTurn()
            return if (list.performAction(way.there)) ScreenScroll.MOVED else ScreenScroll.IMPOSSIBLE
        }
        return ScreenScroll.IMPOSSIBLE
    }

    /**
     * Returns when the fingers are up again. False when it was interrupted, which is what happens
     * when the user touches the screen.
     */
    suspend fun touch(fingers: List<ScreenFinger>): Boolean {
        // Later the system itself lets go of everything when the user touches the screen.
        checkTurn()
        val only = fingers.singleOrNull()
        if (only != null && only.holdMillis > 0) return drag(only)
        return dispatch(
            fingers.map { StrokeDescription(pathOf(it.from, it.to), it.startMillis, lasting(it.millis)) },
        )
    }

    /** Picks something up, carries it, and lets it go after it has come to rest. */
    private suspend fun drag(finger: ScreenFinger): Boolean {
        val hold = StrokeDescription(pathOf(finger.from, finger.from), 0, lasting(finger.holdMillis), true)
        if (!dispatch(listOf(hold))) return false
        val move = hold.continueStroke(pathOf(finger.from, finger.to), 0, lasting(finger.millis), true)
        if (!dispatch(listOf(move))) return false
        return dispatch(listOf(move.continueStroke(pathOf(finger.to, finger.to), 0, REST_MILLIS, false)))
    }

    private suspend fun dispatch(strokes: List<StrokeDescription>): Boolean {
        val gesture = GestureDescription.Builder().apply { strokes.forEach(::addStroke) }.build()
        val done = CompletableDeferred<Boolean>()
        val callback = object : AccessibilityService.GestureResultCallback() {
            override fun onCompleted(gesture: GestureDescription?) {
                done.complete(true)
            }

            override fun onCancelled(gesture: GestureDescription?) {
                done.complete(false)
            }
        }
        if (!service.dispatchGesture(gesture, callback, null)) {
            throw NativeError("failed", "The phone does not take touches now")
        }
        val lasts = strokes.maxOf { it.startTime + it.duration }
        return withTimeoutOrNull(lasts + ANSWER_MILLIS) { done.await() }
            ?: throw NativeError("failed", "The phone did not say whether the touch arrived")
    }

    private fun lasting(millis: Long) = millis.coerceIn(1, GestureDescription.getMaxGestureDuration() / 2)

    private fun pathOf(from: Point, to: Point) = Path().apply {
        moveTo(from.x.toFloat(), from.y.toFloat())
        if (to != from) lineTo(to.x.toFloat(), to.y.toFloat())
    }

    /** The two actions of a list that belong together. One is missing at its end. */
    private class Way(val there: Int, val back: Int)

    companion object {
        private const val MOST_PARENTS = 6
        private const val ANSWER_MILLIS = 3_000L
        private const val REST_MILLIS = 300L

        private val UP = AccessibilityAction.ACTION_SCROLL_UP.id
        private val DOWN = AccessibilityAction.ACTION_SCROLL_DOWN.id
        private val LEFT = AccessibilityAction.ACTION_SCROLL_LEFT.id
        private val RIGHT = AccessibilityAction.ACTION_SCROLL_RIGHT.id
        private const val FORWARD = AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
        private const val BACKWARD = AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD

        /** Older lists only know forward, which is down in nearly all of them. */
        private val WAYS = mapOf(
            ScreenDirection.DOWN to listOf(Way(DOWN, UP), Way(FORWARD, BACKWARD)),
            ScreenDirection.UP to listOf(Way(UP, DOWN), Way(BACKWARD, FORWARD)),
            ScreenDirection.LEFT to listOf(Way(LEFT, RIGHT)),
            ScreenDirection.RIGHT to listOf(Way(RIGHT, LEFT)),
        )

        private val STEPS = setOf(FORWARD, BACKWARD)

        /** Forward leads to the next page there, and not down. */
        private fun isSideways(list: AccessibilityNodeInfo) =
            list.className?.contains("Pager") == true || list.actionList.any { it.id == LEFT || it.id == RIGHT }

        fun middle(bounds: Rect) = Point(bounds.centerX(), bounds.centerY())

        /** This or the nearest thing around it that is what is wanted. */
        private fun AccessibilityNodeInfo.around(isWanted: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
            var current: AccessibilityNodeInfo? = this
            repeat(MOST_PARENTS) {
                val it = current ?: return null
                if (isWanted(it)) return it
                current = it.parent
            }
            return null
        }
    }
}

internal val ScreenFinger.from get() = Point(fromX.toInt(), fromY.toInt())
internal val ScreenFinger.to get() = Point(toX.toInt(), toY.toInt())
