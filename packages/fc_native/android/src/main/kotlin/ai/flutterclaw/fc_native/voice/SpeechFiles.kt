package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.SpeechFileHostApi
import ai.flutterclaw.fc_native.VoiceFault
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.os.Build
import java.io.File
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** An engine that can also write what it says into a file. */
internal interface WritingVoice : VoiceMachine {
    /** Writes [text] as WAV into [file], and tells about [name] what [say] tells. */
    fun write(text: String, name: String, speed: Float, file: File): Boolean
}

/**
 * Writes what is said into a sound file. Each file has an engine of its own: the one that reads
 * aloud may be reading at this moment, and every stop there would end the file too.
 */
internal class SpeechFiles(
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val encode: (File, File) -> Unit = ::encodeAac,
    /** Null where the system writes no Opus. */
    private val encodeOpus: ((File, File) -> Unit)? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ::encodeOpus else null,
    private val open: suspend (VoiceMachine.Listener) -> VoiceMachine?,
) : SpeechFileHostApi {
    override suspend fun write(
        text: String,
        path: String,
        voiceId: String?,
        language: String,
        speed: Double,
        opus: Boolean,
    ) = reporting {
        val encode = if (opus) {
            encodeOpus ?: throw Failures.unsupported("Android writes Opus from version 10 on")
        } else {
            encode
        }
        val written = Written()
        val engine = open(written) ?: throw Failures.unsupported("This phone has no voice that answers")
        val wav = File("$path.wav")
        try {
            val voice = engine as? WritingVoice ?: throw Failures.unsupported("The voice writes no files")
            val isChosen = withContext(worker) { voice.choose(voiceId, language) }
            if (isChosen != true) throw Failures.unsupported("There is no voice for $language")
            if (text.length > voice.longest) throw Failures.failed("The text is too long for one file")
            if (!voice.write(text, NAME, speed.toFloat(), wav)) throw Failures.failed("The voice did not take the text")
            // An engine that dies says nothing.
            if (withTimeoutOrNull(PATIENCE) { written.done.await() } != true) {
                throw Failures.failed("The voice did not write the file")
            }
            withContext(worker) { encode(wav, File(path)) }
        } finally {
            wav.delete()
            engine.close()
        }
    }

    /** Called on a thread of the engine. */
    private class Written : VoiceMachine.Listener {
        val done = CompletableDeferred<Boolean>()

        override fun onStarted(name: String) = Unit

        override fun onReached(name: String, from: Int, to: Int) = Unit

        override fun onEnded(name: String) {
            done.complete(true)
        }

        override fun onFailed(name: String, fault: VoiceFault) {
            done.complete(false)
        }
    }

    private companion object {
        const val NAME = "file"
        val PATIENCE = 2.minutes
    }
}
