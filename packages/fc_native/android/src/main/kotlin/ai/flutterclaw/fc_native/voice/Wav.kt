package ai.flutterclaw.fc_native.voice

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Sound of 16 bits for each sample, as speech engines write it. */
internal class Wav(val rate: Int, val channels: Int, val samples: ByteBuffer) {
    companion object {
        private const val PCM = 1

        /** Null when [bytes] are not such a file, or hold no sound. */
        fun of(bytes: ByteArray): Wav? {
            val all = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            if (bytes.size < 12 || name(bytes, 0) != "RIFF" || name(bytes, 8) != "WAVE") return null
            var at = 12
            var rate = 0
            var channels = 0
            while (at + 8 <= bytes.size) {
                val name = name(bytes, at)
                val size = all.getInt(at + 4)
                val start = at + 8
                val rest = bytes.size - start
                if (name == "data") {
                    // An engine that did not come back to write the size leaves a wrong one.
                    val length = if (size <= 0 || size > rest) rest else size
                    val whole = if (channels == 0) 0 else length - length % (2 * channels)
                    if (rate <= 0 || whole == 0) return null
                    return Wav(rate, channels, ByteBuffer.wrap(bytes, start, whole).slice())
                }
                if (size < 0 || size > rest) return null
                if (name == "fmt ") {
                    if (size < 16 || all.getShort(start).toInt() != PCM) return null
                    if (all.getShort(start + 14).toInt() != 16) return null
                    channels = all.getShort(start + 2).toInt()
                    rate = all.getInt(start + 4)
                    if (channels !in 1..2) return null
                }
                // Parts begin at even places.
                at = start + size + (size and 1)
            }
            return null
        }

        private fun name(bytes: ByteArray, at: Int) = String(bytes, at, 4, Charsets.US_ASCII)
    }
}
