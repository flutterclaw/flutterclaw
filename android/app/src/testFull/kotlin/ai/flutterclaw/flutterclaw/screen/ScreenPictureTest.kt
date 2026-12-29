package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenMark
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import androidx.core.graphics.createBitmap
import kotlin.test.assertEquals
import kotlin.test.assertFalse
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
        val jpeg = ScreenPicture.encode(screen, listOf(Rect(0, 0, 400, 200)), maxSide = 200, quality = 90).shot.jpeg
        val picture: Bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        assertEquals(100 to 200, picture.width to picture.height)
        assertTrue(Color.luminance(picture.getPixel(50, 20)) < 0.05f)
        assertTrue(Color.luminance(picture.getPixel(50, 150)) > 0.9f)
    }

    @Test
    fun `the numbers of the list stand on the picture, each for itself`() {
        fun screen() = createBitmap(400, 800).apply { eraseColor(Color.WHITE) }
        val marks = listOf(ScreenMark(7, 100, 400, 300, 500), ScreenMark(8, 100, 400, 200, 500))
        val plain = ScreenPicture.encode(screen(), emptyList(), maxSide = 800, quality = 90)
        val marked = ScreenPicture.encode(screen(), emptyList(), 800, 90, marks, plain.look).shot
        val picture = BitmapFactory.decodeByteArray(marked.jpeg, 0, marked.jpeg.size)
        assertTrue(Color.luminance(picture.getPixel(250, 400)) < 0.7f)
        assertTrue(marked.isSame, "The marks are no change of the screen")

        val boxes = List(6) { RectF(100f, 400f, 160f, 440f) }
        val labels = Marks.place(boxes, List(6) { 25f }, 20f, RectF(0f, 0f, 400f, 800f))
        for ((index, label) in labels.withIndex()) {
            assertTrue(labels.drop(index + 1).none { RectF.intersects(it, label) })
        }
    }

    @Test
    fun `it knows a picture that looks like the last one`() {
        fun screen(top: Int, left: Int = 100) = createBitmap(400, 800).apply {
            eraseColor(Color.WHITE)
            Canvas(this).drawRect(Rect(left, top, left + 24, top + 24), Paint())
        }
        fun look(screen: Bitmap, before: IntArray? = null) =
            ScreenPicture.encode(screen, emptyList(), 800, 80, emptyList(), before)
        val first = look(screen(400))
        assertFalse(first.shot.isSame)
        assertTrue(look(screen(400), first.look).shot.isSame)
        assertFalse(look(screen(400, left = 140), first.look).shot.isSame)
        // The clock is at the top.
        assertTrue(look(screen(4), look(screen(4, left = 300)).look).shot.isSame)
    }

    @Test
    fun `what is left of a window beside another one`() {
        val screen = Rect(0, 0, 100, 200)
        assertEquals(listOf(screen), screen.without(Rect(0, 200, 100, 300)))
        assertEquals(listOf(Rect(0, 100, 100, 200)), screen.without(Rect(0, 0, 100, 100)))
        val ring = screen.without(Rect(20, 50, 80, 150))
        assertEquals(100 * 200 - 60 * 100, ring.sumOf { it.width() * it.height() })
        assertEquals(emptyList(), screen.without(Rect(-5, -5, 500, 500)))
    }
}
