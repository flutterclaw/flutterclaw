package ai.flutterclaw.flutterclaw

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.view.ContextThemeWrapper
import androidx.core.graphics.createBitmap
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The library for the launch screen has a square of 288 for the icon and shows a circle of 192. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(application = Application::class)
class LaunchScreenTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    @Test
    @Config(sdk = [28, 30])
    fun `an old phone cuts nothing off the icon`() {
        val picture = draw()
        assertEquals(0, Color.alpha(picture.getPixel(144, 44)))
        assertEquals(0, Color.alpha(picture.getPixel(244, 144)))
        assertEquals(255, Color.alpha(picture.getPixel(144, 144)))
    }

    @Test
    @Config(sdk = [31, 36])
    fun `a new phone gets the whole icon`() =
        assertEquals(255, Color.alpha(draw().getPixel(144, 20)))

    private fun draw(): Bitmap {
        val values = ContextThemeWrapper(context, R.style.LaunchTheme)
            .obtainStyledAttributes(intArrayOf(androidx.core.splashscreen.R.attr.windowSplashScreenAnimatedIcon))
        val icon = assertNotNull(values.getDrawable(0))
        values.recycle()
        icon.setBounds(0, 0, 288, 288)
        return createBitmap(288, 288).also { icon.draw(Canvas(it)) }
    }
}
