package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.flutterclaw.R
import android.accessibilityservice.AccessibilityService
import android.animation.ValueAnimator
import android.graphics.PixelFormat
import android.graphics.Point
import android.view.ContextThemeWrapper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
import android.view.WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
import android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
import android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
import android.view.WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY

/** Shows for a moment where an agent touched, in a window no larger than the mark. */
internal object TouchMark {
    private const val MILLIS = 350L

    fun show(service: AccessibilityService, at: Point) {
        // The user asked the phone not to move things.
        if (!ValueAnimator.areAnimatorsEnabled()) return
        val windows = service.getSystemService(WindowManager::class.java)
        val side = service.resources.getDimensionPixelSize(R.dimen.touch_mark)
        val mark = View(ContextThemeWrapper(service, R.style.ControlBar)).apply {
            setBackgroundResource(R.drawable.touch_mark)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            scaleX = 0.4f
            scaleY = 0.4f
        }
        val place = WindowManager.LayoutParams(
            side,
            side,
            TYPE_ACCESSIBILITY_OVERLAY,
            FLAG_NOT_FOCUSABLE or FLAG_NOT_TOUCHABLE or FLAG_LAYOUT_IN_SCREEN or FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = at.x - side / 2
            y = at.y - side / 2
        }
        try {
            windows.addView(mark, place)
        } catch (_: WindowManager.BadTokenException) {
            // The service is about to end. The touch itself is done and must not count as failed.
            return
        }
        mark.animate().scaleX(1f).scaleY(1f).alpha(0f).setDuration(MILLIS)
            .withEndAction { windows.removeViewImmediate(mark) }
    }
}
