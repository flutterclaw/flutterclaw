package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.ScreenBarLabels
import ai.flutterclaw.fc_native.ScreenQuestion
import ai.flutterclaw.flutterclaw.R
import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.ComponentCallbacks
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Rect
import android.view.ContextThemeWrapper
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
import android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
import android.view.WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH
import android.view.WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
import android.widget.Button
import android.widget.TextView
import androidx.core.view.doOnPreDraw
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Says above every app who controls the phone, stops it, gives the phone back to the agent, and
 * asks the user. It hears of touches elsewhere, but not where they are.
 *
 * As long as it is there the screen stays on: nobody touches a phone that an agent uses, and
 * without its screen the agent cannot go on.
 */
internal class ControlBar(
    private val service: AccessibilityService,
    private val labels: ScreenBarLabels,
    private val listener: Listener,
) {
    interface Listener {
        fun stopPressed()

        fun goOnPressed()

        fun answered(answer: BarAnswer)

        fun touchedElsewhere(event: MotionEvent)

        /** The app below gets the keys of the keyboard again. */
        fun wroteAnswer()
    }

    /** What the second line says. */
    enum class State { WORKING, PAUSED, ASKING }

    private val windows = service.getSystemService(WindowManager::class.java)
    private var view: View? = null
    private var question: BarQuestion? = null
    private var step = ""
    private var state = State.WORKING
    private val appeared = CompletableDeferred<Boolean>()
    private val place = WindowManager.LayoutParams(
        WRAP_CONTENT,
        WRAP_CONTENT,
        TYPE_ACCESSIBILITY_OVERLAY,
        FLAG_NOT_FOCUSABLE or FLAG_NOT_TOUCH_MODAL or FLAG_WATCH_OUTSIDE_TOUCH or FLAG_KEEP_SCREEN_ON,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        y = service.resources.getDimensionPixelSize(R.dimen.control_bar_margin)
        title = "FlutterClaw"
    }

    /** The user turned the phone or unfolded it, and perhaps the question no longer fits. */
    private val turns = object : ComponentCallbacks {
        override fun onConfigurationChanged(newConfig: Configuration) {
            question?.fit()
        }

        @Deprecated("The system no longer calls it")
        override fun onLowMemory() = Unit
    }

    val isShown get() = view != null

    val asks get() = question?.isShown == true

    /** Returns once the user can see it, or when it was hidden before that. Only for one use. */
    suspend fun show(agentName: String, step: String) {
        val bar = inflate()
        bar.findViewById<TextView>(R.id.control_agent).text = agentName
        bar.findViewById<Button>(R.id.control_stop).apply {
            text = labels.stop
            setOnClickListener { listener.stopPressed() }
        }
        bar.findViewById<Button>(R.id.control_go_on).apply {
            text = labels.goOn
            setOnClickListener { listener.goOnPressed() }
        }
        bar.doOnPreDraw { appeared.complete(true) }
        try {
            windows.addView(bar, place)
        } catch (error: WindowManager.BadTokenException) {
            throw NativeError("failed", error.message ?: "The bar cannot be shown")
        }
        view = bar
        service.registerComponentCallbacks(turns)
        question = BarQuestion(bar, BarReply(bar, ::write), listener::answered)
        update(step)
        if (withTimeoutOrNull(SHOW_MILLIS) { appeared.await() } == null) {
            hide()
            throw NativeError("failed", "The bar did not appear")
        }
    }

    @SuppressLint("ClickableViewAccessibility", "InflateParams") // Only listens; a window has no parent.
    private fun inflate(): View {
        val themed = ContextThemeWrapper(service, R.style.ControlBar)
        val bar = LayoutInflater.from(themed).inflate(R.layout.control_bar, null)
        bar.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_OUTSIDE) listener.touchedElsewhere(event)
            false
        }
        return bar
    }

    fun update(step: String) {
        this.step = step
        render()
    }

    fun update(state: State) {
        this.state = state
        render()
    }

    private fun render() {
        val bar = view ?: return
        val line = when (state) {
            State.WORKING -> step
            State.PAUSED -> labels.paused
            State.ASKING -> labels.asking
        }
        bar.findViewById<TextView>(R.id.control_step).apply {
            text = line
            visibility = if (line.isBlank()) View.GONE else View.VISIBLE
        }
        bar.findViewById<View>(R.id.control_go_on).visibility =
            if (state == State.PAUSED) View.VISIBLE else View.GONE
    }

    fun ask(asked: ScreenQuestion) {
        question?.show(asked)
    }

    fun hideQuestion(id: String) {
        question?.hide(id)
    }

    /**
     * While the user writes, the bar has the keys of the keyboard, which the app below has at any
     * other time. At the top edge no keyboard covers it.
     */
    private fun write(isWriting: Boolean) {
        val bar = view ?: return
        if (isWriting) {
            place.flags = place.flags and FLAG_NOT_FOCUSABLE.inv()
            place.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        } else {
            place.flags = place.flags or FLAG_NOT_FOCUSABLE
        }
        question?.fit()
        windows.updateViewLayout(bar, place)
        if (!isWriting) listener.wroteAnswer()
    }

    private fun liesOn(points: List<Point>): Boolean {
        val bar = view ?: return false
        val corner = IntArray(2).also(bar::getLocationOnScreen)
        val bounds = Rect(corner[0], corner[1], corner[0] + bar.width, corner[1] + bar.height)
        return points.any { bounds.contains(it.x, it.y) }
    }

    /**
     * Moves to the other edge when the agent wants to touch what lies under it. False when it lies
     * on one of [points] there as well.
     */
    suspend fun makeRoomFor(points: List<Point>): Boolean {
        val bar = view ?: return true
        if (!liesOn(points)) return true
        val edge = if (place.gravity and Gravity.BOTTOM == Gravity.BOTTOM) Gravity.TOP else Gravity.BOTTOM
        place.gravity = edge or Gravity.CENTER_HORIZONTAL
        val moved = CompletableDeferred<Unit>()
        bar.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
            override fun onLayoutChange(
                view: View, left: Int, top: Int, right: Int, bottom: Int,
                oldLeft: Int, oldTop: Int, oldRight: Int, oldBottom: Int,
            ) {
                bar.removeOnLayoutChangeListener(this)
                moved.complete(Unit)
            }
        })
        windows.updateViewLayout(bar, place)
        bar.requestLayout()
        // The window follows its layout one or two frames later.
        withTimeoutOrNull(MOVE_MILLIS) { moved.await() }
        delay(SETTLE_MILLIS)
        return !liesOn(points)
    }

    fun hide() {
        view?.let {
            service.unregisterComponentCallbacks(turns)
            windows.removeViewImmediate(it)
        }
        view = null
        question = null
        appeared.complete(false)
    }

    private companion object {
        const val SHOW_MILLIS = 2_000L
        const val MOVE_MILLIS = 500L
        const val SETTLE_MILLIS = 50L
    }
}
