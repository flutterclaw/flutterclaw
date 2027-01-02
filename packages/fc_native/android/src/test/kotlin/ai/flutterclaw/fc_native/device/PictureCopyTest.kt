package ai.flutterclaw.fc_native.device

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import java.io.File
import java.nio.ByteBuffer
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What a model gets in place of a large picture, by both ways to read one. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [27, 36])
class PictureCopyTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val photos = Photos(RuntimeEnvironment.getApplication())
    private lateinit var file: File

    @Before
    fun makeFile() {
        file = folder.newFile()
    }

    private fun write(width: Int, height: Int, color: Int, format: Bitmap.CompressFormat) {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(color)
        file.outputStream().use { bitmap.compress(format, 90, it) }
    }

    /** Notes in the JPEG what a phone that is held upright notes: to be turned by 90 degrees. */
    private fun turn() {
        val jpeg = file.readBytes()
        val note = ByteBuffer.allocate(36)
            .putShort(0xffe1.toShort()).putShort(34)
            .put("Exif\u0000\u0000MM\u0000*".toByteArray()).putInt(8)
            .putShort(1).putShort(0x0112).putShort(3).putInt(1).putInt(6 shl 16)
            .putInt(0)
        file.writeBytes(jpeg.copyOfRange(0, 2) + note.array() + jpeg.copyOfRange(2, jpeg.size))
    }

    private fun copy(maxSize: Int): Bitmap {
        val jpeg = assertNotNull(photos.copy(file.path, maxSize, 85))
        assertEquals(listOf(0xff, 0xd8), jpeg.take(2).map { it.toInt() and 0xff })
        return BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
    }

    @Test
    fun `a photo is made smaller and stands upright`() {
        write(300, 200, Color.RED, Bitmap.CompressFormat.JPEG)
        turn()
        assertEquals(100 to 150, copy(150).run { width to height })
        assertEquals(200 to 300, copy(2048).run { width to height })
    }

    @Test
    fun `what is transparent turns white`() {
        write(20, 20, Color.TRANSPARENT, Bitmap.CompressFormat.PNG)
        assertEquals(Color.WHITE, copy(2048).getPixel(5, 5))
    }

    @Test
    fun `what is no picture is refused`() {
        file.writeBytes(byteArrayOf(1, 2, 3))
        assertNull(photos.copy(file.path, 2048, 85))
        assertNull(photos.copy(file.path + "x", 2048, 85))
    }
}
