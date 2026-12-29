package ai.flutterclaw.fc_native.engine

import android.app.Activity
import android.os.Build
import android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import android.view.WindowManager.LayoutParams.FLAG_SECURE

/** What Dart asked of the window, also for a window that is created later. */
internal class WindowFlags(private val ui: UiState) : UiState.Listener {
    var keepsAwake = false
        set(value) {
            field = value
            ui.activity?.let(::apply)
        }

    /** A window of the app has its own light, which only counts while it is in front. */
    var isDimmed = false
        set(value) {
            field = value
            ui.activity?.let(::apply)
        }

    var isPrivate = false
        set(value) {
            field = value
            ui.activity?.let(::apply)
        }

    /** Only the list of recent apps shows nothing. Before Android 13 [isPrivate] is the only way. */
    var isOutOfRecents = false
        set(value) {
            field = value
            ui.activity?.let {
                apply(it)
                if (Build.VERSION.SDK_INT >= 33) it.setRecentsScreenshotEnabled(!value)
            }
        }

    override fun onActivity(activity: Activity) {
        apply(activity)
        if (Build.VERSION.SDK_INT >= 33 && isOutOfRecents) activity.setRecentsScreenshotEnabled(false)
    }

    private fun apply(activity: Activity) {
        set(activity, FLAG_KEEP_SCREEN_ON, keepsAwake)
        set(activity, FLAG_SECURE, isPrivate || isOutOfRecents && Build.VERSION.SDK_INT < 33)
        light(activity, if (isDimmed) DIM else BRIGHTNESS_OVERRIDE_NONE)
    }

    private fun light(activity: Activity, brightness: Float) {
        val attributes = activity.window.attributes
        if (attributes.screenBrightness == brightness) return
        attributes.screenBrightness = brightness
        activity.window.attributes = attributes
    }

    private fun set(activity: Activity, flag: Int, isOn: Boolean) {
        if (isOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }

    private companion object {
        /** Dim, and still readable in a dark room. */
        const val DIM = 0.05f
    }
}
