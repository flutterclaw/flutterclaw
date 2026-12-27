package ai.flutterclaw.fc_native.hearing

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.nio.ByteOrder

/** Reads any kind of sound file that Android can play. */
@RequiresApi(Build.VERSION_CODES.Q)
internal object SoundDecoder {
    private const val WAIT_MICROSECONDS = 10_000L

    /**
     * Writes the sound of [file] to [output] as [SpeechSound] makes it, as fast as somebody reads
     * it. [isWanted] is asked again and again.
     */
    @Throws(IOException::class)
    fun decode(file: File, output: OutputStream, isWanted: () -> Boolean) {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            val track = (0 until extractor.trackCount).firstOrNull { typeOf(extractor, it).startsWith("audio/") }
                ?: throw IOException("There is no sound in this file")
            extractor.selectTrack(track)
            val codec = MediaCodec.createDecoderByType(typeOf(extractor, track))
            try {
                codec.configure(extractor.getTrackFormat(track), null, null, 0)
                codec.start()
                run(extractor, codec, output, isWanted)
            } finally {
                codec.release()
            }
        } catch (error: IllegalStateException) {
            throw IOException("The sound cannot be decoded", error)
        } catch (error: IllegalArgumentException) {
            throw IOException("The sound cannot be decoded", error)
        } finally {
            extractor.release()
        }
    }

    private fun typeOf(extractor: MediaExtractor, track: Int) =
        extractor.getTrackFormat(track).getString(MediaFormat.KEY_MIME).orEmpty()

    private fun run(extractor: MediaExtractor, codec: MediaCodec, output: OutputStream, isWanted: () -> Boolean) {
        val info = MediaCodec.BufferInfo()
        var isFed = false
        var sound: SpeechSound? = null
        while (isWanted()) {
            if (!isFed) isFed = feed(extractor, codec)
            val index = codec.dequeueOutputBuffer(info, WAIT_MICROSECONDS)
            // The format is known at the first piece, and what the file says about it can be wrong.
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) sound = soundOf(codec.outputFormat)
            if (index < 0) continue
            if (info.size > 0) {
                val piece = codec.getOutputBuffer(index)!!.order(ByteOrder.nativeOrder())
                piece.position(info.offset).limit(info.offset + info.size)
                val samples = ShortArray(info.size / Short.SIZE_BYTES)
                piece.asShortBuffer().get(samples)
                val converter = sound ?: soundOf(codec.outputFormat).also { sound = it }
                output.write(converter.convert(samples))
            }
            codec.releaseOutputBuffer(index, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
        }
    }

    /** Returns whether that was the end of the file. */
    private fun feed(extractor: MediaExtractor, codec: MediaCodec): Boolean {
        val index = codec.dequeueInputBuffer(WAIT_MICROSECONDS)
        if (index < 0) return false
        val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
        if (size < 0) {
            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            return true
        }
        codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
        extractor.advance()
        return false
    }

    private fun soundOf(format: MediaFormat): SpeechSound {
        val encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
        if (encoding != AudioFormat.ENCODING_PCM_16BIT) throw IOException("Unexpected samples: $encoding")
        return SpeechSound(
            format.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
            format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
        )
    }
}
