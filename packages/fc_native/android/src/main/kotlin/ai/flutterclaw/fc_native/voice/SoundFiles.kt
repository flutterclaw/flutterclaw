package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.core.Failures
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.File

private const val AAC_BIT_RATE = 64_000
private const val OPUS_BIT_RATE = 32_000
private const val CHUNK = 16 * 1024
private const val WAIT_MICROS = 10_000L

/** Far longer than the encoder of any phone needs for one answer. */
private const val PATIENCE_NANOS = 60_000_000_000L

/** Writes the sound of [wav] to [into] as AAC in MPEG-4, which messengers play as a voice message. */
internal fun encodeAac(wav: File, into: File) {
    val sound = soundOf(wav)
    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sound.rate, sound.channels).apply {
        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        setInteger(MediaFormat.KEY_BIT_RATE, AAC_BIT_RATE)
    }
    encode(sound, format, into, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
}

/** Writes the sound of [wav] to [into] as Opus in Ogg, the only voice message that WhatsApp knows. */
@RequiresApi(Build.VERSION_CODES.Q)
internal fun encodeOpus(wav: File, into: File) {
    val sound = soundOf(wav).forOpus()
    val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sound.rate, sound.channels).apply {
        setInteger(MediaFormat.KEY_BIT_RATE, OPUS_BIT_RATE)
    }
    encode(sound, format, into, MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG)
}

private fun soundOf(wav: File) = Wav.of(wav.readBytes()) ?: throw Failures.failed("The voice wrote no sound")

private fun encode(sound: Wav, format: MediaFormat, into: File, container: Int) {
    format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, CHUNK)
    val codec = MediaCodec.createEncoderByType(format.getString(MediaFormat.KEY_MIME)!!)
    var muxer: MediaMuxer? = null
    try {
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        val file = MediaMuxer(into.path, container).also { muxer = it }
        val frame = 2 * sound.channels
        val total = sound.samples.remaining()
        val info = MediaCodec.BufferInfo()
        var track = -1
        var given = 0
        var isGiven = false
        val deadline = System.nanoTime() + PATIENCE_NANOS
        while (true) {
            if (System.nanoTime() > deadline) throw Failures.failed("The encoder does not answer")
            val free = if (isGiven) -1 else codec.dequeueInputBuffer(WAIT_MICROS)
            if (free >= 0) {
                val buffer = codec.getInputBuffer(free) ?: throw Failures.failed("The encoder has no room")
                buffer.clear()
                val room = minOf(buffer.remaining(), total - given)
                val size = room - room % frame
                sound.samples.limit(given + size).position(given)
                buffer.put(sound.samples)
                val micros = given.toLong() / frame * 1_000_000 / sound.rate
                given += size
                isGiven = given >= total
                codec.queueInputBuffer(free, 0, size, micros, if (isGiven) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
            }
            val ready = codec.dequeueOutputBuffer(info, WAIT_MICROS)
            if (ready == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track = file.addTrack(codec.outputFormat)
                file.start()
            } else if (ready >= 0) {
                val isSound = info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                if (isSound && track >= 0) {
                    codec.getOutputBuffer(ready)?.let { file.writeSampleData(track, it, info) }
                }
                codec.releaseOutputBuffer(ready, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
        file.stop()
    } finally {
        muxer?.release()
        codec.release()
    }
}
