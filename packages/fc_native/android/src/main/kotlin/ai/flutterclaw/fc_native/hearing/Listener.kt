package ai.flutterclaw.fc_native.hearing

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import kotlinx.coroutines.CompletableDeferred

/** One recording that is being recognized. It comes from [sound] and not from the microphone. */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal class Listener(
    context: Context,
    private val sound: ParcelFileDescriptor,
    private val language: String?,
) : RecognitionListener {
    private val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
    private val pieces = mutableListOf<String>()
    private val end = CompletableDeferred<String?>()

    /** Null when the recognition failed. */
    suspend fun listen(): String? {
        recognizer.setRecognitionListener(this)
        recognizer.startListening(intent())
        return end.await()
    }

    fun close() {
        recognizer.destroy()
        sound.close()
    }

    private fun intent() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, sound)
        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, SpeechSound.RATE)
        // Goes on after a pause, until the sound ends.
        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
        .apply { if (language != null) putExtra(RecognizerIntent.EXTRA_LANGUAGE, language) }

    override fun onSegmentResults(segmentResults: Bundle) = add(segmentResults)

    override fun onEndOfSegmentedSession() = finish()

    /** Of a recognition that does not know sessions with several parts. */
    override fun onResults(results: Bundle?) {
        results?.let(::add)
        finish()
    }

    override fun onError(error: Int) {
        when (error) {
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> finish()
            else -> end.complete(null)
        }
    }

    private fun add(results: Bundle) {
        val best = results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim()
        if (!best.isNullOrEmpty()) pieces += best
    }

    private fun finish() {
        end.complete(pieces.joinToString(" "))
    }

    override fun onReadyForSpeech(params: Bundle?) = Unit

    override fun onBeginningOfSpeech() = Unit

    override fun onRmsChanged(rmsdB: Float) = Unit

    override fun onBufferReceived(buffer: ByteArray?) = Unit

    override fun onEndOfSpeech() = Unit

    override fun onPartialResults(partialResults: Bundle?) = Unit

    override fun onEvent(eventType: Int, params: Bundle?) = Unit
}
