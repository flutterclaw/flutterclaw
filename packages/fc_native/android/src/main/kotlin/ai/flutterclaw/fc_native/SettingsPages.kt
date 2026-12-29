package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import android.annotation.SuppressLint
import android.app.admin.DevicePolicyManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

/** Opens pages of the system settings. */
internal class SettingsPages(private val context: Context, private val mayAskForExemption: Boolean) {
    fun open(page: NativeSettingsPage) {
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
        val wanted = when (page) {
            // The local network is one of the permissions listed there.
            NativeSettingsPage.APP, NativeSettingsPage.LOCAL_NETWORK -> details
            NativeSettingsPage.NOTIFICATIONS -> notifications(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            // The list, where the user can also take the exemption back.
            NativeSettingsPage.BATTERY -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            NativeSettingsPage.WIFI -> Intent(Settings.ACTION_WIFI_SETTINGS)
            NativeSettingsPage.BLUETOOTH -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
            NativeSettingsPage.LOCATION -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
            NativeSettingsPage.DISPLAY -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
            NativeSettingsPage.SOUND -> Intent(Settings.ACTION_SOUND_SETTINGS)
            NativeSettingsPage.ABOVE_OTHERS -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, app)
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
        openFirst(if (page in OF_THE_PHONE) listOf(wanted) else listOf(wanted, details))
    }

    /**
     * Asks directly, for which the manifest has a permission. Phones without that question lead to
     * the switch: that of the app where the system has such a page, or the list of all.
     */
    @SuppressLint("BatteryLife")
    fun askForExemption() = openFirst(
        listOfNotNull(
            Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, app)
                .takeIf { mayAskForExemption && !isExempt },
            Intent(BATTERY_OF_THE_APP, app),
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app),
        ),
    )

    /** Android then answers the question itself, and the user would see nothing. */
    private val isExempt
        get() = context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

    private fun openFirst(intents: List<Intent>) {
        for (intent in intents) {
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
        /** Has no public constant. Android 12 and later know it, and not every manufacturer. */
        const val BATTERY_OF_THE_APP = "android.settings.VIEW_ADVANCED_POWER_USAGE_DETAIL"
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
