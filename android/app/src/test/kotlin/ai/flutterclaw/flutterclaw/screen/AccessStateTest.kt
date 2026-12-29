package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenAccess
import ai.flutterclaw.fc_native.ScreenAccessChanged
import ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService
import android.content.ComponentName
import android.content.pm.PackageManager
import android.provider.Settings
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertSame
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildService

/** Which of the two names of the service a phone uses, by what its settings hold. */
class AccessStateTest : ScreenTest() {
    private val ofVersion1 = "ai.flutterclaw.flutterclaw/ai.flutterclaw.flutterclaw.FlutterClawAccessibilityService"
    private val ofVersion2 = "ai.flutterclaw.flutterclaw/.screen.ScreenService"
    private val first = ComponentName(application, FlutterClawAccessibilityService::class.java)
    private val later = ComponentName(application, ScreenService::class.java)
    private val packages get() = application.packageManager

    private fun switchOn(vararg names: String) = Settings.Secure.putString(
        application.contentResolver,
        Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        names.joinToString(":"),
    )

    private fun set(service: ComponentName, state: Int) =
        packages.setComponentEnabledSetting(service, state, PackageManager.DONT_KILL_APP)

    private fun isGone(service: ComponentName) =
        packages.getComponentEnabledSetting(service) == PackageManager.COMPONENT_ENABLED_STATE_DISABLED

    /** The process of an installation whose settings are as the test says. */
    private fun state(): AccessState {
        listOf(first, later).forEach { set(it, PackageManager.COMPONENT_ENABLED_STATE_DEFAULT) }
        return AccessState(application)
    }

    @Test
    fun `the switch of version 1 is still on`() {
        switchOn("com.other/.Reader", ofVersion1)
        assertEquals(ScreenAccess.ON, state().current())
        assertFalse(isGone(first))
        assertTrue(isGone(later))
    }

    @Test
    fun `the switch of 2 0 0 is still on`() {
        switchOn(ofVersion2)
        assertEquals(ScreenAccess.ON, state().current())
        assertTrue(isGone(first))
        assertFalse(isGone(later))
    }

    @Test
    fun `with both only the first one is used`() {
        switchOn(ofVersion2, ofVersion1)
        assertEquals(ScreenAccess.ON, state().current())
        assertTrue(isGone(later))
    }

    @Test
    fun `the settings list one, and always the same`() {
        switchOn()
        assertEquals(ScreenAccess.OFF, state().current())
        assertTrue(isGone(later))
        // An entry that is left from before does not bring a service back that is not listed.
        switchOn(ofVersion2)
        assertEquals(ScreenAccess.OFF, AccessState(application).current())

        assertEquals(ScreenAccess.ON, state().current())
        // The user switches it off, and the entry stays where they know it.
        switchOn("com.other/.Reader")
        assertEquals("com.other/.Reader", Settings.Secure.getString(
            application.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ))
        assertEquals(ScreenAccess.OFF, AccessState(application).current())
        assertTrue(isGone(first))
        assertFalse(isGone(later))
    }

    @Test
    fun `the other one never takes part, also when the system has bound both`() {
        val other = buildService(ScreenService::class.java).create().get()
        events.clear()
        control.connected(other)
        settle()
        assertEquals(emptyList(), events)
        showBar()
        assertSame(service, overApps.service)
        control.disconnected(other)
        assertEquals("Opens the mail", line())
        assertEquals(emptyList(), events.filterIsInstance<ScreenAccessChanged>())
    }
}
