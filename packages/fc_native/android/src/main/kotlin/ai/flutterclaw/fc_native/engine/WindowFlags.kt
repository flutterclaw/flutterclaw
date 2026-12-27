package ai.flutterclaw.fc_native.engine

import android.app.Activity
import android.os.Build
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import android.view.WindowManager.LayoutParams.FLAG_SECURE

/** What Dart asked of the window, also for a window that is created later. */
internal class WindowFlags(private val ui: UiState) : UiState.Listener {
    var keepsAwake = false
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
    }

    private fun set(activity: Activity, flag: Int, isOn: Boolean) {
        if (isOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }
}
