package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeVoiceQuality
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.VoiceFault
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import java.time.Duration
import java.util.Locale
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowTextToSpeech

@OptIn(ExperimentalCoroutinesApi::class)
class SystemVoiceMachineTest : PhoneTest() {
    private val told = mutableListOf<String>()
    private val listener = object : VoiceMachine.Listener {
        override fun onStarted(name: String) = add("start $name")

        override fun onReached(name: String, from: Int, to: Int) = add("$name $from-$to")

        override fun onEnded(name: String) = add("end $name")

        override fun onFailed(name: String, fault: VoiceFault) = add("$fault $name")

        private fun add(news: String) {
            told += news
        }
    }

    private val engine get() = shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance())

    private fun opening(): Deferred<VoiceMachine?> = CoroutineScope(Dispatchers.Main.immediate)
        .async { SystemVoiceMachine.open(application, listener) }

    private fun open(): VoiceMachine {
        val machine = opening()
        engine.onInitListener.onInit(TextToSpeech.SUCCESS)
        settle()
        return assertNotNull(machine.getCompleted())
    }

    private fun voice(name: String, locale: Locale, quality: Int, isRemote: Boolean = false, vararg features: String) =
        ShadowTextToSpeech.addVoice(
            Voice(name, locale, quality, Voice.LATENCY_NORMAL, isRemote, features.toSet()),
        )

    @Test
    fun `an engine that fails or never answers`() {
        val failing = opening()
        engine.onInitListener.onInit(TextToSpeech.ERROR)
        settle()
        assertNull(failing.getCompleted())
        assertTrue(engine.isShutdown)

        val silent = opening()
        pass(Duration.ofSeconds(11))
        assertNull(silent.getCompleted())
        assertTrue(engine.isShutdown)
    }

    @Test
    fun `the best voice first, and none that is not installed`() {
        voice("b", Locale.US, Voice.QUALITY_NORMAL)
        voice("a", Locale.US, Voice.QUALITY_NORMAL)
        voice("remote", Locale.US, Voice.QUALITY_VERY_HIGH, isRemote = true)
        voice("best", Locale("eng", "USA", "f00"), Voice.QUALITY_VERY_HIGH)
        voice("missing", Locale.US, Voice.QUALITY_VERY_HIGH, false, "notInstalled")
        val voices = assertNotNull(open().voices())
        assertEquals(listOf("best", "remote", "a", "b"), voices.map { it.id })
        assertEquals(listOf(false, true, false, false), voices.map { it.needsNetwork })
        assertEquals(setOf("en-US"), voices.map { it.language }.toSet())
        assertEquals(NativeVoiceQuality.BEST, voices.first().quality)
        assertEquals(NativeVoiceQuality.NORMAL, voices.last().quality)
    }

    @Test
    fun `a voice that is gone gives way to that of the language`() {
        voice("a", Locale.US, Voice.QUALITY_NORMAL)
        ShadowTextToSpeech.addLanguageAvailability(Locale.GERMANY)
        val machine = open()
        assertEquals(true, machine.choose("a", "en-US"))
        assertEquals("a", engine.currentVoice.name)
        assertEquals(true, machine.choose("gone", "de-DE"))
        assertEquals(Locale.GERMANY, engine.currentLanguage)
        assertEquals(false, machine.choose(null, "fi-FI"))
    }

    @Test
    fun `joins the queue, and tells what happens`() {
        val machine = open()
        assertTrue(machine.say("Hello", "x/0", 1.5f))
        assertEquals(TextToSpeech.QUEUE_ADD, engine.queueMode)
        assertEquals(listOf("Hello"), engine.spokenTextList)
        settle()
        told.clear()
        with(engine.utteranceProgressListener) {
            onStart("x/0")
            onRangeStart("x/0", 0, 5, 0)
            onDone("x/0")
            onError("y/0", TextToSpeech.ERROR_NETWORK)
            onError("z/0", TextToSpeech.ERROR_SYNTHESIS)
            onStop("w/0", true)
        }
        assertEquals(listOf("start x/0", "x/0 0-5", "end x/0", "OFFLINE y/0", "FAILED z/0", "FAILED w/0"), told)
        machine.stop()
        assertTrue(engine.isStopped)
        machine.close()
        assertTrue(engine.isShutdown)
    }
}
