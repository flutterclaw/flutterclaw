package ai.flutterclaw.fc_native.line

import ai.flutterclaw.fc_native.LineBroken
import ai.flutterclaw.fc_native.LineHeard
import ai.flutterclaw.fc_native.LineQuiet
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.PhoneTest
import android.os.Handler
import android.os.Looper
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import org.junit.After
import org.junit.Test

/** A call whose microphone and loudspeaker are the test. The threads are real. */
@OptIn(ExperimentalCoroutinesApi::class)
class LineTest : PhoneTest() {
    private class Sound : LineSound {
        /** An empty one is a microphone that fails. */
        val spoken = LinkedBlockingQueue<ByteArray>()
        val written = LinkedBlockingQueue<ByteArray>()

        /** How many pieces the loudspeaker takes. */
        val room = Semaphore(1000)
        val ended = CountDownLatch(1)
        val released = CountDownLatch(1)

        @Volatile
        var flushes = 0

        override val waiting = 100

        override fun read(buffer: ByteArray): Boolean {
            val pcm = spoken.take()
            pcm.copyInto(buffer)
            return pcm.isNotEmpty()
        }

        override fun write(sound: ByteArray, from: Int, count: Int): Boolean {
            room.acquire()
            written += sound.copyOfRange(from, from + count)
            return true
        }

        override fun flush() {
            flushes++
        }

        override fun end() {
            ended.countDown()
            spoken += ByteArray(0)
            room.release(1000)
        }

        override fun release() = released.countDown()

        fun next(): ByteArray = assertNotNull(written.poll(5, TimeUnit.SECONDS), "Nothing was played")
    }

    private val sounds = mutableListOf<Sound>()
    private val kinds = mutableListOf<Boolean>()
    private var isAllowed = CompletableDeferred(true)
    private var refusal: NativeError? = null
    private val line = Line(Handler(Looper.getMainLooper()), { isAllowed.await() }, Dispatchers.Unconfined) { isCall ->
        kinds += isCall
        refusal?.let { throw it }
        Sound().also(sounds::add)
    }
    private val events = listen(line.events()).heard

    @After
    fun hangUp() = line.stop()

    private fun starting(isCall: Boolean = true): Deferred<Unit> = CoroutineScope(Dispatchers.Main.immediate + SupervisorJob())
        .async { line.start(isCall) }
        .also { settle() }

    private fun start(): Sound {
        starting().getCompleted()
        return sounds.last()
    }

    /** The pump tells from its own threads. */
    private fun waitForEvents(count: Int) {
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (events.size < count) {
            assertTrue(System.nanoTime() < end, "Only ${events.size} events came")
            settle()
            Thread.yield()
        }
    }

    @Test
    fun `what the microphone hears comes in pieces`() {
        val sound = start()
        sound.spoken += ByteArray(LinePump.HEARD_BYTES) { 1 }
        sound.spoken += ByteArray(LinePump.HEARD_BYTES) { 2 }
        waitForEvents(2)
        val pieces = events.map { assertIs<LineHeard>(it).pcm }
        assertEquals(listOf<Byte>(1, 2), pieces.map { it.first() })
        assertEquals(LinePump.HEARD_BYTES, pieces.first().size)
    }

    @Test
    fun `the microphone alone is no call`() {
        starting(isCall = false).getCompleted()
        sounds.single().spoken += ByteArray(LinePump.HEARD_BYTES) { 1 }
        waitForEvents(1)
        start()
        assertEquals(listOf(false, true), kinds)
        // By the last of its threads, which may still be on its way.
        assertTrue(sounds.first().released.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `nothing leaves a muted microphone`() {
        val sound = start()
        line.setMuted(true)
        sound.spoken += ByteArray(LinePump.HEARD_BYTES) { 1 }
        // Taken from the queue when the one before is dealt with.
        while (sound.spoken.isNotEmpty()) Thread.yield()
        sound.spoken += ByteArray(LinePump.HEARD_BYTES) { 2 }
        while (sound.spoken.isNotEmpty()) Thread.yield()
        sound.spoken += ByteArray(LinePump.HEARD_BYTES) { 3 }
        while (sound.spoken.isNotEmpty()) Thread.yield()
        settle()
        assertEquals(emptyList(), events)
    }

    @Test
    fun `tells when everything was heard`() {
        val sound = start()
        line.play(ByteArray(2000) { 7 })
        assertEquals(1920, sound.next().size)
        assertContentEquals(ByteArray(80) { 7 }, sound.next())
        // Silence as long as what can still wait in the loudspeaker.
        assertContentEquals(ByteArray(100), sound.next())
        waitForEvents(1)
        assertIs<LineQuiet>(events.single())
    }

    @Test
    fun `what was hushed is not played`() {
        val sound = start()
        sound.room.drainPermits()
        line.play(ByteArray(1920 * 3) { 1 })
        while (!sound.room.hasQueuedThreads()) Thread.yield()
        line.play(ByteArray(1920) { 2 })
        line.hush()
        line.play(ByteArray(1920) { 3 })
        sound.room.release(1000)
        assertEquals(1, sound.flushes)
        // The one that the loudspeaker was about to take.
        assertEquals(1, sound.next().first())
        assertEquals(3, sound.next().first())
        assertEquals(0, sound.next().first())
        waitForEvents(1)
        assertIs<LineQuiet>(events.single())
    }

    @Test
    fun `gives everything back at the end and tells nothing more`() {
        val sound = start()
        line.stop()
        assertEquals(0, sound.ended.count)
        assertTrue(sound.released.await(5, TimeUnit.SECONDS))
        settle()
        assertEquals(emptyList(), events)
        line.play(ByteArray(10))
        line.hush()
    }

    @Test
    fun `another call ends the one before`() {
        val first = start()
        val second = start()
        assertTrue(first.released.await(5, TimeUnit.SECONDS))
        assertEquals(1, second.released.count)
    }

    @Test
    fun `a microphone that fails ends the call`() {
        val sound = start()
        sound.spoken += ByteArray(0)
        waitForEvents(1)
        assertIs<LineBroken>(events.single())
        assertTrue(sound.released.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `is refused without the permission`() {
        isAllowed = CompletableDeferred(false)
        val start = starting()
        assertEquals("permission", assertFailsWith<NativeError> { start.getCompleted() }.code)
        assertEquals(emptyList(), sounds)
    }

    @Test
    fun `a call that ended while the user was asked does not begin`() {
        isAllowed = CompletableDeferred()
        val start = starting()
        line.stop()
        isAllowed.complete(true)
        settle()
        assertEquals("failed", assertFailsWith<NativeError> { start.getCompleted() }.code)
        assertTrue(sounds.all { it.released.count == 0L })
    }

    @Test
    fun `a phone without sound says so`() {
        refusal = NativeError("failed", "No microphone")
        val start = starting()
        assertEquals("failed", assertFailsWith<NativeError> { start.getCompleted() }.code)
    }
}
