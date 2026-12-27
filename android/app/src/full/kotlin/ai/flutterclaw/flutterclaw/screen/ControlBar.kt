package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.flutterclaw.R
import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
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
 * Says above every app who controls the phone, and stops it. It hears of touches elsewhere, but
 * not where they are.
 */
internal class ControlBar(
    private val service: AccessibilityService,
    private val onStop: () -> Unit,
    private val onTouchElsewhere: (MotionEvent) -> Unit,
) {
    private val windows = service.getSystemService(WindowManager::class.java)
    private var view: View? = null
    private val appeared = CompletableDeferred<Boolean>()
    private val place = WindowManager.LayoutParams(
        WRAP_CONTENT,
        WRAP_CONTENT,
        TYPE_ACCESSIBILITY_OVERLAY,
        FLAG_NOT_FOCUSABLE or FLAG_NOT_TOUCH_MODAL or FLAG_WATCH_OUTSIDE_TOUCH,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        y = service.resources.getDimensionPixelSize(R.dimen.control_bar_margin)
        title = "FlutterClaw"
    }

    val isShown get() = view != null

    /** Returns once the user can see it, or when it was hidden before that. Only for one use. */
    suspend fun show(agentName: String, step: String, stopLabel: String) {
        val bar = inflate()
        bar.findViewById<TextView>(R.id.control_agent).text = agentName
        bar.findViewById<Button>(R.id.control_stop).apply {
            text = stopLabel
            setOnClickListener { onStop() }
        }
        bar.doOnPreDraw { appeared.complete(true) }
        try {
            windows.addView(bar, place)
        } catch (error: WindowManager.BadTokenException) {
            throw NativeError("failed", error.message ?: "The bar cannot be shown")
        }
        view = bar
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
            if (event.actionMasked == MotionEvent.ACTION_OUTSIDE) onTouchElsewhere(event)
            false
        }
        return bar
    }

    fun update(step: String) {
        val text = view?.findViewById<TextView>(R.id.control_step) ?: return
        text.text = step
        text.visibility = if (step.isBlank()) View.GONE else View.VISIBLE
    }

    /** Moves to the other edge when the agent wants to touch what lies under it. */
    suspend fun makeRoomFor(vararg points: Point) {
        val bar = view ?: return
        val corner = IntArray(2).also(bar::getLocationOnScreen)
        val bounds = Rect(corner[0], corner[1], corner[0] + bar.width, corner[1] + bar.height)
        if (points.none { bounds.contains(it.x, it.y) }) return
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
    }

    fun hide() {
        view?.let(windows::removeViewImmediate)
        view = null
        appeared.complete(false)
    }

    private companion object {
        const val SHOW_MILLIS = 2_000L
        const val MOVE_MILLIS = 500L
        const val SETTLE_MILLIS = 50L
    }
}
