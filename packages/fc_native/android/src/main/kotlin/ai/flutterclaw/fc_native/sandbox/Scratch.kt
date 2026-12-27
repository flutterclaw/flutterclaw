package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.StandardOpenOption.TRUNCATE_EXISTING
import java.nio.file.StandardOpenOption.WRITE
import java.nio.file.attribute.PosixFilePermission
import java.nio.file.attribute.PosixFilePermission.OWNER_READ
import java.nio.file.attribute.PosixFilePermission.OWNER_WRITE
import java.nio.file.attribute.PosixFilePermissions

/**
 * What commands see and need besides the system itself:
 *
 * ```
 * home/root/         /root, shared by all versions of the system
 * run/bound/         single files that take the place of those of the phone
 * run/bound/shm/     /dev/shm
 * run/scripts/       scripts that are too long for an argument
 * run/proot/         temporary files of PRoot
 * ```
 *
 * PRoot follows links when it starts. A command that could replace `/root` by a link to files of
 * the app would show those files to the next command. Therefore nobody can write to `home` and
 * `bound`, the directories right above, and a link in them is replaced instead of followed.
 */
internal class Scratch(base: File) {
    private val closedHome = File(base, "home")
    private val bound = File(base, "run/bound")
    private val scripts = File(base, "run/scripts")
    private var isClean = false

    val home = File(closedHome, "root")
    val sharedMemory = File(bound, "shm")
    val temporary = File(base, "run/proot")
    val resolvers = File(bound, "resolv.conf")

    /** The stand-in for a file below `/proc`, one of [ProcFiles]. */
    fun procFile(name: String) = File(bound, name)

    /** Everything that [Guest] shows must exist before a command starts. */
    @Synchronized
    fun prepare(dnsServers: List<String>) {
        for (directory in listOf(scripts, temporary)) {
            // Left behind by commands of a process that was killed.
            if (!isClean) SandboxFiles.deleteTree(directory.toPath())
            directory.mkdirs()
        }
        isClean = true
        keepDirectory(home)
        keepDirectory(sharedMemory)
        for ((name, content) in ProcFiles.CONTENTS) keepFile(procFile(name), content)
        // Without a network the last servers stay.
        if (dnsServers.isNotEmpty() || !Files.isRegularFile(resolvers.toPath(), NOFOLLOW_LINKS)) {
            keepFile(resolvers, dnsServers.joinToString("") { "nameserver $it\n" })
        }
        // Open only if the process was killed at the wrong moment.
        for (directory in listOf(closedHome, bound)) Files.setPosixFilePermissions(directory.toPath(), CLOSED)
    }

    /** A file for a script that is too long for an argument. Whoever asks for it deletes it. */
    fun store(script: ByteArray): File =
        File.createTempFile("script-", ".sh", scripts).apply { writeBytes(script) }

    /**
     * Makes [directory] the home, or a directory [name] in the home if that is in use already.
     * If it fails, nothing in [directory] is lost.
     */
    @Synchronized
    fun adoptHome(directory: File, name: String) {
        keepDirectory(home)
        // A directory that nobody may write to cannot get another parent.
        allowOwner(directory.toPath(), OWNER_ALL)
        if (home.list()?.isEmpty() == true) {
            change(closedHome) {
                Files.delete(home.toPath())
                Files.move(directory.toPath(), home.toPath())
            }
        } else {
            Files.move(directory.toPath(), File(home, name).toPath())
        }
    }

    private fun keepDirectory(directory: File) {
        val path = directory.toPath()
        if (!Files.isDirectory(path, NOFOLLOW_LINKS)) {
            change(directory.parentFile!!) {
                Files.deleteIfExists(path)
                Files.createDirectory(path)
            }
        }
        // Root can always enter a directory, but PRoot only plays root.
        allowOwner(path, OWNER_ALL)
    }

    private fun keepFile(file: File, content: String) {
        val path = file.toPath()
        val bytes = content.toByteArray()
        if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) {
            change(file.parentFile!!) {
                SandboxFiles.deleteTree(path)
                Files.write(path, bytes)
            }
            return
        }
        allowOwner(path, OWNER_READ_WRITE)
        // Commands can write to it. The size comes first, because it could be anything by now.
        if (Files.size(path) != bytes.size.toLong() || !Files.readAllBytes(path).contentEquals(bytes)) {
            Files.write(path, bytes, WRITE, TRUNCATE_EXISTING, NOFOLLOW_LINKS)
        }
    }

    /** Opens [directory], which is closed otherwise, for as long as [block] runs. */
    private inline fun change(directory: File, block: () -> Unit) {
        directory.mkdirs()
        Files.setPosixFilePermissions(directory.toPath(), OWNER_ALL)
        try {
            block()
        } finally {
            Files.setPosixFilePermissions(directory.toPath(), CLOSED)
        }
    }

    private fun allowOwner(path: Path, wanted: Set<PosixFilePermission>) {
        val permissions = Files.getPosixFilePermissions(path, NOFOLLOW_LINKS)
        if (!permissions.containsAll(wanted)) Files.setPosixFilePermissions(path, permissions + wanted)
    }

    private companion object {
        val OWNER_ALL = PosixFilePermissions.fromString("rwx------")!!
        val OWNER_READ_WRITE = setOf(OWNER_READ, OWNER_WRITE)
        val CLOSED = PosixFilePermissions.fromString("r-x------")!!
    }
}

/** Stand-ins for files below `/proc` that an app may not read. They say nothing real. */
internal object ProcFiles {
    val CONTENTS = mapOf(
        "loadavg" to "0.00 0.00 0.00 1/1 1\n",
        "stat" to "cpu  0 0 0 0 0 0 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0 0 0\nintr 0\nctxt 0\nbtime 0\n" +
            "processes 1\nprocs_running 1\nprocs_blocked 0\n",
        "uptime" to "0.00 0.00\n",
        "version" to "Linux version 5.10.0 (sandbox) #1 SMP PREEMPT\n",
    )
}
