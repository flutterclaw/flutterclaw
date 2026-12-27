package ai.flutterclaw.fc_native.lock

import ai.flutterclaw.fc_native.NativeCover
import ai.flutterclaw.fc_native.engine.UiState
import ai.flutterclaw.fc_native.engine.WindowFlags
import android.view.View
import android.view.ViewGroup
import android.view.ViewGroup.LayoutParams.MATCH_PARENT

/**
 * Lies over the window from the moment the app leaves the screen until Dart says what to show. An
 * engine that gets its surface back draws the last picture first, which may be one of the content.
 */
internal class WindowCover(private val ui: UiState, private val flags: WindowFlags) : UiState.Listener {
    private var color: Int? = null
    private var view: View? = null
    private var isDown = false

    fun set(cover: NativeCover?) {
        color = cover?.color?.toInt()
        flags.isOutOfRecents = cover != null
        val color = color
        if (color == null) lift() else view?.setBackgroundColor(color)
    }

    fun reveal() {
        if (ui.isForeground) lift()
    }

    override fun onForeground(isForeground: Boolean) {
        if (color == null) return
        if (!isForeground) isDown = true
        // Again when it comes back, because the activity may be another one.
        if (isDown) lay()
    }

    private fun lay() {
        val activity = ui.activity ?: return
        val color = color ?: return
        val decor = activity.window.decorView as ViewGroup
        if (view?.parent === decor) return
        remove()
        view = View(activity).apply {
            setBackgroundColor(color)
            // Nobody touches what they cannot see.
            isClickable = true
        }.also { decor.addView(it, ViewGroup.LayoutParams(MATCH_PARENT, MATCH_PARENT)) }
    }

    private fun lift() {
        isDown = false
        remove()
    }

    private fun remove() {
        (view?.parent as? ViewGroup)?.removeView(view)
        view = null
    }
}
