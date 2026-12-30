package ai.flutterclaw.fc_native.line

import ai.flutterclaw.fc_native.core.Failures
import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder

/** The microphone alone, as a recognition of speech wants it. For the system this is no call. */
internal class MicrophoneSound private constructor(private val ear: AudioRecord) : LineSound {
    override val waiting = 0

    override fun read(buffer: ByteArray): Boolean {
        var filled = 0
        while (filled < buffer.size) {
            val count = ear.read(buffer, filled, buffer.size - filled)
            if (count <= 0) return false
            filled += count
        }
        return true
    }

    /** Nobody hears it. */
    override fun write(sound: ByteArray, from: Int, count: Int) = true

    override fun flush() = Unit

    override fun end() = try {
        ear.stop()
    } catch (_: IllegalStateException) {
        // One that broke refuses even to stop.
    }

    override fun release() = ear.release()

    companion object {
        private const val RATE = 16_000

        /** Android is asked for the permission before. */
        @SuppressLint("MissingPermission")
        fun open(): LineSound {
            val least = AudioRecord.getMinBufferSize(
                RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            val ear = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                // A slow phone may be late for a moment.
                maxOf(least, LinePump.HEARD_BYTES * 16),
            )
            if (ear.state == AudioRecord.STATE_INITIALIZED) {
                ear.startRecording()
                if (ear.recordingState == AudioRecord.RECORDSTATE_RECORDING) return MicrophoneSound(ear)
            }
            ear.release()
            throw Failures.failed("Something else holds the microphone")
        }
    }
}
