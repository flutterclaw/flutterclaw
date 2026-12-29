package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxChanged
import ai.flutterclaw.fc_native.SandboxCommand
import ai.flutterclaw.fc_native.SandboxOutput
import ai.flutterclaw.fc_native.SandboxPhase
import ai.flutterclaw.fc_native.SandboxResult
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Test

/** The exec contract against a real PRoot and a real Alpine. */
class SandboxConformanceTest {
    private lateinit var lab: SandboxLab
    private val pids = mutableListOf<String>()

    @Before
    fun open() {
        lab = SandboxLab.ready()
        lab.events.clear()
    }

    @After
    fun nothingIsLeft() {
        lab.manager.stopEverything()
        waitUntil("everything is gone") { runBlocking { lab.manager.status() }.backgroundJobs == 0L }
        for (pid in pids) assertFalse(isAlive(pid), "process $pid is still alive")
    }

    private fun run(command: SandboxCommand): SandboxResult = runBlocking { lab.manager.run(command) }

    private fun run(script: String) = run(lab.command(script))

    private val SandboxResult.text get() = String(output)

    @Test
    fun `installation is ready and survives a new manager`() = runBlocking {
        val status = lab.manager.status()
        assertEquals(SandboxPhase.READY, status.phase)
        assertEquals("3.25.1-r1", status.version)
        assertTrue(status.bytesOnDisk > 20_000_000, "${status.bytesOnDisk}")
        assertFalse(lab.files.download.exists())
    }

    @Test
    fun `output and exit code`() {
        val result = run("echo out; echo err >&2; exit 7")
        assertEquals("out\nerr\n", result.text)
        assertEquals(7, result.exitCode)
        assertFalse(result.wasTruncated)
    }

    @Test
    fun `a command that ends itself or replaces its shell`() {
        assertEquals(137, run("kill -9 \$\$").exitCode)
        assertEquals(0, run("exec true").exitCode)
        assertEquals(127, run("no-such-program").exitCode)
    }

    @Test
    fun `standard input of a megabyte arrives unchanged and is closed`() {
        val text = "héllo wörld, 你好 🦋\n".repeat(40_000).toByteArray()
        val result = run(lab.command("sha256sum; cat; echo end", stdin = text))
        val hash = MessageDigest.getInstance("SHA-256").digest(text).joinToString("") { "%02x".format(it) }
        assertEquals("$hash  -\nend\n", result.text)
    }

    @Test
    fun `without standard input a reader sees its end at once`() {
        val started = System.nanoTime()
        assertEquals("end\n", run("cat; echo end").text)
        assertTrue(millisSince(started) < 5_000)
    }

    @Test
    fun `what is typed reaches a command that keeps its input open, and then its end`() = runBlocking {
        val script = "read answer; echo \"got \$answer\"; cat; echo end"
        val command = lab.command(script, stdin = "first\n".toByteArray(), keepsInputOpen = true, id = "typed")
        val result = async(Dispatchers.Default) { lab.manager.run(command) }
        delay(1_000)
        assertFalse(result.isCompleted, "it waits for more")
        lab.manager.write("typed", "second\n".toByteArray())
        lab.manager.write("typed", null)
        assertEquals("got first\nsecond\nend\n", result.await().text)
        // Nobody is there any more to take it.
        lab.manager.write("typed", "late".toByteArray())
    }

    @Test
    fun `without keeping it open nothing that is typed arrives`() = runBlocking {
        val result = async(Dispatchers.Default) { lab.manager.run(lab.command("sleep 1; cat; echo end", id = "shut")) }
        delay(300)
        lab.manager.write("shut", "typed\n".toByteArray())
        assertEquals("end\n", result.await().text)
    }

    @Test
    fun `a command that does not read its input is not held up`() {
        val result = run(lab.command("echo hi", stdin = ByteArray(2_000_000)))
        assertEquals("hi\n", result.text)
        assertEquals(0, result.exitCode)
    }

    @Test
    fun `unicode in the script`() {
        assertEquals("🦋 ñandú \$HOME\n", run("echo '🦋 ñandú \$HOME'").text)
    }

