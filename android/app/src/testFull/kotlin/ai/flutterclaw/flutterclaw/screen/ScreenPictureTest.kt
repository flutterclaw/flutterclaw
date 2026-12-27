package ai.flutterclaw.flutterclaw.screen

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Rect
import androidx.core.graphics.createBitmap
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenPictureTest {
    @Test
    fun `passwords are painted over and the size is limited`() {
        val screen = createBitmap(400, 800).apply { eraseColor(Color.WHITE) }
        val jpeg = ScreenPicture.encode(screen, listOf(Rect(0, 0, 400, 200)), maxSide = 200, quality = 90)
        val picture: Bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        assertEquals(100 to 200, picture.width to picture.height)
        assertTrue(Color.luminance(picture.getPixel(50, 20)) < 0.05f)
        assertTrue(Color.luminance(picture.getPixel(50, 150)) > 0.9f)
    }
}
