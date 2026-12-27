package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeSentence
import ai.flutterclaw.fc_native.NativeVoice
import ai.flutterclaw.fc_native.NativeVoiceQuality
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.VoiceEnded
import ai.flutterclaw.fc_native.VoiceFailed
import ai.flutterclaw.fc_native.VoiceFault
import ai.flutterclaw.fc_native.VoiceReached
import ai.flutterclaw.fc_native.VoiceStarted
import android.os.Handler
import android.os.Looper
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SpeakerTest : PhoneTest() {
    private class Machine : VoiceMachine {
        override var isCurrent = true
        override val longest = 20
        var languages = setOf("de-DE")
        var isGone = false
        var takes = true
        var isClosed = false
        var stops = 0
        val said = mutableListOf<Pair<String, String>>()

        override fun voices() = if (isGone) null else languages.map {
            NativeVoice("$it-local", null, it, NativeVoiceQuality.NORMAL, false)
        }

        override fun choose(voiceId: String?, language: String) = if (isGone) null else language in languages

        override fun say(text: String, name: String, speed: Float): Boolean {
            if (takes) said += name to text
            return takes
        }

        override fun stop() {
            stops++
        }

        override fun close() {
            isClosed = true
        }
    }

    private val machines = mutableListOf<Machine>()
    private var starts: suspend () -> Machine? = { Machine() }
    private val speaker = Speaker(Handler(Looper.getMainLooper()), Dispatchers.Unconfined) {
        starts()?.also(machines::add)
    }
    private val scope = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
    private val heard = listen(speaker.events()).heard

    private fun speak(id: String, text: String = "Hallo", language: String = "de-DE"): Deferred<Unit> =
        scope.async { speaker.speak(NativeSentence(id, text, null, language, 1.0)) }.also { settle() }

    private fun codeOf(answer: Deferred<*>): String {
        assertTrue(answer.isCompleted)
        return assertFailsWith<NativeError> { answer.getCompleted() }.code
    }

    private fun say(machine: Machine, id: String) {
        machine.said.filter { it.first.startsWith("$id/") }.forEach { (name) ->
            speaker.onStarted(name)
            speaker.onEnded(name)
        }
        settle()
    }

    @Test
    fun `sentences keep their order while the engine starts`() {
        val start = CompletableDeferred<Machine?>()
        starts = { start.await() }
        val first = speak("a")
        val second = speak("b")
        assertFalse(first.isCompleted || second.isCompleted)
        start.complete(Machine())
        settle()
        first.getCompleted()
        second.getCompleted()
        assertEquals(listOf("a/0", "b/0"), machines.single().said.map { it.first })
        say(machines.single(), "a")
        assertEquals(listOf(VoiceStarted("a"), VoiceEnded("a")), heard)
    }

    @Test
    fun `a long sentence is one for Dart`() {
        speak("a", "Das ist eins. Das ist zwei.")
        val machine = machines.single()
        assertEquals(listOf("a/0" to "Das ist eins. ", "a/1" to "Das ist zwei."), machine.said)
        speaker.onStarted("a/0")
        speaker.onEnded("a/0")
        speaker.onStarted("a/1")
        speaker.onReached("a/1", 4, 7)
        speaker.onEnded("a/1")
        settle()
        assertEquals(listOf(VoiceStarted("a"), VoiceReached("a", 18, 21), VoiceEnded("a")), heard)
    }

    @Test
    fun `nothing is told or read after a stop`() {
        speak("a")
        val start = CompletableDeferred<Machine?>()
        speaker.onStarted("a/0")
        speaker.stop()
        speaker.onEnded("a/0")
        settle()
        assertEquals(1, machines.single().stops)

        speaker.end()
        starts = { start.await() }
        val late = speak("b")
        speaker.stop()
        start.complete(Machine())
        settle()
        late.getCompleted()
        assertEquals(emptyList(), machines.last().said)
        assertEquals(emptyList(), heard)
    }

    @Test
    fun `the engine is let go after a minute of silence`() {
        speak("a")
        val machine = machines.single()
        pass(Duration.ofMinutes(3))
        assertFalse(machine.isClosed, "It still reads")
        say(machine, "a")
        pass(Duration.ofSeconds(50))
        speak("b")
        pass(Duration.ofSeconds(50))
        assertFalse(machine.isClosed)
        speaker.stop()
        pass(Duration.ofSeconds(61))
        assertTrue(machine.isClosed)
        speak("c")
        assertEquals(2, machines.size)
        speaker.end()
        assertTrue(machines.last().isClosed)
    }

    @Test
    fun `asking for the voices does not hold the engine either`() {
        val voices = scope.async { speaker.voices() }.also { settle() }
        assertEquals(listOf("de-DE-local"), voices.getCompleted().map { it.id })
        pass(Duration.ofSeconds(61))
        assertTrue(machines.single().isClosed)
    }

    @Test
    fun `an engine that crashed is started again, and what it had has failed`() {
        speak("a")
        machines.single().isGone = true
        speak("b").getCompleted()
        assertEquals(listOf(VoiceFailed("a", VoiceFault.FAILED)), heard)
        assertTrue(machines.first().isClosed)
        assertEquals(listOf("b/0"), machines.last().said.map { it.first })
    }

    @Test
    fun `an engine that takes nothing is given up`() {
        speak("a")
        machines.single().takes = false
        assertEquals("failed", codeOf(speak("b")))
        assertEquals(listOf(VoiceFailed("a", VoiceFault.FAILED)), heard)
        speak("c").getCompleted()
        assertEquals(2, machines.size)
    }

    @Test
    fun `another engine chosen in the settings comes after what is being read`() {
        speak("a")
        val old = machines.single()
        old.isCurrent = false
        speak("b")
        assertEquals(listOf("a/0", "b/0"), old.said.map { it.first })
        say(old, "a")
        say(old, "b")
        speak("c")
        assertTrue(old.isClosed)
        assertEquals(listOf("c/0"), machines.last().said.map { it.first })
    }

    @Test
    fun `a phone without a voice, or without one for the language`() {
        assertEquals("unsupported", codeOf(speak("a", language = "fi-FI")))
        starts = { null }
        speaker.end()
        assertEquals("unsupported", codeOf(speak("b")))
        starts = { Machine().apply { languages = emptySet() } }
        assertEquals("unsupported", codeOf(scope.async { speaker.voices() }.also { settle() }))
        assertEquals(emptyList(), heard)
    }

    @Test
    fun `the reason of a failure is told`() {
        speak("a")
        speaker.onFailed("a/0", VoiceFault.OFFLINE)
        speaker.onEnded("a/0")
        settle()
        assertEquals(listOf(VoiceFailed("a", VoiceFault.OFFLINE)), heard)
    }
}
