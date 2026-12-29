package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeVoice
import ai.flutterclaw.fc_native.NativeVoiceQuality
import ai.flutterclaw.fc_native.VoiceFault
import android.content.Context
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import java.io.File
import java.util.IllformedLocaleException
import java.util.Locale
import java.util.MissingResourceException
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** The engine the user has chosen in the settings of the phone. */
internal class SystemVoiceMachine private constructor(private val tts: TextToSpeech) : WritingVoice {
    private val engine = tts.defaultEngine
    private var known: List<Voice>? = null

    override val isCurrent get() = tts.defaultEngine == engine

    override val longest get() = TextToSpeech.getMaxSpeechInputLength()

    override fun voices(): List<NativeVoice>? = read()?.map {
        NativeVoice(
            id = it.name,
            name = null,
            language = it.locale.short().toLanguageTag(),
            quality = when {
                it.quality >= Voice.QUALITY_VERY_HIGH -> NativeVoiceQuality.BEST
                it.quality >= Voice.QUALITY_HIGH -> NativeVoiceQuality.HIGH
                else -> NativeVoiceQuality.NORMAL
            },
            needsNetwork = it.isNetworkConnectionRequired,
        )
    }

    /** Null is how an engine that is gone answers. */
    private fun read(): List<Voice>? = tts.voices
        ?.filterNot { TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED in it.features.orEmpty() }
        ?.sortedWith(
            compareByDescending(Voice::getQuality)
                .thenBy(Voice::isNetworkConnectionRequired)
                .thenBy(Voice::getName),
        )
        ?.also { known = it }

    override fun choose(voiceId: String?, language: String): Boolean? {
        val voice = voiceId?.let { id -> (known ?: read())?.find { it.name == id } }
        if (voice != null && tts.setVoice(voice) == TextToSpeech.SUCCESS) return true
        if (tts.setLanguage(Locale.forLanguageTag(language)) >= TextToSpeech.LANG_AVAILABLE) return true
        return if (tts.voices == null) null else false
    }

    override fun say(text: String, name: String, speed: Float): Boolean {
        tts.setSpeechRate(speed)
        return tts.speak(text, TextToSpeech.QUEUE_ADD, null, name) == TextToSpeech.SUCCESS
    }

    override fun write(text: String, name: String, speed: Float, file: File): Boolean {
        tts.setSpeechRate(speed)
        return tts.synthesizeToFile(text, null, file, name) == TextToSpeech.SUCCESS
    }

    override fun stop() {
        tts.stop()
    }

    override fun close() = tts.end()

    private class Progress(private val listener: VoiceMachine.Listener) : UtteranceProgressListener() {
        override fun onStart(name: String) = listener.onStarted(name)

        override fun onRangeStart(name: String, start: Int, end: Int, frame: Int) =
            listener.onReached(name, start, end)

        override fun onDone(name: String) = listener.onEnded(name)

        @Deprecated("Android calls the one with a reason", ReplaceWith("onError(name, 0)"))
        override fun onError(name: String) = listener.onFailed(name, VoiceFault.FAILED)

        override fun onError(name: String, reason: Int) = listener.onFailed(
            name,
            when (reason) {
                TextToSpeech.ERROR_NETWORK, TextToSpeech.ERROR_NETWORK_TIMEOUT -> VoiceFault.OFFLINE
                else -> VoiceFault.FAILED
            },
        )

        /** After our own stop nobody waits for it. This is the engine itself, or its update. */
        override fun onStop(name: String, isInterrupted: Boolean) = listener.onFailed(name, VoiceFault.FAILED)
    }

    companion object {
        /** An engine that starts for the first time can need several seconds. */
        private val patience = 10.seconds

        /** Null when the phone has no engine, or one that does not answer. */
        suspend fun open(context: Context, listener: VoiceMachine.Listener): VoiceMachine? {
            val answer = CompletableDeferred<Int>()
            val tts = TextToSpeech(context) { answer.complete(it) }
            var isReady = false
            try {
                isReady = withTimeoutOrNull(patience) { answer.await() } == TextToSpeech.SUCCESS
            } finally {
                if (!isReady) tts.end()
            }
            if (!isReady) return null
            tts.setOnUtteranceProgressListener(Progress(listener))
            // The same as in lib/device/speech/sound_session.dart, which takes the sound for it.
            tts.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            return SystemVoiceMachine(tts)
        }

        private fun TextToSpeech.end() {
            try {
                shutdown()
            } catch (_: IllegalArgumentException) {
                // Android had already let go of an engine that crashed.
            }
        }
    }
}

/** Some engines, such as Samsung's, say `eng_USA_f00` for `en_US`. */
private fun Locale.short(): Locale = try {
    Locale.Builder()
        .setLanguage(shortLanguages[language] ?: language)
        .setScript(script)
        .setRegion(shortRegions[country] ?: country)
        .build()
} catch (_: IllformedLocaleException) {
    this
}

private val shortLanguages by lazy {
    byLongCode(Locale.getISOLanguages()) { Locale.forLanguageTag(it).isO3Language }
}
private val shortRegions by lazy {
    byLongCode(Locale.getISOCountries()) { Locale.Builder().setRegion(it).build().isO3Country }
}

private fun byLongCode(codes: Array<String>, long: (String) -> String): Map<String, String> = buildMap {
    for (code in codes) {
        try {
            put(long(code), code)
        } catch (_: MissingResourceException) {
            continue
        }
    }
}
