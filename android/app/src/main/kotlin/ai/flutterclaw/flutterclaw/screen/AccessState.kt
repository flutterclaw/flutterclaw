package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.core.AccessSwitch
import ai.flutterclaw.fc_native.core.RestrictedSettings
import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Point
import android.os.Build
import android.provider.Settings
import android.security.advancedprotection.AdvancedProtectionManager
import android.view.WindowManager

/** Whether the user, and the system, let us operate other apps. */
internal class AccessState(private val context: Context) {
    private val component = ComponentName(context, ScreenService::class.java)
    private val switch = AccessSwitch(context, component)

    fun current(): ScreenAccess {
        if (!switch.exists) return ScreenAccess.UNSUPPORTED
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        if (enabled.split(':').any { ComponentName.unflattenFromString(it) == component }) {
            RestrictedSettings.rememberOpened(context)
            return ScreenAccess.ON
        }
        return when {
            isBlocked() -> ScreenAccess.BLOCKED
            RestrictedSettings.areLocked(context) -> ScreenAccess.RESTRICTED
            else -> ScreenAccess.OFF
        }
    }

    /** Since Android 17, Advanced Protection allows this only to tools for people who need them. */
    private fun isBlocked(): Boolean {
        if (Build.VERSION.SDK_INT < 37) return false
        return context.getSystemService(AdvancedProtectionManager::class.java)?.isAdvancedProtectionEnabled == true
    }

    fun openSettings() {
        val list = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            // Not documented, but the settings of most phones mark the entry that it names.
            .putExtra(":settings:fragment_args_key", component.flattenToString())
        context.startActivity(switch.next(list).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** The whole screen, in the coordinates of gestures. */
    fun screenSize(service: AccessibilityService): Point {
        val windows = service.getSystemService(WindowManager::class.java)
        if (Build.VERSION.SDK_INT >= 30) {
            val bounds = windows.maximumWindowMetrics.bounds
            return Point(bounds.width(), bounds.height())
        }
        @Suppress("DEPRECATION")
        return Point().also(windows.defaultDisplay::getRealSize)
    }
}
