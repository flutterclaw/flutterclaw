package ai.flutterclaw.fc_native.sandbox

import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.random.Random
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Test

class OutputTest {
    private fun tail(limit: Int, text: String, chunk: Int = 7, wasCutAtEnd: Boolean = false): Pair<String, Boolean> {
        val buffer = TailBuffer(limit)
        for (part in text.toByteArray().toList().chunked(chunk)) buffer.add(part.toByteArray(), part.size)
        return String(buffer.toByteArray(wasCutAtEnd)) to buffer.wasTruncated
    }

    @Test
    fun `short output is complete`() {
        assertEquals("hello" to false, tail(100, "hello"))
        assertEquals("hello" to false, tail(5, "hello"))
        assertEquals("" to false, tail(5, ""))
    }

    @Test
    fun `the end is kept`() {
        assertEquals("fghij" to true, tail(5, "abcdefghij"))
        assertEquals("fghij" to true, tail(5, "abcdefghij", chunk = 1))
        assertEquals("fghij" to true, tail(5, "abcdefghij", chunk = 100))
    }

    @Test
    fun `characters are never split`() {
        val text = "añ你🦋".repeat(50)
        for (limit in 1..60) {
            for (chunk in 1..5) {
                val (kept, wasTruncated) = tail(limit, text, chunk)
                assertTrue(text.endsWith(kept), "$limit $chunk $kept")
                assertTrue(kept.toByteArray().size > limit - 4 && wasTruncated)
            }
        }
    }

    @Test
    fun `a character that was cut at the end is dropped only when the output was cut`() {
        val buffer = TailBuffer(100)
        val half = "ab🦋".toByteArray().copyOf(4)
        buffer.add(half, half.size)
        assertEquals("ab", String(buffer.toByteArray(wasCutAtEnd = true)))
        assertContentEquals(half, buffer.toByteArray(wasCutAtEnd = false))
    }

    @Test
    fun `binary output survives`() {
        val bytes = Random(3).nextBytes(1000).also { it[0] = 65 }
        val buffer = TailBuffer(1000)
        buffer.add(bytes, bytes.size)
        assertContentEquals(bytes, buffer.toByteArray(wasCutAtEnd = false))
        assertFalse(buffer.wasTruncated)
    }

    @Test
    fun `batches keep everything in order`() {
        val timer = Executors.newSingleThreadScheduledExecutor()
        val batches = CopyOnWriteArrayList<String>()
        val batcher = OutputBatcher(timer) { batches += String(it) }
        val done = CountDownLatch(1)
        Thread {
            repeat(5_000) { batcher.add("$it\n".toByteArray()) }
            batcher.flush()
            done.countDown()
        }.start()
        assertTrue(done.await(10, TimeUnit.SECONDS))
        assertEquals((0 until 5_000).joinToString("") { "$it\n" }, batches.joinToString(""))
        assertTrue(batches.size < 500)
        timer.shutdownNow()
    }
}
