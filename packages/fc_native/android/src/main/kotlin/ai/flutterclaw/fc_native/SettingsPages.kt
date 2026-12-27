package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import android.app.admin.DevicePolicyManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** Opens pages of the system settings. */
internal class SettingsPages(private val context: Context) {
    fun open(page: NativeSettingsPage) {
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
        val wanted = when (page) {
            // The local network is one of the permissions listed there.
            NativeSettingsPage.APP, NativeSettingsPage.LOCAL_NETWORK -> details
            NativeSettingsPage.NOTIFICATIONS -> notifications(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            // The list, not the direct question, which only some kinds of apps may ask.
            NativeSettingsPage.BATTERY -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            NativeSettingsPage.WIFI -> Intent(Settings.ACTION_WIFI_SETTINGS)
            NativeSettingsPage.BLUETOOTH -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
            NativeSettingsPage.LOCATION -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
            NativeSettingsPage.DISPLAY -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
            NativeSettingsPage.SOUND -> Intent(Settings.ACTION_SOUND_SETTINGS)
            NativeSettingsPage.SCREEN_LOCK -> Intent(DevicePolicyManager.ACTION_SET_NEW_PASSWORD)
            NativeSettingsPage.LIVE_UPDATES ->
                if (Build.VERSION.SDK_INT >= 36) {
                    notifications(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
                } else {
                    notifications(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                }
        }
        // Not every manufacturer has every page. That of the app stands in for the ones that
        // concern it, and would only confuse somebody who looks for the others.
        for (intent in if (page in OF_THE_PHONE) listOf(wanted) else listOf(wanted, details)) {
            try {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (_: ActivityNotFoundException) {
                continue
            } catch (_: SecurityException) {
                continue
            }
        }
        throw Failures.unsupported("The settings of this phone have no such page")
    }

    private val app get() = Uri.fromParts("package", context.packageName, null)

    private fun notifications(action: String) =
        Intent(action).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)

    private companion object {
        val OF_THE_PHONE = setOf(
            NativeSettingsPage.WIFI,
            NativeSettingsPage.BLUETOOTH,
            NativeSettingsPage.LOCATION,
            NativeSettingsPage.DISPLAY,
            NativeSettingsPage.SOUND,
            NativeSettingsPage.SCREEN_LOCK,
        )
    }
}
