package ai.flutterclaw.fc_native.core

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings

/**
 * The way to a switch in the settings of the system that lets [component] work. Main thread only.
 *
 * Where [RestrictedSettings] hold, the switch is grey. The menu of the page of the app has the way
 * out, but only for a user who has touched the switch in vain. So the two pages take turns, and
 * whoever comes back without success gets to the other one.
 */
class AccessSwitch(
    private val context: Context,
    private val component: ComponentName,
    private val isLocked: () -> Boolean = { RestrictedSettings.areLocked(context) },
) {
    /** Null until this process has opened one of them. */
    private var isAppNext: Boolean? = null

    /** Whether the manifest has it at all. */
    val exists by lazy {
        try {
            context.packageManager.getServiceInfo(component, PackageManager.MATCH_DISABLED_COMPONENTS)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    /** Where the user has to go next. [list] is the page with the switch. */
    fun next(list: Intent): Intent {
        val packages = context.packageManager
        // It is enabled from the start. That it was said here as well tells the next process that
        // the user has seen the page with the switch.
        val wasThere = packages.getComponentEnabledSetting(component) == ENABLED
        packages.setComponentEnabledSetting(component, ENABLED, PackageManager.DONT_KILL_APP)
        if (!isLocked()) return list
        val isApp = isAppNext ?: wasThere
        isAppNext = !isApp
        if (!isApp) return list
        return Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        )
    }

    private companion object {
        const val ENABLED = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
    }
}
