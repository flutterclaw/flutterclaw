package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxChanged
import ai.flutterclaw.fc_native.SandboxCommand
import ai.flutterclaw.fc_native.SandboxEvent
import ai.flutterclaw.fc_native.SandboxInstallProgress
import ai.flutterclaw.fc_native.SandboxOutput
import ai.flutterclaw.fc_native.SandboxPhase
import ai.flutterclaw.fc_native.SandboxResult
import ai.flutterclaw.fc_native.SandboxStatus
import ai.flutterclaw.fc_native.core.reporting
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * The sandbox of the process: installs the system, runs commands in it and knows what still runs.
 *
 * Belongs to the process, not to an activity, so commands go on when the user leaves the app.
 * [emit] is called from any thread.
 */
internal class SandboxManager(
    private val files: SandboxFiles,
    private val host: SandboxHost,
    private val emit: (SandboxEvent) -> Unit,
) {
    private class Running(val system: File, val owner: String) {
        var process: GuestProcess? = null
        var isStopped = false
        var isBackground = false
    }

    private class Command(val ticket: Slots.Ticket, val owner: String, val keepsInputOpen: Boolean) {
        var running: Running? = null
        var isCancelled = false

        /** What was typed before the command ran. Null stands for the end of the input. */
        val typed = ArrayDeque<ByteArray?>()

        fun pass(bytes: ByteArray?) {
            val process = running?.process
            when {
                process == null -> typed.addLast(bytes)
                bytes == null -> process.closeInput()
                else -> process.write(bytes)
            }
        }
    }

    private val lock = Any()

    // Guarded by lock.
    private val commands = HashMap<String, Command>()
    private val everything = HashSet<Running>()
    private var installation: CancelSignal? = null
    private var sizeOnDisk = 0L
    private var isSizeKnown = false
    private var isDamaged = false

    private val slots = Slots(MOST_AT_ONCE)
    private val timer: ScheduledExecutorService by lazy {
        Executors.newSingleThreadScheduledExecutor { task ->
            Thread(task, "sandbox-output").apply { isDaemon = true }
        }
    }

    suspend fun status(): SandboxStatus = withContext(Dispatchers.IO) {
        if (host.image != null && !synchronized(lock) { isSizeKnown }) {
            val size = files.sizeOnDisk()
            synchronized(lock) {
                sizeOnDisk = size
                isSizeKnown = true
            }
        }
        readStatus()
    }

    // region Installation

    suspend fun install() {
        val image = host.image
        if (image == null || !host.proot.isAvailable) throw NativeError("unsupported", "This build has no sandbox")
        val cancel = CancelSignal()
        synchronized(lock) {
            if (installation != null) throw NativeError("failed", "The sandbox is being installed already")
            installation = cancel
        }
        changed()
        val listener = WholePercents { stage, done, total ->
            emit(SandboxInstallProgress(stage.id, done, total))
        }
        try {
            withContext(Dispatchers.IO) {
                files.deleteUnused(usedSystems())
                Installer(files, host, image).run(cancel, listener)
                files.deleteUnused(usedSystems())
            }
            synchronized(lock) { isDamaged = false }
        } catch (_: CancelledException) {
            throw NativeError("cancelled", "The installation was cancelled")
        } catch (error: NoSpaceException) {
            throw NativeError("noSpace", error.message)
        } catch (error: IOException) {
            throw NativeError("failed", error.message)
        } finally {
            synchronized(lock) {
                installation = null
                isSizeKnown = false
            }
            emit(SandboxChanged(status()))
        }
    }

    fun cancelInstall() {
        synchronized(lock) { installation }?.cancel()
    }

    suspend fun remove() {
        cancelInstall()
        stopEverything()
        withContext(Dispatchers.IO) {
            waitUntil { commands.isEmpty() && everything.isEmpty() && installation == null }
            try {
                files.deleteEverything()
            } catch (error: IOException) {
                throw NativeError("failed", error.message)
            }
        }
        synchronized(lock) {
            isSizeKnown = false
            isDamaged = false
        }
        emit(SandboxChanged(status()))
    }

    /** Ends what [owner] runs, also in the background, and deletes what it has for itself. */
    suspend fun forget(owner: String) {
        stopWhere { it == owner }
        withContext(Dispatchers.IO) {
            val isOver = waitUntil {
                commands.values.none { it.owner == owner } && everything.none { it.owner == owner }
            }
            // What still runs would go on writing.
            if (!isOver) throw NativeError("failed", "Commands of $owner do not end")
            reporting { files.scratch.forget(owner) }
        }
        synchronized(lock) { isSizeKnown = false }
        emit(SandboxChanged(status()))
    }

    /** Whether [condition], which is asked under [lock], holds within a few seconds. */
    private suspend fun waitUntil(condition: () -> Boolean): Boolean {
        for (attempt in 1..100) {
            if (synchronized(lock) { condition() }) return true
            delay(50)
        }
        return false
    }

    // endregion
    // region Commands

    /** Never throws for what the command does; a command that cannot start is a result too. */
    suspend fun run(command: SandboxCommand): SandboxResult {
        refuseNul(command)
        val started = System.nanoTime()
        val entry = Command(slots.Ticket(), command.owner, command.keepsInputOpen)
        synchronized(lock) {
            if (commands.putIfAbsent(command.id, entry) != null) {
                throw NativeError("failed", "A command with the id ${command.id} is running")
            }
        }
        try {
            when (slots.enter(entry.ticket, command.timeoutMillis)) {
                Slots.Entry.TIMED_OUT -> return result(GuestProcess.TIMED_OUT)
                Slots.Entry.CANCELLED -> return result(GuestProcess.CANCELLED)
                Slots.Entry.ENTERED -> Unit
            }
            try {
                val waited = (System.nanoTime() - started) / 1_000_000
                return execute(command, entry, command.timeoutMillis - waited)
            } finally {
                slots.leave()
            }
        } finally {
            synchronized(lock) { commands.remove(command.id) }
        }
    }

    /** The system would silently cut the text there, and half a command can do anything. */
    private fun refuseNul(command: SandboxCommand) {
        val texts = listOf(command.command, command.workingDirectory.orEmpty()) +
            command.environment.flatMap { listOf(it.key, it.value) }
        if (texts.any { '\u0000' in it }) throw NativeError("failed", "A command cannot contain a NUL character")
    }

    private suspend fun execute(command: SandboxCommand, entry: Command, timeout: Long): SandboxResult {
        val done = CompletableDeferred<GuestExit>()
        withContext(Dispatchers.IO) {
            val batcher = if (!command.streamsOutput) null else {
                OutputBatcher(timer) { emit(SandboxOutput(command.id, it)) }
            }
            requireSystem()
            val limits = GuestProcess.Limits(
                timeout.coerceIn(1, MOST_MILLIS),
                command.maxOutputBytes.coerceIn(1, MOST_OUTPUT).toInt(),
            )
            val mounts = command.mounts.map(host.shared::open)
            val (places, script) = reporting {
                files.scratch.prepare(host.dnsServers(), command.owner) to script(command)
            }
            val running = try {
                start(
                    Spec(command.id, command.owner, command.stdin, command.keepsInputOpen, limits) {
                        val hasInput = command.stdin != null || command.keepsInputOpen
                        it.command(script, places, command.workingDirectory, command.environment, mounts, hasInput)
                    },
                    onOutput = { batcher?.add(it) },
                    onExit = {
                        batcher?.flush()
                        script.file?.delete()
                        done.complete(it)
                    },
                )
            } catch (error: NativeError) {
                script.file?.delete()
                throw error
            }
            val isCancelled = synchronized(lock) {
                entry.running = running
                // In the same step, so that nothing typed now gets ahead of it.
                while (entry.typed.isNotEmpty()) entry.pass(entry.typed.removeFirst())
                entry.isCancelled
            }
            if (isCancelled) stop(running)
        }
        val exit = done.await()
        if (exit.code == GuestProcess.NOT_STARTED) checkForDamage()
        return SandboxResult(exit.output, exit.code.toLong(), exit.wasTruncated)
    }

    /**
     * A single argument can have 128 KiB on Linux, and scripts that contain a file are longer.
     * Those are run from a file of their own.
     */
    private fun script(command: SandboxCommand): Guest.Script {
        val bytes = command.command.toByteArray()
        if (bytes.size < MOST_IN_ARGUMENT) return Guest.Script(command.command, command.isLogin)
        return Guest.Script("", command.isLogin, files.scratch.store(bytes))
    }

    /** Adds to the input of a command that keeps it open; null ends it. */
    fun write(commandId: String, bytes: ByteArray?) {
        synchronized(lock) {
            commands[commandId]?.takeIf { it.keepsInputOpen }?.pass(bytes)
        }
    }

    fun cancel(commandId: String) {
        val command = synchronized(lock) { commands[commandId] } ?: return
        cancel(command)
    }

    private fun cancel(command: Command) {
        command.ticket.cancel()
        val running = synchronized(lock) {
            command.isCancelled = true
            command.running
        }
        running?.let(::stop)
    }

    fun stopEverything() = stopWhere { true }

    private fun stopWhere(isMeant: (owner: String) -> Boolean) {
        val running = synchronized(lock) {
            // Also those that wait for their turn.
            commands.values.filter { isMeant(it.owner) }.forEach(::cancel)
            everything.filter { isMeant(it.owner) }
        }
        running.forEach(::stop)
    }

    // endregion
    private class Spec(
        val name: String,
        val owner: String,
        val stdin: ByteArray?,
        val keepsInputOpen: Boolean,
        val limits: GuestProcess.Limits,
        val line: (Guest) -> GuestCommandLine,
    )

    private fun start(
        spec: Spec,
        onOutput: (ByteArray) -> Unit,
        onExit: (GuestExit) -> Unit,
    ): Running {
        // In one step: an update that ends now deletes the old system unless somebody uses it.
        val running = synchronized(lock) {
            Running(requireSystem().root, spec.owner).also { everything += it }
        }
        val listener = object : GuestListener {
            override fun onOutput(bytes: ByteArray) = onOutput(bytes)

            override fun onExit(exit: GuestExit) = onExit(exit)

            override fun onBackground() {
                synchronized(lock) { running.isBackground = true }
                changed()
            }

            override fun onGone() {
                synchronized(lock) {
                    everything -= running
                    isSizeKnown = false
                }
                if (running.isBackground) changed()
            }
        }
        val process = try {
            val line = spec.line(Guest(host.proot, running.system, files.scratch))
            GuestProcess.start(spec.name, line, spec.stdin, spec.limits, listener, spec.keepsInputOpen)
        } catch (error: IOException) {
            synchronized(lock) { everything -= running }
            throw NativeError("failed", error.message)
        }
        val isStopped = synchronized(lock) {
            running.process = process
            running.isStopped
        }
        if (isStopped) process.stop()
        return running
    }

    private fun stop(running: Running) {
        synchronized(lock) {
            running.isStopped = true
            running.process
        }?.stop()
    }

    private fun requireSystem(): InstalledSystem {
        val system = files.current()
        if (!host.proot.isAvailable) throw NativeError("unsupported", "This build has no sandbox")
        if (system == null) throw NativeError("missing", "The sandbox is not installed")
        return system
    }

    private fun checkForDamage() {
        val isIntact = files.current()?.isIntact ?: return
        val isNew = synchronized(lock) { (!isIntact && !isDamaged).also { isDamaged = !isIntact } }
        if (isNew) changed()
    }

    private fun usedSystems() = synchronized(lock) { everything.mapTo(HashSet()) { it.system } }

    private fun changed() = emit(SandboxChanged(readStatus()))

    /** With the size as it was measured last, because measuring takes a while. */
    private fun readStatus(): SandboxStatus {
        val image = host.image
        if (image == null || !host.proot.isAvailable) {
            return SandboxStatus(SandboxPhase.UNSUPPORTED, null, 0, 0, 0)
        }
        val system = files.current()
        val (isInstalling, jobs, size) = synchronized(lock) {
            Triple(installation != null, everything.count { it.isBackground }, sizeOnDisk)
        }
        val phase = when {
            isInstalling -> SandboxPhase.INSTALLING
            system == null -> SandboxPhase.MISSING
            !system.isIntact -> SandboxPhase.BROKEN
            system.version != image.version -> SandboxPhase.OUTDATED
            else -> SandboxPhase.READY
        }
        return SandboxStatus(phase, system?.version, size, image.downloadSize, jobs.toLong())
    }

    private fun result(code: Int) = SandboxResult(ByteArray(0), code.toLong(), false)

    private companion object {
        const val MOST_AT_ONCE = 8
        const val MOST_IN_ARGUMENT = 96 * 1024

        /** A week. The clock of the process must be able to count beyond it. */
        const val MOST_MILLIS = 7L * 24 * 60 * 60 * 1000
        const val MOST_OUTPUT = 16L * 1024 * 1024
    }
}
