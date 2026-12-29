package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.PostedAccess
import ai.flutterclaw.fc_native.posted.PostedListener
import android.app.AppOpsManager
import android.content.ComponentName
import android.content.pm.PackageInstaller
import android.provider.Settings
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

/** Only apps of the system may read this operation, as on a real phone. */
@Implements(AppOpsManager::class)
class SecretiveOperations {
    @Implementation
    fun unsafeCheckOpRawNoThrow(operation: String, uid: Int, packageName: String): Int {
        if (operation == "android:access_restricted_settings") throw SecurityException("verifyIncomingOp")
        return AppOpsManager.MODE_ALLOWED
    }
}

@Config(sdk = [36], shadows = [SecretiveOperations::class])
class RestrictedSettingsTest : PhoneTest() {
    private val component = ComponentName(application, PostedListener::class.java)

    private fun installedFrom(source: Int) = shadowOf(application.packageManager)
        .setInstallSourceInfo(application.packageName, null, null, null, null, null, source)

    private fun switch(isOn: Boolean) = Settings.Secure.putString(
        application.contentResolver,
        "enabled_notification_listeners",
        if (isOn) component.flattenToString() else "",
    )

    @Test
    fun `the state of a switch is known although the system keeps the lock secret`() {
        shadowOf(application.packageManager).addServiceIfNotPresent(component)
        assertEquals(PostedAccess.OFF, native.posted.access())
        native.posted.openAccessSettings()
        assertEquals(
            Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS,
            shadow.nextStartedActivity.action,
        )
    }

    @Test
    fun `an app from a file is locked and one from a store is not`() {
        installedFrom(PackageInstaller.PACKAGE_SOURCE_STORE)
        assertFalse(RestrictedSettings.areLocked(application))
        installedFrom(PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE)
        assertTrue(RestrictedSettings.areLocked(application))
        installedFrom(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
        assertTrue(RestrictedSettings.areLocked(application))
    }

    @Test
    @Config(sdk = [31])
    fun `before Android 13 nothing is locked`() {
        assertFalse(RestrictedSettings.areLocked(application))
    }

    @Test
    fun `whoever has switched one on finds none locked later`() {
        shadowOf(application.packageManager).addServiceIfNotPresent(component)
        installedFrom(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
        switch(isOn = false)
        assertEquals(PostedAccess.RESTRICTED, native.posted.access())
        switch(isOn = true)
        assertEquals(PostedAccess.ON, native.posted.access())
        switch(isOn = false)
        assertEquals(PostedAccess.OFF, native.posted.access())
    }
}
