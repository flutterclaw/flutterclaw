package ai.flutterclaw.fc_native.engine

import android.app.Activity
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import android.view.WindowManager.LayoutParams.FLAG_SECURE

/** What Dart asked of the window, also for a window that is created later. */
internal class WindowFlags(private val ui: UiState) : UiState.Listener {
    var keepsAwake = false
        set(value) {
            field = value
            ui.activity?.let { apply(it, FLAG_KEEP_SCREEN_ON, value) }
        }

    var isPrivate = false
        set(value) {
            field = value
            ui.activity?.let { apply(it, FLAG_SECURE, value) }
        }

    override fun onActivity(activity: Activity) {
        apply(activity, FLAG_KEEP_SCREEN_ON, keepsAwake)
        apply(activity, FLAG_SECURE, isPrivate)
    }

    private fun apply(activity: Activity, flag: Int, isOn: Boolean) {
        if (isOn) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }
}
