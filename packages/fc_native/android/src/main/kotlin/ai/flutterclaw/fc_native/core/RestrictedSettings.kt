package ai.flutterclaw.fc_native.core

import android.content.Context
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.edit

/**
 * Android 13 and later lock powerful settings for apps that do not come from a store, until the
 * user chooses "Allow restricted settings" on the page of the app.
 *
 * The system tells no app whether that has happened: to read the operation behind it throws a
 * `SecurityException`. What decides about the lock is where the app came from, and that we may know.
 */
object RestrictedSettings {
    private const val OPENED = "restricted_settings_opened"

    /** Whether the user probably finds the switch grey. */
    fun areLocked(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 33 || Settings(context).preferences.getBoolean(OPENED, false)) return false
        val source = try {
            context.packageManager.getInstallSourceInfo(context.packageName).packageSource
        } catch (_: PackageManager.NameNotFoundException) {
            return false
        }
        return source == PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE ||
            source == PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE
    }

    /** One of the switches is on, so the way to all of them is open. It stays so until the app is removed. */
    fun rememberOpened(context: Context) {
        val preferences = Settings(context).preferences
        if (!preferences.getBoolean(OPENED, false)) preferences.edit { putBoolean(OPENED, true) }
    }
}
