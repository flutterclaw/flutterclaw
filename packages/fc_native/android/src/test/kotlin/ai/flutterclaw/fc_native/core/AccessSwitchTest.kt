package ai.flutterclaw.fc_native.core

import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.posted.PostedListener
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import kotlin.test.assertEquals
import org.junit.Test

class AccessSwitchTest : PhoneTest() {
    private val component = ComponentName(application, PostedListener::class.java)
    private val list = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
    private var isLocked = true

    private fun switch() = AccessSwitch(application, component) { isLocked }

    private val state get() = application.packageManager.getComponentEnabledSetting(component)

    @Test
    fun `the page has the switch before anybody gets there`() {
        isLocked = false
        val switch = switch()
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT, state)
        repeat(3) { assertEquals(list.action, switch.next(list).action) }
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, state)
    }

    @Test
    fun `a locked switch is touched first and unlocked on the page of the app`() {
        val switch = switch()
        assertEquals(list.action, switch.next(list).action)
        assertEquals(PackageManager.COMPONENT_ENABLED_STATE_ENABLED, state)
        val page = switch.next(list)
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, page.action)
        assertEquals("package:${application.packageName}", page.dataString)
        // Whoever did not touch the switch finds no way out there, and comes back.
        assertEquals(list.action, switch.next(list).action)

        // The system may have ended the app meanwhile.
        assertEquals(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, switch().next(list).action)
        isLocked = false
        assertEquals(list.action, switch().next(list).action)
    }
}
