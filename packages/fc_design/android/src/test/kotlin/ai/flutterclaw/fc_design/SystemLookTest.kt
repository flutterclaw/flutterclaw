package ai.flutterclaw.fc_design

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class SystemLookTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val changes = mutableListOf<Map<String, Any>>()
    private val look = SystemLook(context, changes::add)

    private fun wallpaper() = look.read()["wallpaper"] as Map<*, *>

    @Test
    @Config(sdk = [30])
    fun `before Android 12 there are no colors of the wallpaper`() {
        look.start()
        assertTrue(wallpaper().isEmpty())
        assertEquals(0.0, look.read()["contrast"])
        look.stop()
    }

    @Test
    @Config(sdk = [33])
    fun `Android 12 and 13 have tones and no roles`() {
        look.start()
        val colors = wallpaper()
        // The one that decides in Dart whether there is a scheme at all.
        assertNotNull(colors["accent1_500"])
        assertEquals(24, colors.size)
        look.stop()
    }

    @Test
    @Config(sdk = [35])
    fun `from Android 14 on every role comes light and dark`() {
        look.start()
        val colors = wallpaper()
        assertEquals(24 + 2 * 28, colors.size)
        assertNotNull(colors["on_surface_variant_dark"])
        assertNotNull(colors["surface_container_highest_light"])
        look.stop()
    }

    @Test
    @Config(sdk = [35])
    fun `a change that leaves the colors alone is not reported`() {
        look.start()
        look.read()
        look.onConfigurationChanged(context.resources.configuration)
        assertTrue(changes.isEmpty())
        look.stop()
    }
}
