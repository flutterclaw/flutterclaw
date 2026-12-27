package ai.flutterclaw.fc_native.hearing

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import org.junit.Test

class SpeechSoundTest {
    private fun samplesOf(bytes: ByteArray): ShortArray {
        val samples = ShortArray(bytes.size / 2)
        ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(samples)
        return samples
    }

    @Test
    fun `mixes channels and leaves the right rate alone`() {
        val sound = SpeechSound(channels = 2, rate = 16000)
        val result = samplesOf(sound.convert(shortArrayOf(100, 300, -100, -300, 32767, 32767)))
        assertContentEquals(shortArrayOf(200, -200, 32767), result)
    }

    @Test
    fun `a second stays a second, however it is cut into pieces`() {
        for (rate in listOf(8000, 11025, 16000, 24000, 44100, 48000)) {
            val sound = SpeechSound(channels = 1, rate = rate)
            var length = 0
            var left = rate
            while (left > 0) {
                val piece = minOf(left, 977)
                length += samplesOf(sound.convert(ShortArray(piece) { 1000 })).also { samples ->
                    assertEquals(emptyList(), samples.filter { it != 1000.toShort() })
                }.size
                left -= piece
            }
            assertEquals(SpeechSound.RATE, length, "from $rate")
        }
    }
}
