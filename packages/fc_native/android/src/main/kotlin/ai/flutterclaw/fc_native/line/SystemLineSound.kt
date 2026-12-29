package ai.flutterclaw.fc_native.line

import ai.flutterclaw.fc_native.core.Failures
import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor

/** The sound of the phone, set up as for a call: the system takes out of what is heard what is played. */
internal class SystemLineSound private constructor(
    private val ear: AudioRecord,
    private val mouth: AudioTrack,
    private val route: CallRoute,
) : LineSound {
    private val echo = if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(ear.audioSessionId) else null
    private val noise = if (NoiseSuppressor.isAvailable()) NoiseSuppressor.create(ear.audioSessionId) else null

    override val waiting get() = mouth.bufferSizeInFrames * BYTES

    private fun begin() {
        // Not every phone does it by itself for this source.
        echo?.enabled = true
        noise?.enabled = true
        ear.startRecording()
        if (ear.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            throw Failures.failed("Something else holds the microphone")
        }
        mouth.play()
    }

    override fun read(buffer: ByteArray): Boolean {
        var filled = 0
        while (filled < buffer.size) {
            val count = ear.read(buffer, filled, buffer.size - filled)
            if (count <= 0) return false
            filled += count
        }
        return true
    }

    /** Less is taken when somebody hushes it meanwhile. */
    override fun write(sound: ByteArray, from: Int, count: Int) = mouth.write(sound, from, count) >= 0

    override fun flush() = quietly {
        mouth.pause()
        mouth.flush()
        mouth.play()
    }

    override fun end() {
        quietly { ear.stop() }
        quietly {
            mouth.pause()
            mouth.flush()
        }
        route.close()
    }

    override fun release() {
        echo?.release()
        noise?.release()
        ear.release()
        mouth.release()
    }

    /** One that broke refuses even to stop. */
    private inline fun quietly(work: () -> Unit) = try {
        work()
    } catch (_: IllegalStateException) {
    }

    companion object {
        private const val HEARD_RATE = 16_000
        private const val SPOKEN_RATE = 24_000
        private const val BYTES = 2

        /** Of what is played. Less stutters on slow phones, more is heard after a hush. */
        private const val WAITING_BYTES = SPOKEN_RATE * BYTES / 5

        /** Android is asked for the permission before. */
        @SuppressLint("MissingPermission")
        fun open(context: Context): LineSound {
            val route = CallRoute(context.getSystemService(AudioManager::class.java))
            var ear: AudioRecord? = null
            var mouth: AudioTrack? = null
            try {
                // First, because the system chooses its echo canceler for the mode.
                route.open()
                ear = ear()
                mouth = mouth()
                if (ear.state != AudioRecord.STATE_INITIALIZED || mouth.state != AudioTrack.STATE_INITIALIZED) {
                    throw Failures.failed("The phone has no sound for a call")
                }
                return SystemLineSound(ear, mouth, route).apply { begin() }
            } catch (error: Exception) {
                ear?.release()
                mouth?.release()
                route.close()
                // How a builder says that the phone cannot do it.
                throw if (error is UnsupportedOperationException) Failures.failed(error.message) else error
            }
        }

        @SuppressLint("MissingPermission")
        private fun ear() = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            HEARD_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            maxOf(
                AudioRecord.getMinBufferSize(
                    HEARD_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                ),
                LinePump.HEARD_BYTES * 8,
            ),
        )

        private fun mouth() = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(SPOKEN_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build(),
            )
            .setBufferSizeInBytes(
                maxOf(
                    AudioTrack.getMinBufferSize(
                        SPOKEN_RATE,
                        AudioFormat.CHANNEL_OUT_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                    ),
                    WAITING_BYTES,
                ),
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
    }
}
