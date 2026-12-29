package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSettings

class InstalledAppsTest : PhoneTest() {
    private var isOnScreen = true
    private var isOperating = false
    private val apps = InstalledApps(application, { isOnScreen }, { isOperating }, isProtected = { it == "com.safe" })

    private fun install(name: String, action: String, isSystem: Boolean = false, more: IntentFilter.() -> Unit) {
        val packages = shadowOf(application.packageManager)
        packages.installPackage(
            PackageInfo().apply {
                packageName = name
                applicationInfo = ApplicationInfo().apply {
                    packageName = name
                    flags = if (isSystem) ApplicationInfo.FLAG_SYSTEM else 0
                }
            },
        )
        val main = ComponentName(name, "$name.Main")
        packages.addActivityIfNotPresent(main)
        packages.addIntentFilterForActivity(main, IntentFilter(action).apply(more))
    }

    private fun installWithIcon(name: String, isSystem: Boolean = false) =
        install(name, Intent.ACTION_MAIN, isSystem) { addCategory(Intent.CATEGORY_LAUNCHER) }

    private fun code(action: () -> Unit) = assertFailsWith<NativeError> { action() }.code

    @Test
    fun `lists what the user can open, or everything`() {
        installWithIcon("com.trails")
        installWithIcon("com.safe", isSystem = true)
        install("com.hidden", "com.hidden.ACTION") {}

        val shown = apps.list(isAll = false).associateBy { it.packageName }
        assertFalse("com.hidden" in shown)
        assertFalse(shown.getValue("com.trails").run { isProtected || isSystem })
        assertTrue(shown.getValue("com.safe").run { isProtected && isSystem && hasIcon })

        val all = apps.list(isAll = true).associateBy { it.packageName }
        assertFalse(all.getValue("com.hidden").hasIcon)
        assertTrue(all.getValue("com.trails").hasIcon)
    }

    @Test
    fun `opens an app from the one in front`() {
        installWithIcon("com.trails")
        apps.open(apps.launchOf("com.trails"))
        assertEquals("com.trails", shadowOf(application).nextStartedActivity.component?.packageName)
        assertEquals("notFound", code { apps.launchOf("com.gone") })
    }

    @Test
    fun `opens nothing from behind, unless the user has allowed it`() {
        installWithIcon("com.trails")
        val launch = apps.launchOf("com.trails")
        isOnScreen = false
        assertEquals("background", code { apps.open(launch) })
        assertEquals("background", code { apps.openAddress("https://example.com") })
        assertNull(shadowOf(application).nextStartedActivity)

        isOperating = true
        apps.open(launch)
        assertEquals("com.trails", shadowOf(application).nextStartedActivity.component?.packageName)
        isOperating = false

        ShadowSettings.setCanDrawOverlays(true)
        assertTrue(apps.opensFromAnywhere())
        apps.openAddress("https://example.com")
        assertEquals("https://example.com", shadowOf(application).nextStartedActivity.dataString)
    }

    @Test
    fun `opens nothing while the phone is locked`() {
        ShadowSettings.setCanDrawOverlays(true)
        shadowOf(application.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        assertEquals("locked", code { apps.openAddress("https://example.com") })
        assertNull(shadowOf(application).nextStartedActivity)
    }

    @Test
    fun `says when no app is made for an address`() {
        shadowOf(application).checkActivities(true)
        assertEquals("notFound", code { apps.openAddress("unknown:thing") })
    }
}
