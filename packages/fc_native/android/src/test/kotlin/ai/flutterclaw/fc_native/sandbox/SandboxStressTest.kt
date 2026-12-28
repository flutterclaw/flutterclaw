package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxResult
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.random.Random
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Before
import org.junit.Test

/** Too much of everything, and nothing of it left afterwards. With a real PRoot. */
class SandboxStressTest {
    private lateinit var lab: SandboxLab
    private lateinit var before: Used

    /** What a process has only so many of. */
    private data class Used(val descriptors: Int, val threads: Int, val children: Int)

    /** The app is this program. */
    private val app = File("/proc/self").canonicalFile.name

    /** What follows the name of the program: state, parent, group and more. */
    private fun statOf(process: String) = File("/proc/$process/stat").readText().substringAfterLast(") ").split(' ')

    private fun used() = Used(
        // Pipes only: the JVM opens files of its own whenever it likes.
        descriptors = File("/proc/self/fd").listFiles().orEmpty()
            .count { runCatching { it.canonicalPath.contains("pipe:") }.getOrDefault(false) },
        threads = Thread.getAllStackTraces().keys
            .count { it.name.startsWith("sandbox-") && it.name != "sandbox-output" },
        // Also those that have ended and wait for somebody to ask for their exit code.
        children = File("/proc").listFiles().orEmpty()
            .filter { it.name.all(Char::isDigit) }
            .count { runCatching { statOf(it.name)[1] }.getOrNull() == app },
    )

    @Before
    fun count() {
        lab = SandboxLab.ready()
        before = used()
    }

    @After
    fun `nothing is left`() {
        // JUnit also comes here when the test was skipped, and a failure would replace the skip.
        if (!::before.isInitialized) return
        val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
        while (used() != before && System.nanoTime() < until) Thread.onSpinWait()
        assertEquals(before, used())
        assertEquals(0, runBlocking { lab.manager.status() }.backgroundJobs)
    }

    private fun run(script: String, timeoutMillis: Long = 60_000, maxOutputBytes: Long = 1 shl 20): SandboxResult =
        runBlocking { lab.manager.run(lab.command(script, timeoutMillis = timeoutMillis, maxOutputBytes = maxOutputBytes)) }

    private val SandboxResult.text get() = String(output)

    /** Only signal 0, which asks for the right and sends nothing: whoever runs this may be root. */
    @Test
    fun `a command cannot send a signal to the app or to everybody`() {
        val group = statOf("self")[2]
        for (target in listOf("-1", app, "-$group")) {
            val result = run("kill -0 -- $target")
            assertEquals(1L, result.exitCode, target)
            assertTrue("not permitted" in result.text, result.text)
        }
        val calls = run(
            """
            python3 - <<'END'
            import ctypes, os
            libc = ctypes.CDLL(None, use_errno=True)
            numbers = {'x86_64': (62, 200, 234, 129, 297), 'aarch64': (129, 130, 131, 138, 240)}[os.uname().machine]
            for number in numbers:
                answer = libc.syscall(number, $app, 0 if number in (numbers[0], numbers[1]) else $app, 0, 0)
                print(answer, os.strerror(ctypes.get_errno()))
            END
            """.trimIndent(),
        )
        assertEquals(List(5) { "-1 Operation not permitted" }, calls.text.trim().lines())
    }

    @Test
    fun `a command ends what it has started`() {
        val result = run("sleep 100 & kill $!; wait $!; echo $?; sleep 100 & kill 0; echo no")
        // `kill 0` is for the whole group, to which the shell belongs.
        assertTrue("143\n" in result.text, result.text)
        assertTrue("no" !in result.text, result.text)
    }

    @Test
    fun `a hundred commands at once`() = runBlocking {
        val results = List(100) { number ->
            async(Dispatchers.Default) { lab.manager.run(lab.command("echo $number; exit ${number % 50}", timeoutMillis = 300_000)) }
        }.awaitAll()
        for ((number, result) in results.withIndex()) {
            assertEquals("$number\n" to number % 50L, result.text to result.exitCode)
        }
    }

    @Test
    fun `a cancellation at any moment ends the command`() = runBlocking {
        val random = Random(7)
        List(40) { number ->
            async(Dispatchers.Default) {
                val id = "cancelled-$number"
                val result = async {
                    lab.manager.run(lab.command("trap '' TERM INT HUP; sleep 100 & sleep 100", timeoutMillis = 300_000, id = id))
                }
                delay(random.nextLong(400))
                while (!result.isCompleted) {
                    lab.manager.cancel(id)
                    delay(20)
                }
                assertEquals(GuestProcess.CANCELLED.toLong(), result.await().exitCode)
            }
        }.awaitAll()
        Unit
    }

    @Test
    fun `an output without end is cut and ends with its time`() {
        val result = run("yes 0123456789", timeoutMillis = 2_000, maxOutputBytes = 1_000)
        assertEquals(GuestProcess.TIMED_OUT.toLong(), result.exitCode)
        assertEquals(1_000, result.output.size)
        assertTrue(result.wasTruncated)
    }

    @Test
    fun `a command that ignores every signal ends too`() {
        val result = run("trap '' TERM INT HUP QUIT; while :; do :; done", timeoutMillis = 1_000)
        assertEquals(GuestProcess.TIMED_OUT.toLong(), result.exitCode)
    }

    @Test
    fun `a script of a megabyte runs as a whole`() {
        val script = buildString {
            append("n=0\n")
            repeat(60_000) { append("n=\$((n + 1)) # line\n") }
            append("echo \$n")
        }
        assertTrue(script.length > 1_000_000)
        assertEquals("60000\n", run(script).text)
    }

    @Test
    fun `a text that the system would cut is refused`() {
        for (command in listOf(
            lab.command("echo a\u0000; rm -r /x"),
            lab.command("true", directory = "/tmp\u0000/x"),
            lab.command("true", environment = mapOf("A" to "b\u0000c")),
        )) {
            assertFailsWith<NativeError> { runBlocking { lab.manager.run(command) } }
        }
    }

    @Test
    fun `any time is a time`() {
        for (time in listOf(Long.MAX_VALUE, Int.MAX_VALUE * 2L)) assertEquals("a\n", run("echo a", timeoutMillis = time).text)
    }
}