    @Test
    fun `the end of a long output is kept without broken characters`() {
        val result = run(
            lab.command("yes 'ñandú 🦋' | head -n 300000; echo END", maxOutputBytes = 1 shl 20),
        )
        assertTrue(result.wasTruncated)
        assertTrue(result.output.size in (1 shl 20) - 3..(1 shl 20))
        assertTrue(result.text.endsWith("🦋\nEND\n"))
        assertFalse('\uFFFD' in result.text)
    }

    @Test
    fun `an output that fits exactly is not truncated`() {
        val result = run(lab.command("head -c 1000 /dev/zero | tr '\\0' x", maxOutputBytes = 1000))
        assertEquals(1000, result.output.size)
        assertFalse(result.wasTruncated)
    }

    @Test
    fun `a timeout ends everything, also what left the session`() {
        val started = System.nanoTime()
        val result = run(
            lab.command(
                "setsid sleep 301 & echo \$!; sleep 302 & echo \$!; nohup sleep 303 >/dev/null 2>&1 & echo \$!; sleep 304",
                timeoutMillis = 1_500,
            ),
        )
        assertEquals(124, result.exitCode)
        assertTrue(millisSince(started) < 4_000)
        pids += result.text.lines().filter { it.isNotEmpty() }
        assertEquals(3, pids.size)
        waitUntil("the processes are gone") { pids.none(::isAlive) }
    }

    @Test
    fun `a cancellation ends the command promptly`() = runBlocking {
        val command = lab.command("trap '' TERM HUP INT; echo started; while :; do sleep 0.1; done", streamsOutput = true)
        val result = async(Dispatchers.IO) { lab.manager.run(command) }
        waitUntil("it started") { lab.events.any { it is SandboxOutput } }
        val started = System.nanoTime()
        lab.manager.cancel(command.id)
        assertEquals(130, result.await().exitCode)
        assertEquals("started\n", result.await().text)
        assertTrue(millisSince(started) < 1_000, "${millisSince(started)} ms")
    }

    @Test
    fun `background jobs do not hold up the answer and can be stopped`() = runBlocking {
        val started = System.nanoTime()
        val result = run("set -m; ( nohup sleep 305 >/tmp/log 2>&1 ) </dev/null >/dev/null 2>&1 & echo \$!")
        assertTrue(millisSince(started) < 3_000)
        assertEquals(0, result.exitCode)
        pids += result.text.trim()
        assertTrue(isAlive(pids.single()))
        waitUntil("it is counted") { runBlocking { lab.manager.status() }.backgroundJobs == 1L }
        assertTrue(lab.events.filterIsInstance<SandboxChanged>().any { it.status.backgroundJobs == 1L })

        // Another command sees it, as Hermes does when it polls.
        assertEquals("run\n", run("kill -0 ${pids.single()} && echo run").text)
        delay(300)
        assertTrue(isAlive(pids.single()))

        lab.manager.stopEverything()
        waitUntil("it is gone") { !isAlive(pids.single()) }
        waitUntil("the app knows") { runBlocking { lab.manager.status() }.backgroundJobs == 0L }
    }

    @Test
    fun `a background job that prints does not block`() {
        val result = run("(for i in \$(seq 1 20000); do echo a long line of output number \$i; done; touch /tmp/done-printing) & echo first")
        assertTrue(result.text.startsWith("first\n") || "first\n" in result.text)
        waitUntil("the job finished") { run("test -e /tmp/done-printing").exitCode == 0L }
        run("rm /tmp/done-printing")
    }

    @Test
    fun `commands run at the same time`() = runBlocking {
        val started = System.nanoTime()
        val results = (1..6).map { number ->
            async(Dispatchers.IO) { lab.manager.run(lab.command("sleep 1; echo $number")) }
        }.awaitAll()
        assertEquals((1..6).map { "$it\n" }, results.map { it.text })
        assertTrue(millisSince(started) < 5_000, "${millisSince(started)} ms")
    }

