package ai.flutterclaw.fc_native.hearing

import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import android.Manifest
import android.os.Bundle
import android.speech.SpeechRecognizer
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSpeechRecognizer

/** Who waits for whom, and who is heard no more. The sound itself needs a real decoder. */
@OptIn(ExperimentalCoroutinesApi::class)
class HearingTest : PhoneTest() {
    private val scope = CoroutineScope(Dispatchers.Main.immediate)
    private val hearing by lazy {
        Hearing(application, Permissions(application, Settings(application)))
    }

    @Before
    fun allow() {
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        shadow.grantPermissions(Manifest.permission.RECORD_AUDIO)
    }

    @After
    fun forget() = ShadowSpeechRecognizer.reset()

    private fun hear(path: String): Deferred<String?> =
        scope.async { hearing.transcribe(path, null) }.also { settle() }

    private val latest: SpeechRecognizer? get() = ShadowSpeechRecognizer.getLatestSpeechRecognizer()

    @Test
    fun `a recording that nobody wants any more makes room for the next one`() {
        val first = hear("/first")
        val recognizer = latest!!
        val second = hear("/second")
        assertTrue(latest === recognizer, "the second waits")

        hearing.cancel("/first")
        settle()
        assertTrue(first.isCompleted)
        assertNull(first.getCompleted())
        assertTrue(shadowOf(recognizer).isDestroyed)
        assertFalse(second.isCompleted)
        assertFalse(latest === recognizer, "the second is heard")
        hearing.cancel("/second")
        settle()
    }

    @Test
    fun `also one that still waits can be given up`() {
        val first = hear("/first")
        val second = hear("/second")
        hearing.cancel("/second")
        hearing.cancel("/unknown")
        settle()
        assertTrue(second.isCompleted)
        assertNull(second.getCompleted())
        assertFalse(first.isCompleted)
        hearing.cancel("/first")
        settle()
        assertNull(first.getCompleted())
    }

    @Test
    fun `half of a recording is not an answer`() {
        // There is no such file, so the recognition got nothing.
        val said = hear("/nothing/here")
        val results = Bundle().apply {
            putStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION, arrayListOf("Hello"))
        }
        shadowOf(latest).triggerOnResults(results)
        settle()
        assertEquals(null, said.getCompleted())
    }
}
