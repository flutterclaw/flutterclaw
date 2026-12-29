package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.core.AccessSwitch
import ai.flutterclaw.fc_native.core.RestrictedSettings
import ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService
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
    /** The one of our two services that this phone uses. The other one is switched off for good. */
    private val component = chooseService()
    private val switch = AccessSwitch(context, component)

    fun current(): ScreenAccess {
        if (!switch.exists) return ScreenAccess.UNSUPPORTED
        if (isOn(component)) {
            RestrictedSettings.rememberOpened(context)
            return ScreenAccess.ON
        }
        return when {
            isBlocked() -> ScreenAccess.BLOCKED
            RestrictedSettings.areLocked(context) -> ScreenAccess.RESTRICTED
            else -> ScreenAccess.OFF
        }
    }

    /** Whether [service] is the one that this phone uses, and not what is left of the other one. */
    fun uses(service: ScreenService) = ComponentName(context, service.javaClass) == component

    /**
     * Android binds every service whose name is on its list, and shows an entry for each. So one of
     * them goes: the one that the user has not switched on, and otherwise the later name.
     *
     * A service that is switched off here vanishes from the settings, and the system lets go of it.
     * It never comes back, because Android 14 does not list one that is enabled while the app is
     * installed. An update is different: the system then reads all services of the app again.
     */
    private fun chooseService(): ComponentName {
        val first = ComponentName(context, FlutterClawAccessibilityService::class.java)
        val later = ComponentName(context, ScreenService::class.java)
        val (used, other) = when {
            isGone(first) -> later to first
            isGone(later) || isOn(first) || !isOn(later) -> first to later
            else -> later to first
        }
        if (!isGone(other)) {
            context.packageManager.setComponentEnabledSetting(other, GONE, PackageManager.DONT_KILL_APP)
        }
        return used
    }

    private fun isGone(service: ComponentName) = context.packageManager.getComponentEnabledSetting(service) == GONE

    /** The list keeps names that no longer exist. */
    private fun isOn(service: ComponentName) = Settings.Secure.getString(
        context.contentResolver,
        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
    ).orEmpty().split(':').any { ComponentName.unflattenFromString(it) == service }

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

    private companion object {
        const val GONE = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
    }
}