    @Test
    fun `a ninth command waits and its waiting counts`() = runBlocking {
        val busy = (1..8).map { lab.command("sleep 306", id = "busy-$it") }
        val running = busy.map { async(Dispatchers.IO) { lab.manager.run(it) } }
        delay(300)
        assertEquals(124, run(lab.command("echo never", timeoutMillis = 200)).exitCode)
        val waiting = async(Dispatchers.IO) { lab.manager.run(lab.command("echo turn")) }
        delay(100)
        lab.manager.cancel("busy-1")
        assertEquals("turn\n", waiting.await().text)
        busy.forEach { lab.manager.cancel(it.id) }
        assertTrue(running.awaitAll().all { it.exitCode == 130L })
    }

    @Test
    fun `the working directory`() {
        assertEquals("/root\n", run("pwd").text)
        assertEquals("/usr/bin\n", run(lab.command("pwd", directory = "/usr/bin")).text)
        val missing = run(lab.command("echo never", directory = "/no/such/place"))
        assertEquals(126, missing.exitCode)
        assertFalse("never" in missing.text)
    }

    @Test
    fun `the environment holds nothing of the app`() {
        val result = run(lab.command("env | sort", environment = mapOf("GREETING" to "a b", "TERM" to "vt100")))
        val names = result.text.lines().filter { it.isNotEmpty() }.map { it.substringBefore('=') }
        assertEquals(
            listOf("GREETING", "HOME", "LANG", "LOGNAME", "PATH", "PWD", "SHELL", "SHLVL", "TERM", "TMPDIR", "USER", "_"),
            names.sorted(),
        )
        assertTrue("GREETING=a b\n" in result.text && "TERM=vt100\n" in result.text)
    }

    @Test
    fun `a login shell reads the profile`() {
        run("echo 'export FROM_PROFILE=yes' > ~/.profile")
        assertEquals("yes\n", run(lab.command("echo \$FROM_PROFILE", isLogin = true)).text)
        assertEquals("\n", run("echo \$FROM_PROFILE").text)
        run("rm ~/.profile")
    }

    @Test
    fun `a script longer than an argument may be`() {
        val script = "cat <<'EOF' | wc -c\n${"x".repeat(200_000)}\nEOF\nexit 5"
        val result = run(script)
        assertEquals("200001", result.text.trim())
        assertEquals(5, result.exitCode)
        assertEquals(0, File(lab.base, "run/scripts").list()!!.size)
    }

    @Test
    fun `resolvers come from the phone`() {
        assertEquals(SandboxLab.DNS.map { "nameserver $it" }, run("cat /etc/resolv.conf").text.lines().dropLast(1))
    }

    @Test
    fun `files keep state between commands`() {
        run("mkdir -p ~/project && cd ~/project && echo 1 > a && ln a b && chmod 600 a")
        assertEquals("1\n600\n", run("cat ~/project/b; stat -c %a ~/project/a").text)
        run("rm -rf ~/project")
    }

    @Test
    fun `streaming delivers everything and before the result`() {
        val command = lab.command("for i in \$(seq 1 5000); do echo line \$i; done", streamsOutput = true)
        val result = run(command)
        val streamed = lab.events.filterIsInstance<SandboxOutput>().filter { it.id == command.id }
        val bytes = streamed.fold(ByteArray(0)) { all, event -> all + event.bytes }
        assertContentEquals(result.output, bytes)
        assertTrue(streamed.size < 2_000, "${streamed.size} events")
    }

    /** The way agents do it: a command that leaves the job behind, and later ones that ask for it. */
    @Test
    fun `a job is found by its owner when the command that started it is over`() {
        val start = "set -m; (echo begun; sleep 1; echo done) > ~/log 2>&1 < /dev/null & echo \$! > /tmp/pid"
        assertEquals(0, run(lab.command(start, owner = "agent:ada")).exitCode)
        val ask = "kill -0 \$(cat /tmp/pid) && echo runs; cat ~/log"
        assertEquals("runs\nbegun\n", run(lab.command(ask, owner = "agent:ada")).text)
        assertFalse("begun" in run(lab.command(ask, owner = "agent:ben")).text)
        waitUntil("it is over") { run(lab.command("cat ~/log", owner = "agent:ada")).text == "begun\ndone\n" }
        runBlocking { listOf("agent:ada", "agent:ben").forEach { lab.manager.forget(it) } }
    }

