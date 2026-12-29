package ai.flutterclaw.fc_native.voice

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeVoice
import ai.flutterclaw.fc_native.VoiceFault
import java.io.File
import kotlin.io.path.createTempDirectory
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SpeechFilesTest {
    private class Engine(private val listener: VoiceMachine.Listener) : WritingVoice {
        var speaks = true
        var answers: (VoiceMachine.Listener, String) -> Unit = { listener, name -> listener.onEnded(name) }
        var isClosed = false
        var written: String? = null

        override val isCurrent = true
        override val longest = 20

        override fun voices(): List<NativeVoice> = emptyList()

        override fun choose(voiceId: String?, language: String) = speaks

        override fun say(text: String, name: String, speed: Float) = false

        override fun write(text: String, name: String, speed: Float, file: File): Boolean {
            written = text
            file.writeText("wav")
            answers(listener, name)
            return true
        }

        override fun stop() = Unit

        override fun close() {
            isClosed = true
        }
    }

    private val path = File(createTempDirectory("speech").toFile(), "speech.m4a").path
    private var set: Engine.() -> Unit = {}
    private var engine: Engine? = null
    private var writesOpus = true
    private val encoded = mutableListOf<String>()

    private fun TestScope.files() = SpeechFiles(
        StandardTestDispatcher(testScheduler),
        encode = { wav, into -> encoded += "${wav.readText()} ${into.name}" },
        encodeOpus = if (writesOpus) { wav, into -> encoded += "${wav.readText()} ${into.name} opus" } else null,
    ) { listener -> Engine(listener).apply(set).also { engine = it } }

    private fun assertOver() {
        assertTrue(engine!!.isClosed)
        assertFalse(File("$path.wav").exists())
    }

    @Test
    fun `what the engine writes is encoded, and nothing is left behind`() = runTest {
        files().write("Hello", path, null, "en-US", 1.0, false)
        assertEquals("Hello", engine!!.written)
        assertEquals(listOf("wav speech.m4a"), encoded)
        assertOver()
    }

    @Test
    fun `Opus where the system writes it, and nothing is said where it does not`() = runTest {
        files().write("Hello", path, null, "en-US", 1.0, true)
        assertEquals(listOf("wav speech.m4a opus"), encoded)
        assertOver()
        writesOpus = false
        engine = null
        val error = assertFailsWith<NativeError> { files().write("Hello", path, null, "en-US", 1.0, true) }
        assertEquals("unsupported", error.code)
        assertEquals(null, engine)
    }

    @Test
    fun `a language without a voice`() = runTest {
        set = { speaks = false }
        val error = assertFailsWith<NativeError> { files().write("Hello", path, null, "xx", 1.0, false) }
        assertEquals("unsupported", error.code)
        assertOver()
    }

    @Test
    fun `an engine that fails, one that never answers, and a text that is too long`() = runTest {
        val endings = listOf<(VoiceMachine.Listener, String) -> Unit>(
            { listener, name -> listener.onFailed(name, VoiceFault.FAILED) },
            { _, _ -> },
        )
        for (ending in endings) {
            set = { answers = ending }
            val error = assertFailsWith<NativeError> { files().write("Hello", path, null, "en-US", 1.0, false) }
            assertEquals("failed", error.code)
            assertOver()
        }
        set = {}
        assertFailsWith<NativeError> { files().write("a".repeat(21), path, null, "en-US", 1.0, false) }
        assertTrue(encoded.isEmpty())
        assertOver()
    }
}
