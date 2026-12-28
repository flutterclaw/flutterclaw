package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.IOException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException

/** What [Installer] does right now. The names go to Dart. */
internal enum class InstallStage(val id: String) {
    DOWNLOAD("download"),
    VERIFY("verify"),
    UNPACK("unpack"),
    PACKAGES("packages"),
    CHECK("check"),
}

internal fun interface InstallListener {
    /** [total] is 0 when it is not known. */
    fun onProgress(stage: InstallStage, done: Long, total: Long)
}

/** Passes on whole percents only, so that a fast network does not flood the app with events. */
internal class WholePercents(private val listener: InstallListener) : InstallListener {
    private var last: Pair<InstallStage, Long>? = null

    override fun onProgress(stage: InstallStage, done: Long, total: Long) {
        val step = stage to if (total > 0) done * 100 / total else 0
        if (step == last) return
        last = step
        listener.onProgress(stage, done, total)
    }
}

/** Settings that only the tests on a computer change. */
internal class InstallEnvironment(
    val variables: Map<String, String> = emptyMap(),
    val prepare: (root: File) -> Unit = {},
)

/** Builds a new system next to the current one and switches to it when it works. */
internal class Installer(
    private val files: SandboxFiles,
    private val host: SandboxHost,
    private val image: SystemImage,
) {
    fun run(cancel: CancelSignal, listener: InstallListener): InstalledSystem {
        if (files.usableSpace < SystemImage.NEEDED_SPACE) {
            throw NoSpaceException("Needs ${SystemImage.NEEDED_SPACE / 1024 / 1024} MB of free storage")
        }
        return try {
            install(cancel, listener)
        } catch (error: IOException) {
            throw explained(error)
        }
    }

    /** What went wrong may only be that something else has filled the storage meanwhile. */
    private fun explained(error: IOException) =
        if (error is CancelledException || files.usableSpace >= NOTHING_LEFT) error else NoSpaceException(error.message)

    private fun install(cancel: CancelSignal, listener: InstallListener): InstalledSystem {
        val archive = Download(image.archive, files.download).run(
            cancel,
            onVerify = { listener.onProgress(InstallStage.VERIFY, 0, 0) },
        ) { done, total -> listener.onProgress(InstallStage.DOWNLOAD, done, total) }

        files.scratch.prepare(host.dnsServers())
        val system = InstalledSystem(image.version, files.newRoot(image.version))
        try {
            archive.inputStream().use { input ->
                Unpacker(system.root).unpack(input, cancel) { read ->
                    listener.onProgress(InstallStage.UNPACK, read, image.archive.size)
                }
            }
            Guest.addPlaces(system.root)
            File(system.root, "etc/gitconfig").writeText(GIT_CONFIG)
            host.environment.prepare(system.root)
            addPackages(system, cancel, listener)
            check(system, cancel, listener)
            cancel.throwIfCancelled()
            sync()
            files.setCurrent(system)
        } catch (error: IOException) {
            // Before the space of the new system is free again.
            val reason = explained(error)
            SandboxFiles.deleteTree(system.root.toPath())
            throw reason
        }
        SandboxFiles.deleteTree(files.download.toPath())
        return system
    }

    /** Without it, a phone that loses its power now may start with a system of empty files. */
    private fun sync() {
        try {
            ProcessBuilder("sync").start().waitFor()
        } catch (_: IOException) {
            // Then it is as safe as any other file.
        }
    }

    private fun addPackages(system: InstalledSystem, cancel: CancelSignal, listener: InstallListener) {
        listener.onProgress(InstallStage.PACKAGES, 0, 0)
        // Lines such as "( 3/51) Installing bash (5.3.9-r2)".
        val counter = Regex("""\(\s*(\d+)/(\d+)\) """)
        val arguments = listOf("/sbin/apk", "add", "--no-cache", "--no-progress") + SystemImage.PACKAGES
        val exit = execute(system, arguments, cancel) { line ->
            counter.find(line)?.destructured?.let { (done, total) ->
                listener.onProgress(InstallStage.PACKAGES, done.toLong(), total.toLong())
            }
        }
        if (exit.code != 0) throw IOException("Installing the packages failed: ${exit.lastLines()}")
    }

    /** Decides about `ready`: only a system that can do what agents ask of it is one. */
    private fun check(system: InstalledSystem, cancel: CancelSignal, listener: InstallListener) {
        listener.onProgress(InstallStage.CHECK, 0, 0)
        val exit = execute(system, listOf(Guest.BASH, "-lc", Conformance.SCRIPT), cancel) {}
        val lastLine = String(exit.output).trim().lines().last()
        if (exit.code != 0 || lastLine != Conformance.PASSED) {
            throw IOException("The new system does not work: ${exit.lastLines()}")
        }
    }

    private fun execute(
        system: InstalledSystem,
        arguments: List<String>,
        cancel: CancelSignal,
        onLine: (String) -> Unit,
    ): GuestExit {
        val gone = CompletableFuture<GuestExit>()
        val listener = object : GuestListener {
            private val line = StringBuilder()
            private lateinit var exit: GuestExit

            override fun onOutput(bytes: ByteArray) {
                line.append(String(bytes))
                while (true) {
                    val end = line.indexOf("\n")
                    if (end < 0) return
                    onLine(line.substring(0, end))
                    line.delete(0, end + 1)
                }
            }

            override fun onExit(exit: GuestExit) {
                this.exit = exit
            }

            // Nothing may still write to the system when it is declared ready or deleted.
            override fun onGone() {
                gone.complete(exit)
            }
        }
        val process = GuestProcess.start(
            name = "install",
            command = Guest(host.proot, system.root, files.scratch).bare(arguments, host.environment.variables),
            stdin = null,
            limits = GuestProcess.Limits(PACKAGES_TIMEOUT_MILLIS, 64 * 1024),
            listener = listener,
        )
        return cancel.interruptible(process::stop) {
            try {
                gone.get()
            } catch (error: ExecutionException) {
                throw IOException(error.cause)
            }
        }.also { cancel.throwIfCancelled() }
    }

    private fun GuestExit.lastLines() =
        "code $code, ${String(output).trim().lines().takeLast(5).joinToString(" | ")}"

    private companion object {
        /**
         * Git links a new object to its name and deletes the old name. PRoot's stand-in for hard
         * links leaves files behind that make `rm -r` on such a repository report errors.
         */
        const val GIT_CONFIG = "[core]\n\tcreateObject = rename\n"

        const val PACKAGES_TIMEOUT_MILLIS = 15L * 60 * 1000

        /** Android stops apps from writing somewhat before the storage is full. */
        const val NOTHING_LEFT = 8L * 1024 * 1024
    }
}
