package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenQuestion
import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Point
import android.view.MotionEvent
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * While an agent operates the phone the user sees the bar. They end it with its button or by
 * switching the screen off, and take the phone for a while by touching it: the agent then waits
 * until they press the button for it, or have left the phone alone for a moment in the same app.
 *
 * Main thread only, except [duringOwnTouch], [isOn] and [isAgentsTurn].
 */
internal class Supervision(
    private val context: Context,
    private val scope: CoroutineScope,
    private val now: () -> Long,
    private val appInFront: suspend () -> String?,
    /** The app the agent has opened or looked at last, if any. */
    private val appOfAgent: () -> String?,
    private val onAnswer: (BarAnswer) -> Unit,
    private val onEnded: (reason: String) -> Unit,
) {
    private enum class Turn { AGENT, USER, NOBODY }

    private var bar: ControlBar? = null
    private val turn = MutableStateFlow(Turn.NOBODY)

    /** The user touched the screen, and the agent waits. */
    private var isPaused = false

    /** The user is asked something, here or anywhere else. */
    private var isAsked = false

    /** The bar had the keys, and the system does not say yet which app has them now. */
    private var isGivingBack = false

    /** The answer can be there before the agent hears of it, and the other way round. */
    private val waitsForAnswer get() = isAsked || bar?.asks == true

    /** The user has used the phone since the agent looked at this last. */
    private var wasUsed = false

    /** Where the user has to be for the agent to go on by itself. */
    private var placeToGoOn: String? = null
    private var quiet: Job? = null

    /** Until then a touch elsewhere is one of ours. */
    @Volatile
    private var ownTouchesUntil = 0L

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = end("lock")
    }

    private val listener = object : ControlBar.Listener {
        override fun stopPressed() = end("stop")

        override fun goOnPressed() = goOn()

        override fun answered(answer: BarAnswer) {
            // A keyboard was above the app, which may have made room for it.
            if (answer.opensApp || answer.text != null) wasUsed = true
            refresh()
            onAnswer(answer)
        }

        override fun touchedElsewhere(event: MotionEvent) = this@Supervision.touchedElsewhere(event)

        override fun wroteAnswer() = giveBack()
    }

    /** Whether the user can see the bar. */
    val isOn get() = turn.value != Turn.NOBODY

    val isAgentsTurn get() = turn.value == Turn.AGENT

    /** Returns when the user can see the bar, or has ended it already. */
    suspend fun start(service: AccessibilityService, agentName: String, step: String, labels: ScreenBarLabels) {
        stop()
        val next = ControlBar(service, labels, listener)
        bar = next
        ContextCompat.registerReceiver(
            context, screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        next.show(agentName, step)
        if (bar === next) refresh()
    }

    fun update(step: String) {
        bar?.update(step)
    }

    /** False when the bar still lies on one of [points]. */
    suspend fun makeRoomFor(points: List<Point>): Boolean = bar?.makeRoomFor(points) ?: true

    /** The agent is done, or its app cannot go on. */
    fun stop() {
        val shown = bar ?: return
        bar = null
        quiet?.cancel()
        isPaused = false
        isAsked = false
        wasUsed = false
        isGivingBack = false
        refresh()
        shown.hide()
        context.unregisterReceiver(screenOff)
    }

    /** The user ended it. Whoever waits for the agent's turn hears the reason before its end. */
    private fun end(reason: String) {
        if (bar?.isShown != true) return
        onEnded(reason)
        stop()
    }

    // region Whose turn it is

    /**
     * Waits while the user has the phone. Null when it ended, and otherwise whether they have used
     * it since the last call of this.
     */
    suspend fun awaitAgent(): Boolean? {
        if (turn.first { it != Turn.USER } == Turn.NOBODY) return null
        return wasUsed.also { wasUsed = false }
    }

    /** Does [work] while it is the agent's turn. Null when that ended first. */
    suspend fun <T : Any> untilTheirs(work: suspend () -> T): T? =
        merge<T?>(flow { emit(work()) }, turn.filter { it != Turn.AGENT }.map { null }).first()

    fun waitForUser(isWaiting: Boolean) {
        if (bar?.isShown != true) return
        isAsked = isWaiting
        // Whoever answers gives the phone back with it.
        if (isWaiting) release()
        refresh()
    }

    fun pause(app: String?) {
        if (bar?.isShown != true) return
        wasUsed = true
        // They may go to another app to answer.
        if (waitsForAnswer) return
        if (!isPaused) {
            isPaused = true
            // A call can have come before the first touch, and the agent must not go on there.
            placeToGoOn = appOfAgent() ?: app
            refresh()
        }
        quiet?.cancel()
        quiet = scope.launch {
            delay(QUIET_MILLIS)
            // In another app the agent would disturb, and only the user knows when they are done.
            val current = appInFront()
            if (current != null && current == placeToGoOn) goOn()
        }
    }

    /**
     * For a moment no app is in front, and an agent that looks then would hear that there is
     * nothing to see.
     */
    private fun giveBack() {
        val shown = bar ?: return
        isGivingBack = true
        scope.launch {
            withTimeoutOrNull(GIVE_BACK_MILLIS) {
                while (appInFront() == null) delay(GIVE_BACK_PAUSE_MILLIS)
            }
            if (bar !== shown) return@launch
            isGivingBack = false
            refresh()
        }
    }

    private fun goOn() {
        release()
        refresh()
    }

    private fun release() {
        isPaused = false
        quiet?.cancel()
    }

    private fun refresh() {
        turn.value = when {
            bar?.isShown != true -> Turn.NOBODY
            waitsForAnswer || isPaused || isGivingBack -> Turn.USER
            else -> Turn.AGENT
        }
        bar?.update(
            when {
                waitsForAnswer -> ControlBar.State.ASKING
                isPaused -> ControlBar.State.PAUSED
                else -> ControlBar.State.WORKING
            },
        )
    }

    // endregion
    // region Questions

    fun ask(question: ScreenQuestion) {
        bar?.ask(question)
        release()
        refresh()
    }

    fun hideQuestion(id: String) {
        bar?.hideQuestion(id)
        refresh()
    }

    // endregion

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
        val shown = bar
        scope.launch {
            val app = appInFront()
            if (bar !== shown) return@launch
            // Reading along in our own app is not taking the phone, but an answer there leaves it in front.
            if (app != context.packageName) pause(app) else if (waitsForAnswer) wasUsed = true
        }
    }

    companion object {
        /** The report of our own touch can come a little after it. */
        private const val ECHO_MILLIS = 300L

        /** The system tells of its windows about twice a second. */
        private const val GIVE_BACK_MILLIS = 2_000L
        private const val GIVE_BACK_PAUSE_MILLIS = 50L

        /** `MotionEvent.FLAG_IS_ACCESSIBILITY_EVENT`, set by newer versions of Android and not public. */
        private const val FLAG_IS_ACCESSIBILITY_EVENT = 0x800

        /** So long after their last touch the user is done. */
        const val QUIET_MILLIS = 10_000L
    }
}
