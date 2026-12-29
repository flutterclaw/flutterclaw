package ai.flutterclaw.flutterclaw

import android.app.Application
import android.content.Context
import android.graphics.Color
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * A theme of the system that is newer than the phone is no error there: its number belongs to some
 * other style, which then becomes the parent of ours.
 */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [26, 28, 29, 36])
class ThemesTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun `themes are light by day`() = check(isNight = false)

    @Test
    @Config(qualifiers = "night")
    fun `themes are dark at night`() = check(isNight = true)

    private fun check(isNight: Boolean) {
        for (style in listOf(R.style.NormalTheme, R.style.DialogTheme, R.style.ControlBar)) {
            val name = context.resources.getResourceEntryName(style)
            // Without the theme of the app below it, which would hide what is missing.
            val theme = context.resources.newTheme().apply { applyStyle(style, true) }
            val values = theme.obtainStyledAttributes(ATTRIBUTES)
            assertTrue(values.hasValue(0), "$name has no color for text")
            assertEquals(isNight, Color.luminance(values.getColor(0, 0)) > 0.5, "$name has the wrong color for text")
            if (style == R.style.NormalTheme) assertEquals(context.getColor(R.color.window), values.getColor(1, 0))
            if (style != R.style.ControlBar) assertTrue(values.getBoolean(2, false), "$name has a title")
            values.recycle()
        }
    }

    private companion object {
        /** In the order of their numbers, which Android asks for. */
        val ATTRIBUTES = intArrayOf(
            android.R.attr.textColorPrimary,
            android.R.attr.windowBackground,
            android.R.attr.windowNoTitle,
        )
    }
}