    @Test
    fun `an owner that is forgotten leaves nothing, and the others keep everything`() = runBlocking {
        val ada = "agent:ada"
        val ben = "agent:ben"
        fun start(owner: String): String {
            val script = "echo mine | tee ~/note /tmp/note > /dev/shm/note; " +
                "set -m; ( sleep 308 ) </dev/null >/dev/null 2>&1 & echo \$!"
            return run(lab.command(script, owner)).text.trim().also { pids += it }
        }
        val gone = start(ada)
        val other = start(ben)
        fun announced(script: String, owner: String) = lab.command("echo in; $script", owner, streamsOutput = true)
        fun isIn(one: SandboxCommand) = lab.events.any { it is SandboxOutput && it.id == one.id }
        val long = announced("sleep 309", ada)
        val command = async(Dispatchers.IO) { lab.manager.run(long) }
        waitUntil("it has its place") { isIn(long) }
        val others = (1..8).map { announced("sleep 3", ben) }
        val busy = others.map { async(Dispatchers.IO) { lab.manager.run(it) } }
        // Commands that are started together come in any order, so the last one is
        // started only when all eight places are taken. It waits for its turn.
        waitUntil("all places are taken") { others.count(::isIn) == 7 }
        val waiting = async(Dispatchers.IO) { lab.manager.run(lab.command("echo never", ada)) }
        delay(500)
        lab.manager.forget(ada)
        assertFalse(isAlive(gone))
        assertEquals(listOf(130L, 130L), listOf(command.await().exitCode, waiting.await().exitCode))
        assertTrue(lab.files.scratch.placesOf(ada).all.none { it.exists() })

        assertTrue(isAlive(other))
        assertTrue(busy.awaitAll().all { it.exitCode == 0L })
        val notes = "cat ~/note /tmp/note /dev/shm/note 2>/dev/null"
        assertEquals("mine\n".repeat(3), run(lab.command(notes, ben)).text)
        // Whoever has the name next begins with nothing.
        assertEquals("", run(lab.command(notes, ada)).text)
        listOf(ada, ben).forEach { lab.manager.forget(it) }
        assertFalse(isAlive(other))
    }

    @Test
    fun `an identifier is used once at a time`() = runBlocking {
        val first = async(Dispatchers.IO) { lab.manager.run(lab.command("sleep 1", id = "same")) }
        delay(200)
        assertFailsWith<NativeError> { lab.manager.run(lab.command("true", id = "same")) }
        first.await()
        assertEquals(0, lab.manager.run(lab.command("true", id = "same")).exitCode)
    }

    @Test
    fun `the snapshot scripts of Hermes keep the environment`() {
        val bootstrap = resource("hermes-bootstrap.sh")
        val wrapper = resource("hermes-wrapper.sh")
        val first = run(lab.command(bootstrap, isLogin = true))
        assertTrue("__HERMES_CWD_probe__/root__HERMES_CWD_probe__" in first.text, first.text)
        fun hermes(command: String) = run(wrapper.replace("@COMMAND@", command))
        val moved = hermes("cd /tmp && export FOO=bar")
        assertTrue("__HERMES_CWD_probe__/tmp__HERMES_CWD_probe__" in moved.text, moved.text)
        val second = hermes("echo \$FOO; false | true; (exit 3)")
        assertEquals(3, second.exitCode)
        assertTrue(second.text.startsWith("bar\n"), second.text)
        assertTrue("__HERMES_PIPE_probe__3__HERMES_PIPE_probe__" in second.text, second.text)
        run("rm -f /tmp/hermes-snap-probe.sh")
    }

    private fun resource(name: String) = javaClass.getResource("/sandbox/$name")!!.readText()

    companion object {
        /** Before the first test, because a test that was started cannot be skipped cleanly. */
        @JvmStatic
        @BeforeClass
        fun install() {
            SandboxLab.ready()
        }

        private fun millisSince(started: Long) = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started)

        private fun isAlive(pid: String): Boolean {
            val status = File("/proc/$pid/status")
            return try {
                status.readLines().none { it.startsWith("State:\tZ") }
            } catch (_: java.io.IOException) {
                false
            }
        }

        private fun waitUntil(what: String, condition: () -> Boolean) {
            val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(15)
            while (!condition()) {
                check(System.nanoTime() < until) { "Timed out waiting until $what" }
                Thread.sleep(20)
            }
        }
    }
}
