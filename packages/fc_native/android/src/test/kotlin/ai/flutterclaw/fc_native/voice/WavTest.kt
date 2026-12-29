package ai.flutterclaw.fc_native.voice

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import org.junit.Test

class WavTest {
    private fun number(value: Int, bytes: Int = 4): ByteArray =
        ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(value).array().copyOf(bytes)

    private fun part(name: String, content: ByteArray, size: Int = content.size) =
        name.toByteArray() + number(size) + content + ByteArray(content.size and 1)

    private fun format(rate: Int = 22050, channels: Int = 1, kind: Int = 1, bits: Int = 16) = part(
        "fmt ",
        number(kind, 2) + number(channels, 2) + number(rate) + number(rate * channels * 2) +
            number(channels * 2, 2) + number(bits, 2),
    )

    private fun file(vararg parts: ByteArray): ByteArray {
        val body = ByteArrayOutputStream().apply { parts.forEach(::write) }.toByteArray()
        return "RIFF".toByteArray() + number(body.size + 4) + "WAVE".toByteArray() + body
    }

    @Test
    fun `the sound behind whatever else the engine wrote`() {
        val wav = assertNotNull(Wav.of(file(part("LIST", byteArrayOf(1, 2, 3)), format(), part("data", byteArrayOf(1, 2, 3, 4)))))
        assertEquals(22050, wav.rate)
        assertEquals(1, wav.channels)
        assertEquals(4, wav.samples.remaining())
        assertEquals(1, wav.samples.get(0).toInt())
    }

    @Test
    fun `a size that was never written means the rest, in whole samples`() {
        for (size in listOf(0, -1, 1000)) {
            val wav = assertNotNull(Wav.of(file(format(channels = 2), part("data", ByteArray(10), size))))
            assertEquals(8, wav.samples.remaining())
        }
    }

    @Test
    fun `what is no sound of 16 bits is refused`() {
        val data = part("data", ByteArray(4))
        assertNull(Wav.of(ByteArray(3)))
        assertNull(Wav.of(file(format(kind = 3), data)))
        assertNull(Wav.of(file(format(bits = 8), data)))
        assertNull(Wav.of(file(format(channels = 6), data)))
        assertNull(Wav.of(file(data)))
        assertNull(Wav.of(file(format(), part("data", ByteArray(1)))))
    }
}
