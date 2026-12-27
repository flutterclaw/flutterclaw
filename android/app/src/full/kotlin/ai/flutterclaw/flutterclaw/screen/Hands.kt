package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.graphics.Point
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** Touches the screen for an agent, and says truthfully whether anything came of it. */
internal class Hands(private val service: AccessibilityService) {
    /**
     * Often the text of a button is found, and the button is what lies around it. False when
     * nothing around it takes a click, so that somebody has to touch the place instead.
     */
    fun click(node: AccessibilityNodeInfo): Boolean {
        var target: AccessibilityNodeInfo? = node
        repeat(MOST_PARENTS) {
            val current = target ?: return false
            if (current.isClickable) {
                if (!current.isEnabled) throw NativeError("failed", "The element is switched off")
                return current.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
            target = current.parent
        }
        return false
    }

    fun write(node: AccessibilityNodeInfo, text: String) {
        if (!node.isEditable) throw NativeError("failed", "The element does not take text")
        val arguments = Bundle().apply { putCharSequence(ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        if (!node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, arguments)) {
            throw NativeError("failed", "The app did not take the text")
        }
    }

    /** What the key at the bottom right of the keyboard does. */
    fun enter(node: AccessibilityNodeInfo) {
        if (Build.VERSION.SDK_INT < 30) throw NativeError("unsupported", "Needs Android 11")
        if (!node.performAction(ACTION_IME_ENTER.id)) throw NativeError("failed", "The field has no such key")
    }

    fun press(action: Int) {
        if (!service.performGlobalAction(action)) throw NativeError("failed", "The phone did not take the key")
    }

    /**
     * Returns when the finger is up again. False when it was interrupted, which is what happens
     * when the user touches the screen.
     */
    suspend fun touch(from: Point, to: Point, millis: Long): Boolean {
        val duration = millis.coerceIn(1, GestureDescription.getMaxGestureDuration())
        val path = Path().apply {
            moveTo(from.x.toFloat(), from.y.toFloat())
            if (to != from) lineTo(to.x.toFloat(), to.y.toFloat())
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, duration))
            .build()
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
        return withTimeoutOrNull(duration + ANSWER_MILLIS) { done.await() }
            ?: throw NativeError("failed", "The phone did not say whether the touch arrived")
    }

    companion object {
        private const val MOST_PARENTS = 6
        private const val ANSWER_MILLIS = 3_000L

        fun middle(bounds: Rect) = Point(bounds.centerX(), bounds.centerY())
    }
}
