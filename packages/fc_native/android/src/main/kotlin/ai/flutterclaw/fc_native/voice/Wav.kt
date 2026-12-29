package ai.flutterclaw.fc_native.voice

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Sound of 16 bits for each sample, as speech engines write it. */
internal class Wav(val rate: Int, val channels: Int, val samples: ByteBuffer) {
    /** The same sound with the next higher rate that Opus knows, or itself when it has one. */
    fun forOpus(): Wav {
        val wanted = OPUS_RATES.firstOrNull { it >= rate } ?: OPUS_RATES.last()
        if (wanted == rate) return this
        val from = samples.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val frames = from.remaining() / (2 * channels)
        val length = (frames.toLong() * wanted / rate).toInt()
        val into = ByteBuffer.allocate(length * 2 * channels).order(ByteOrder.LITTLE_ENDIAN)
        for (frame in 0 until length) {
            // A line between the two samples around the place is enough for a voice.
            val at = frame.toDouble() * rate / wanted
            val before = at.toInt()
            val after = minOf(before + 1, frames - 1)
            for (channel in 0 until channels) {
                val left = from.getShort(2 * (before * channels + channel)).toInt()
                val right = from.getShort(2 * (after * channels + channel)).toInt()
                into.putShort((left + (right - left) * (at - before)).toInt().toShort())
            }
        }
        into.flip()
        return Wav(wanted, channels, into)
    }

    companion object {
        private const val PCM = 1
        private val OPUS_RATES = listOf(8_000, 12_000, 16_000, 24_000, 48_000)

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
