package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.sandbox.NativeProc.POLLERR
import ai.flutterclaw.fc_native.sandbox.NativeProc.POLLHUP
import ai.flutterclaw.fc_native.sandbox.NativeProc.POLLIN
import ai.flutterclaw.fc_native.sandbox.NativeProc.POLLOUT
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** How the main process of a command ended. */
internal class GuestExit(val output: ByteArray, val code: Int, val wasTruncated: Boolean)

/** What [GuestProcess] reports. Called on its thread; blocking in it slows the command down. */
internal interface GuestListener {
    fun onOutput(bytes: ByteArray) {}

    /** Once, when the command is over. Something it started may still run. */
    fun onExit(exit: GuestExit)

    /** The command is over and has left something running. */
    fun onBackground() {}

    /** Nothing of it runs any more. Always after [onExit]. */
    fun onGone() {}
}

/**
 * One PRoot with everything that runs below it.
 *
 * PRoot lives as long as its last descendant, so its end says nothing about the command. The
 * wrapper in [Guest] writes the exit code to a pipe of its own instead. PRoot keeps that pipe
 * open, which makes its end the sign that nothing is left.
 *
 * One thread per process does all reading, writing and waiting, so no two callbacks overlap.
 */
internal class GuestProcess private constructor(
    private val name: String,
    private val pid: Int,
    private val stdin: Int,
    private val stdout: Int,
    private val status: Int,
    private val wake: IntArray,
    private val limits: Limits,
    private val listener: GuestListener,
) {
    class Limits(val timeoutMillis: Long, val maxOutputBytes: Int)

    private val lock = Any()

    // Guarded by lock.
    private val input = ArrayDeque<ByteArray>()
    private var closesInput = false
    private var stopCode: Int? = null
    private var isReaped = false

    /** Ends the command and everything it started, with [CANCELLED] as its exit code. */
    fun stop() = requestStop(CANCELLED)

    /** Adds to the standard input, behind what waits already. */
    fun write(bytes: ByteArray) {
        synchronized(lock) {
            if (isReaped || closesInput) return
            input.addLast(bytes)
        }
        wakeUp()
    }

    /** The command reads the end of its input once it has read what waits. */
    fun closeInput() {
        synchronized(lock) { closesInput = true }
        wakeUp()
    }

    private fun requestStop(code: Int) {
        synchronized(lock) {
            if (stopCode != null || isReaped) return
            stopCode = code
        }
        wakeUp()
    }

    private fun wakeUp() {
        synchronized(lock) { if (!isReaped) NativeProc.write(wake[1], WAKE, 0, 1) }
    }

    /** State of the loop. Only its thread touches it. */
    private inner class Pump {
        val started = now()
        val tail = TailBuffer(limits.maxOutputBytes)
        val buffer = ByteArray(CHUNK)
        val statusText = StringBuilder()

        var isInputOpen = true
        var isOutputOpen = true
        var isStatusOpen = true
        var code: Int? = null
        var forcedCode: Int? = null
        var hardKillAt = Long.MAX_VALUE
        var drainUntil = Long.MAX_VALUE
        var isAnswered = false
        var writeOffset = 0

        fun run() {
            while (isStatusOpen) {
                checkClock()
                waitForData()
                if (!isAnswered && code != null && !isOutputOpen) answer(wasCut = false)
            }
            // PRoot is gone. What it did not take with it dies now if the command had to end.
            if (forcedCode != null) NativeProc.kill(-pid, NativeProc.SIGKILL)
            drainRest()
            val result = synchronized(lock) {
                isReaped = true
                NativeProc.waitFor(pid)
            }
            closeAll()
            if (code == null) code = if (result > 128) result else NOT_STARTED
            if (!isAnswered) answer(wasCut = isOutputOpen)
            listener.onGone()
        }

        private fun checkClock() {
            val now = now()
            val requested = synchronized(lock) { stopCode }
            if (forcedCode == null) {
                val isLate = !isAnswered && now - started >= limits.timeoutMillis
                if (requested != null || isLate) {
                    // From here on PRoot itself writes to the output.
                    readWhatIsThere()
                    forcedCode = requested ?: TIMED_OUT
                    // PRoot answers SIGQUIT by killing everything it traces, also what moved to a
                    // session of its own. SIGKILL would leave that behind.
                    NativeProc.kill(pid, NativeProc.SIGQUIT)
                    hardKillAt = now + GRACE_MILLIS
                }
            }
            if (now >= hardKillAt) {
                NativeProc.kill(-pid, NativeProc.SIGKILL)
                hardKillAt = Long.MAX_VALUE
            }
            if (now >= drainUntil) {
                drainUntil = Long.MAX_VALUE
                if (!isAnswered) answer(wasCut = isOutputOpen)
                listener.onBackground()
            }
        }

        private fun nextTimeout(): Int {
            var next = minOf(hardKillAt, drainUntil)
            if (!isAnswered && forcedCode == null) next = minOf(next, started + limits.timeoutMillis)
            if (next == Long.MAX_VALUE) return -1
            return (next - now()).coerceIn(0, Int.MAX_VALUE.toLong()).toInt()
        }

        private fun waitForData() {
            val pending = pendingInput()
            val fds = intArrayOf(
                status,
                if (isOutputOpen) stdout else -1,
                if (isInputOpen && pending != null) stdin else -1,
                wake[0],
            )
            val events = intArrayOf(POLLIN, POLLIN, POLLOUT, POLLIN)
            if (NativeProc.poll(fds, events, nextTimeout()) <= 0) return

            if (events[3] != 0) NativeProc.read(wake[0], buffer)
            if (events[1] and (POLLIN or POLLHUP or POLLERR) != 0) readOutput()
            if (events[0] != 0) readStatus()
            if (events[2] != 0 && pending != null) writeInput(pending)
        }

        /** The chunk to write next. Closes the standard input behind the last one. */
        private fun pendingInput(): ByteArray? {
            val (chunk, isLast) = synchronized(lock) { input.firstOrNull() to closesInput }
            if (chunk == null && isLast && isInputOpen) closeStdin()
            return chunk
        }

        private fun writeInput(chunk: ByteArray) {
            val count = NativeProc.write(stdin, chunk, writeOffset, chunk.size - writeOffset)
            if (count == -NativeProc.EAGAIN) return
            if (count < 0) {
                // The reader is gone, which is normal: `head -1` does not read everything.
                synchronized(lock) { input.clear() }
                writeOffset = 0
                if (isInputOpen) closeStdin()
                return
            }
            writeOffset += count
            if (writeOffset >= chunk.size) {
                writeOffset = 0
                synchronized(lock) { input.removeFirstOrNull() }
            }
        }

        private fun closeStdin() {
            isInputOpen = false
            NativeProc.close(stdin)
        }

        private fun readOutput() {
            // Once answered nobody reads any more, but the pipe must not fill up: a background
            // job that prints would block.
            val count = NativeProc.read(stdout, buffer)
            if (count == -NativeProc.EAGAIN) return
            if (count <= 0) {
                isOutputOpen = false
                return
            }
            if (forcedCode != null || isAnswered) return
            tail.add(buffer, count)
            listener.onOutput(buffer.copyOf(count))
        }

        /** At most what a full pipe holds, because the command goes on writing. */
        private fun readWhatIsThere() {
            repeat(PIPE_SIZE / CHUNK) {
                if (!isOutputOpen) return
                if (NativeProc.poll(intArrayOf(stdout), intArrayOf(POLLIN), 0) <= 0) return
                readOutput()
            }
        }

        private fun readStatus() {
            val count = NativeProc.read(status, buffer)
            if (count == -NativeProc.EAGAIN) return
            if (count <= 0) {
                isStatusOpen = false
                return
            }
            if (code != null) return
            statusText.append(String(buffer, 0, count, Charsets.US_ASCII))
            val end = statusText.indexOf("\n")
            if (end < 0) return
            code = statusText.substring(0, end).trim().toIntOrNull() ?: NOT_STARTED
            drainUntil = now() + DRAIN_MILLIS
        }

        private fun drainRest() {
            val until = now() + DRAIN_MILLIS
            while (isOutputOpen) {
                val left = until - now()
                if (left <= 0) return
                val events = intArrayOf(POLLIN)
                if (NativeProc.poll(intArrayOf(stdout), events, left.toInt()) > 0) readOutput()
            }
        }

        private fun answer(wasCut: Boolean) {
            isAnswered = true
            synchronized(lock) {
                closesInput = true
                input.clear()
            }
            listener.onExit(
                GuestExit(tail.toByteArray(wasCut), forcedCode ?: code!!, tail.wasTruncated),
            )
        }

        private fun closeAll() {
            if (isInputOpen) closeStdin()
            for (fd in intArrayOf(stdout, status, wake[0], wake[1])) NativeProc.close(fd)
        }
    }

    companion object {
        const val TIMED_OUT = 124
        const val NOT_STARTED = 127
        const val CANCELLED = 130

        /** What the command wrote before it ended can still be in the pipe. */
        private const val DRAIN_MILLIS = 250L
        private const val GRACE_MILLIS = 2_000L
        private const val CHUNK = 16_384
        private const val PIPE_SIZE = 65_536
        private val WAKE = byteArrayOf(1)

        private fun now() = TimeUnit.NANOSECONDS.toMillis(System.nanoTime())

        /**
         * Starts [command], which gets [stdin] and then, unless [keepsInputOpen], the end of its
         * input.
         */
        fun start(
            name: String,
            command: GuestCommandLine,
            stdin: ByteArray?,
            limits: Limits,
            listener: GuestListener,
            keepsInputOpen: Boolean = false,
        ): GuestProcess {
            val wake = NativeProc.check(NativeProc.pipe(), "pipe")
            val spawned = NativeProc.spawn(
                command.argv.toBytes(),
                command.environment.map { (key, value) -> "$key=$value" }.toBytes(),
            )
            if (spawned.size == 1) wake.forEach { NativeProc.close(it) }
            val (pid, input, output, status) = NativeProc.check(spawned, "Starting a process")
            val process = GuestProcess(name, pid, input, output, status, wake, limits, listener)
            if (stdin != null) process.write(stdin)
            if (!keepsInputOpen) process.closeInput()
            thread(name = "sandbox-$name", isDaemon = true) { process.Pump().run() }
            return process
        }

        private fun List<String>.toBytes() = Array(size) { this[it].toByteArray(Charsets.UTF_8) }
    }
}
