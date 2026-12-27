package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.DevicePermission
import android.app.AppOpsManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import androidx.core.content.ContextCompat
import androidx.core.content.edit

/** What this build may ask for, and what the user answered. */
internal class Permissions(private val context: Context, private val settings: Settings) {
    /** The two flavors declare different permissions, and one that is not declared is never granted. */
    private val declared: Set<String> by lazy {
        val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        info.requestedPermissions.orEmpty().toSet()
    }

    fun isDeclared(permission: String) = permission in declared

    fun isGranted(permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    /** Android does not tell whether it ever asked, so we remember it. */
    fun wasAsked(permission: String) = settings.preferences.getBoolean(ASKED + permission, false)

    fun rememberAsked(permission: String) = settings.preferences.edit { putBoolean(ASKED + permission, true) }

    /** The answer for the first of [permissions]; the others count as well when they are granted. */
    fun state(vararg permissions: String): DevicePermission = when {
        !isDeclared(permissions.first()) -> DevicePermission.UNSUPPORTED
        permissions.any(::isGranted) -> DevicePermission.GRANTED
        wasAsked(permissions.first()) -> DevicePermission.DENIED
        else -> DevicePermission.NOT_DETERMINED
    }

    private companion object {
        const val ASKED = "asked."
    }
}

/**
 * Android 13 and later lock powerful settings for apps that do not come from a store, until the
 * user chooses "Allow restricted settings" on the page of the app.
 */
object RestrictedSettings {
    // Has a name but no public constant.
    private const val OPERATION = "android:access_restricted_settings"

    fun areLocked(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 33) return false
        val operations = context.getSystemService(AppOpsManager::class.java)
        return try {
            @Suppress("DEPRECATION") // Its successor wants an attribution, which this has none of.
            when (operations.unsafeCheckOpRawNoThrow(OPERATION, Process.myUid(), context.packageName)) {
                AppOpsManager.MODE_ERRORED, AppOpsManager.MODE_IGNORED -> true
                else -> false
            }
        } catch (_: IllegalArgumentException) {
            // This version of Android does not know the operation, so nothing is locked.
            false
        }
    }
}
