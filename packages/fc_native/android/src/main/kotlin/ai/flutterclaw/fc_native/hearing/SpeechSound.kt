package ai.flutterclaw.fc_native.hearing

import java.io.ByteArrayOutputStream

/**
 * Turns decoded sound into what a recognition listens to: one channel, [RATE] samples per second,
 * 16 bits, little endian. Give it the pieces of one recording in their order.
 */
internal class SpeechSound(private val channels: Int, private val rate: Int) {
    init {
        require(channels > 0 && rate > 0) { "No sound: $channels channels, $rate per second" }
    }

    /** Samples of the source that belong to the next sample of the result. */
    private var sum = 0L
    private var count = 0

    /** Grows by [RATE] with each frame of the source, and shrinks by its rate with each result. */
    private var progress = 0

    /** [samples] has whole frames: one sample for each channel. */
    fun convert(samples: ShortArray): ByteArray {
        val length = samples.size.toLong() / channels * Short.SIZE_BYTES * RATE / rate
        val result = ByteArrayOutputStream(length.toInt() + 16)
        for (frame in 0 until samples.size / channels) {
            var mixed = 0
            for (channel in 0 until channels) mixed += samples[frame * channels + channel]
            sum += mixed / channels
            count++
            progress += RATE
            if (progress < rate) continue
            // The mean of what was left out is a filter that is good enough for speech.
            val sample = (sum / count).toInt()
            sum = 0
            count = 0
            while (progress >= rate) {
                progress -= rate
                result.write(sample)
                result.write(sample shr 8)
            }
        }
        return result.toByteArray()
    }

    companion object {
        const val RATE = 16000
    }
}
