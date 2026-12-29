package ai.flutterclaw.fc_native.apps

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NoScreenControl
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.ScreenAccess
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/** The build that cannot operate apps opens them all the same. */
class OpeningAppsTest : PhoneTest() {
    private var isOnScreen = true
    private val control = NoScreenControl(
        application,
        InstalledApps(application, { isOnScreen }),
        Dispatchers.Unconfined,
    )

    private fun code(action: suspend NoScreenControl.() -> Unit) =
        assertFailsWith<NativeError> { runBlocking { control.action() } }.code

    @Test
    fun `lists and opens apps, and nothing more`() = runBlocking {
        val main = ComponentName("com.trails", "com.trails.Main")
        shadowOf(application.packageManager).run {
            addActivityIfNotPresent(main)
            addIntentFilterForActivity(
                main,
                IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) },
            )
        }
        assertEquals(ScreenAccess.UNSUPPORTED, control.access())
        assertEquals(listOf(false), control.apps().filter { it.packageName == "com.trails" }.map { it.isProtected })
        control.openApp("com.trails")
        assertEquals(main, shadowOf(application).nextStartedActivity.component)
        assertEquals("notFound", code { openApp("com.gone") })
        assertEquals("unsupported", code { snapshot(10, false) })
    }

    @Test
    fun `opens nothing from behind or above the lock`() {
        isOnScreen = false
        assertEquals("notFound", code { openApp("com.gone") })
        assertEquals("background", code { openApp(application.packageName) })
        shadowOf(application.getSystemService(KeyguardManager::class.java)).setKeyguardLocked(true)
        assertEquals("locked", code { openApp(application.packageName) })
        assertNull(shadowOf(application).nextStartedActivity)
    }
}
