package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.core.RestrictedSettings
import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Point
import android.os.Build
import android.provider.Settings
import android.security.advancedprotection.AdvancedProtectionManager
import android.view.WindowManager

/** Whether the user, and the system, let us operate other apps. */
internal class AccessState(private val context: Context) {
    private val component = ComponentName(context, ScreenService::class.java)

    fun current(): ScreenAccess {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        return when {
            enabled.split(':').any { ComponentName.unflattenFromString(it) == component } -> ScreenAccess.ON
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
        // The page lists only services that are enabled. Whoever never comes here has none.
        context.packageManager.setComponentEnabledSetting(
            component,
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        context.startActivity(
            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                // Not documented, but the settings of most phones mark the entry that it names.
                .putExtra(":settings:fragment_args_key", component.flattenToString()),
        )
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
