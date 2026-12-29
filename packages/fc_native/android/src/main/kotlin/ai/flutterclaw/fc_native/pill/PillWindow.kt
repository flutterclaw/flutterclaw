package ai.flutterclaw.fc_native.pill

import ai.flutterclaw.fc_native.PillPhase
import ai.flutterclaw.fc_native.R
import ai.flutterclaw.fc_native.WorkPill
import ai.flutterclaw.fc_native.surfaces.Orb
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.view.ContextThemeWrapper
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
import android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import androidx.core.view.ViewCompat
import kotlin.math.hypot

/**
 * The window of the pill. It takes only the touches on itself, and no key of a keyboard. The user
 * drags it along the edge or to the other one, and swipes it over the edge to get rid of it.
 */
@SuppressLint("ViewConstructor") // No layout has it.
internal class PillWindow(
    context: Context,
    type: Int,
    private var place: PillPlace,
    private val listener: Listener,
) : FrameLayout(ContextThemeWrapper(context, android.R.style.Theme_DeviceDefault_Light)) {
    interface Listener {
        fun tapped()

        fun swept()

        fun moved(place: PillPlace)

        /** The screen, its colors or the size of its letters are other ones. */
        fun outdated()
    }

    private val windows = context.getSystemService(WindowManager::class.java)
    private val margin = resources.getDimensionPixelSize(R.dimen.fc_pill_margin)
    private val touch = ViewConfiguration.get(context)
    private val params = WindowManager.LayoutParams(
        WRAP_CONTENT,
        WRAP_CONTENT,
        type,
        FLAG_NOT_FOCUSABLE or FLAG_NOT_TOUCH_MODAL,
        PixelFormat.TRANSLUCENT,
    ).apply {
        title = "FlutterClaw"
        x = margin
        // It appears and goes without a movement that takes the eye away from the app.
        windowAnimations = 0
    }
    private val screen get() = resources.displayMetrics
    private val look = Configuration(resources.configuration)
    private val moreActions = mutableListOf<Int>()
    private var labels: Pair<String, String>? = null

    private var downX = 0f
    private var downY = 0f
    private var startY = 0
    private var isDragged = false
    private var speeds: VelocityTracker? = null

    init {
        LayoutInflater.from(this.context).inflate(R.layout.fc_pill, this)
        val widest = minOf(resources.getDimensionPixelSize(R.dimen.fc_pill_text), screen.widthPixels * TEXT_PERCENT / 100)
        listOf(R.id.fc_pill_step, R.id.fc_pill_before, R.id.fc_pill_first).forEach {
            findViewById<TextView>(it).maxWidth = widest
        }
        setOnClickListener { listener.tapped() }
        put()
    }

    /** False when the system does not let it. */
    fun open(): Boolean = try {
        windows.addView(this, params)
        true
    } catch (_: WindowManager.BadTokenException) {
        false
    } catch (_: SecurityException) {
        false
    }

    fun close() = try {
        windows.removeViewImmediate(this)
    } catch (_: IllegalArgumentException) {
        // The system took it away together with the service that it belonged to.
    }

    fun show(pill: WorkPill) {
        text(R.id.fc_pill_step, pill.step)
        // Large letters need the room.
        val most = if (resources.configuration.fontScale > LARGE) 1 else 2
        val earlier = pill.earlier.take(most)
        text(R.id.fc_pill_before, earlier.getOrNull(0))
        text(R.id.fc_pill_first, earlier.getOrNull(1))
        findViewById<ImageView>(R.id.fc_pill_orb).apply {
            visibility = if (pill.orbColors.size == 3) View.VISIBLE else View.GONE
            if (pill.orbColors.size == 3) {
                val size = resources.getDimensionPixelSize(R.dimen.fc_pill_orb)
                val ring = pill.attention.toInt().takeIf { pill.phase == PillPhase.NEEDS_YOU }
                setImageBitmap(Orb.draw(size, pill.orbColors.map { it.toInt() }, ring))
            }
        }
        findViewById<ImageView>(R.id.fc_pill_sign).apply {
            val sign = when (pill.phase) {
                PillPhase.DONE -> R.drawable.fc_pill_done
                PillPhase.FAILED -> R.drawable.fc_pill_failed
                PillPhase.WORKING, PillPhase.NEEDS_YOU -> null
            }
            visibility = if (sign == null) View.GONE else View.VISIBLE
            sign?.let(::setImageResource)
        }
        // Its steps are not announced, because the user is busy elsewhere. They hear them when they go there.
        contentDescription = "${pill.agent}: ${pill.step}"
        name(pill.moveLabel, pill.hideLabel)
    }

    private fun text(id: Int, text: String?) = findViewById<TextView>(id).run {
        this.text = text.orEmpty()
        visibility = if (text.isNullOrBlank()) View.GONE else View.VISIBLE
    }

    /** A screen reader cannot drag or swipe it. */
    private fun name(move: String, hide: String) {
        if (labels == move to hide) return
        labels = move to hide
        moreActions.forEach { ViewCompat.removeAccessibilityAction(this, it) }
        moreActions.clear()
        moreActions += ViewCompat.addAccessibilityAction(this, move) { _, _ -> true.also { changeSide() } }
        moreActions += ViewCompat.addAccessibilityAction(this, hide) { _, _ -> true.also { listener.swept() } }
    }

    @SuppressLint("RtlHardcoded") // A side of the screen, and windows do not know the other names.
    private fun put() {
        params.gravity = Gravity.TOP or if (place.isRight) Gravity.RIGHT else Gravity.LEFT
        params.y = (place.height * screen.heightPixels).toInt()
    }

    private fun changeSide() = settle(place.copy(isRight = !place.isRight))

    private fun settle(next: PillPlace) {
        place = next
        params.x = margin
        alpha = 1f
        put()
        update()
        listener.moved(next)
    }

    private fun update() {
        if (isAttachedToWindow) windows.updateViewLayout(this, params)
    }

    // The whole pill is one button. What moves over it is a drag from the first step on.
    override fun onInterceptTouchEvent(event: MotionEvent) = true

    @SuppressLint("ClickableViewAccessibility") // A tap ends in performClick.
    override fun onTouchEvent(event: MotionEvent): Boolean {
        val dx = event.rawX - downX
        val dy = event.rawY - downY
        val outward = if (place.isRight) dx else -dx
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.rawX
                downY = event.rawY
                startY = params.y
                isDragged = false
                speeds = VelocityTracker.obtain()
                follow(event)
            }
            MotionEvent.ACTION_MOVE -> {
                follow(event)
                if (!isDragged && hypot(dx, dy) < touch.scaledTouchSlop) return true
                isDragged = true
                params.y = (startY + dy.toInt()).coerceIn(margin, lowest())
                // The system keeps the window on the screen, so it fades when it is pushed further.
                params.x = margin + (-outward).toInt().coerceAtLeast(0)
                alpha = if (outward > 0 && width > 0) (1 - outward / width).coerceAtLeast(FAINT) else 1f
                update()
            }
            MotionEvent.ACTION_UP -> {
                follow(event)
                if (isDragged) letGo(outward, dy) else performClick()
                release()
            }
            MotionEvent.ACTION_CANCEL -> {
                if (isDragged) settle(place)
                release()
            }
        }
        return true
    }

    private fun lowest() = (screen.heightPixels - height - margin).coerceAtLeast(margin)

    /** The window moves with the finger, so that only the whole screen tells how fast it is. */
    private fun follow(event: MotionEvent) {
        val onScreen = MotionEvent.obtain(event)
        onScreen.setLocation(event.rawX, event.rawY)
        speeds?.addMovement(onScreen)
        onScreen.recycle()
    }

    private fun letGo(outward: Float, vertical: Float) {
        speeds?.computeCurrentVelocity(1_000)
        val speed = (speeds?.xVelocity ?: 0f) * if (place.isRight) 1 else -1
        val fast = touch.scaledMinimumFlingVelocity * FLING_FACTOR
        val end = endOfMove(outward, vertical, speed, fast, width, screen.widthPixels)
        if (end == PillEnd.GOES) return listener.swept()
        settle(
            PillPlace(
                isRight = if (end == PillEnd.CHANGES_SIDE) !place.isRight else place.isRight,
                height = params.y.toFloat() / screen.heightPixels,
            ),
        )
    }

    private fun release() {
        speeds?.recycle()
        speeds = null
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (newConfig.diff(look) and LOOKS != 0) return listener.outdated()
        // Unfolded, the screen is another one with the same look.
        put()
        update()
    }

    private companion object {
        const val LOOKS = ActivityInfo.CONFIG_ORIENTATION or ActivityInfo.CONFIG_UI_MODE or
            ActivityInfo.CONFIG_FONT_SCALE or ActivityInfo.CONFIG_DENSITY or ActivityInfo.CONFIG_LAYOUT_DIRECTION

        const val TEXT_PERCENT = 55
        const val LARGE = 1.3f
        const val FAINT = 0.3f

        /** A finger that lets go is always a little on its way. */
        const val FLING_FACTOR = 6f
    }
}
