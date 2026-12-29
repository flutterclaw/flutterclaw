package ai.flutterclaw.flutterclaw

import ai.flutterclaw.fc_native.ScreenAccess
import android.app.Application
import android.content.ComponentName
import android.content.pm.PackageManager
import android.content.pm.PackageManager.GET_PERMISSIONS
import android.content.pm.PackageManager.MATCH_DISABLED_COMPONENTS
import androidx.test.core.app.ApplicationProvider
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** An ability whose line is missing in the merged manifest is switched off without a word. */
@RunWith(RobolectricTestRunner::class)
class ManifestTest {
    private val application: Application = ApplicationProvider.getApplicationContext()
    private val packages: PackageManager = application.packageManager

    @Test
    fun `has the permission of each ability`() {
        val declared = packages.getPackageInfo(application.packageName, GET_PERMISSIONS).requestedPermissions!!.toSet()
        val needed = listOf(
            "ACCESS_BACKGROUND_LOCATION", "ACCESS_FINE_LOCATION", "CAMERA", "FOREGROUND_SERVICE", "POST_NOTIFICATIONS",
            "QUERY_ALL_PACKAGES", "READ_CALENDAR", "READ_CONTACTS", "READ_MEDIA_IMAGES", "RECEIVE_BOOT_COMPLETED",
            "RECORD_AUDIO", "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS", "SYSTEM_ALERT_WINDOW", "USE_EXACT_ALARM",
            "WAKE_LOCK", "WRITE_CALENDAR", "WRITE_CONTACTS", "health.READ_STEPS",
        ).map { "android.permission.$it" }
        assertEquals(emptyList(), needed - declared)
    }

    @Test
    fun `has the services that the user switches on in the settings`() {
        for ((service, permission) in listOf(
            // Android keeps the switches of version 1 and of 2.0.0 by these names.
            "ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService" to "BIND_ACCESSIBILITY_SERVICE",
            "ai.flutterclaw.flutterclaw.screen.ScreenService" to "BIND_ACCESSIBILITY_SERVICE",
            "ai.flutterclaw.fc_native.posted.PostedListener" to "BIND_NOTIFICATION_LISTENER_SERVICE",
        )) {
            val found = packages.getServiceInfo(ComponentName(application, service), MATCH_DISABLED_COMPONENTS)
            assertEquals("android.permission.$permission", found.permission)
            // One that is enabled later is missing on the page of Android 14.
            assertTrue(found.enabled, service)
        }
    }

    @Test
    fun `gives fc_native the control of other apps`() =
        assertNotEquals(ScreenAccess.UNSUPPORTED, (application as FlutterClawApplication).screen.access())
}
