package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.DevicePermission
import android.content.Context
import android.content.pm.PackageManager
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
