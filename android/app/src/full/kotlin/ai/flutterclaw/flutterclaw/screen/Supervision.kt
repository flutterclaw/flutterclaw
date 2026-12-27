package ai.flutterclaw.flutterclaw.screen

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Point
import android.view.MotionEvent
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * While an agent operates the phone the user sees the bar, and ends it with its button, by
 * touching the screen, or by locking the phone. Main thread only, except [duringOwnTouch].
 */
internal class Supervision(
    private val context: Context,
    private val scope: CoroutineScope,
    private val now: () -> Long,
    private val isOurAppInFront: suspend () -> Boolean,
    private val onEnded: (reason: String) -> Unit,
) {
    private var bar: ControlBar? = null

    /** Until then a touch elsewhere is one of ours. */
    @Volatile
    private var ownTouchesUntil = 0L

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = end("lock")
    }

    /** Whether the user can see the bar. */
    val isOn get() = bar?.isShown == true

    /** Returns when the user can see the bar, or has ended it already. */
    suspend fun start(service: AccessibilityService, agentName: String, step: String, stopLabel: String) {
        stop()
        val next = ControlBar(service, onStop = { end("stop") }, ::touchedElsewhere)
        bar = next
        ContextCompat.registerReceiver(
            context, screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        next.show(agentName, step, stopLabel)
    }

    fun update(step: String) {
        bar?.update(step)
    }

    suspend fun makeRoomFor(vararg points: Point) {
        bar?.makeRoomFor(*points)
    }

    /** The agent is done, or its app cannot go on. */
    fun stop() {
        val shown = bar ?: return
        bar = null
        shown.hide()
        context.unregisterReceiver(screenOff)
    }

    /** The user ended it. */
    fun end(reason: String) {
        if (!isOn) return
        stop()
        onEnded(reason)
    }

    /** Touches during [touch] are not taken for the user. */
    suspend fun <T> duringOwnTouch(touch: suspend () -> T): T {
        ownTouchesUntil = Long.MAX_VALUE
        try {
            return touch()
        } finally {
            ownTouchesUntil = now() + ECHO_MILLIS
        }
    }

    private fun touchedElsewhere(event: MotionEvent) {
        if (now() < ownTouchesUntil || event.flags and FLAG_IS_ACCESSIBILITY_EVENT != 0) return
        scope.launch {
            // Reading along in our own app is not taking over.
            if (!isOurAppInFront()) end("touch")
        }
    }

    private companion object {
        /** The report of our own touch can come a little after it. */
        const val ECHO_MILLIS = 300L

        /** `MotionEvent.FLAG_IS_ACCESSIBILITY_EVENT`, set by newer versions of Android and not public. */
        const val FLAG_IS_ACCESSIBILITY_EVENT = 0x800
    }
}
