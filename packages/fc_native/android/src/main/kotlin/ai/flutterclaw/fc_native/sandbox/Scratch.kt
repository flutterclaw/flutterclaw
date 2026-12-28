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
import java.security.MessageDigest

/** The directories that commands of one owner see and those of others do not. */
internal class OwnPlaces(val home: File, val temporary: File, val sharedMemory: File) {
    val all = listOf(home, temporary, sharedMemory)
}

/**
 * What commands see and need besides the system itself:
 *
 * ```
 * home/<owner>/root/     /root of one owner, for all versions of the system
 * run/own/<owner>/tmp/   its /tmp
 * run/own/<owner>/shm/   its /dev/shm
 * run/bound/             single files that take the place of those of the phone
 * run/scripts/           scripts that are too long for an argument
 * run/proot/             temporary files of PRoot
 * ```
 *
 * An owner is an agent, or a machine that borrows the phone. Its name comes from outside and
 * could be anything, so a hash of it stands for it here: it leads to no other directory, and no
 * two owners have the same.
 *
 * PRoot follows links when it starts. A command that could replace `/root` by a link to files of
 * the app would show those files to the next command. Therefore nobody can write to the
 * directories right above what is shown, and a link in them is replaced instead of followed. They
 * are opened only to put something new into them. Each owner has its own, so that nobody finds
 * its own open because another one starts at that moment.
 *
 * What is in `run/own` lasts as long as the process of the app, because no command outlives it. So
 * `/tmp` is empty after a new start, as on any computer, and nothing in it is still in use.
 */
internal class Scratch(base: File) {
    private val homes = File(base, "home")
    private val own = File(base, "run/own")
    private val bound = File(base, "run/bound")
    private val scripts = File(base, "run/scripts")
    private var isClean = false

    val temporary = File(base, "run/proot")
    val resolvers = File(bound, "resolv.conf")

    /** The stand-in for a file below `/proc`, one of [ProcFiles]. */
    fun procFile(name: String) = File(bound, name)

    fun placesOf(owner: String): OwnPlaces {
        val name = nameOf(owner)
        return OwnPlaces(
            home = File(homes, "$name/root"),
            temporary = File(own, "$name/tmp"),
            sharedMemory = File(own, "$name/shm"),
        )
    }

    /** Everything that [Guest] shows to a command of [owner] must exist before it starts. */
    @Synchronized
    fun prepare(dnsServers: List<String>, owner: String): OwnPlaces {
        prepare(dnsServers)
        return placesOf(owner).also { places -> places.all.forEach(::keepDirectory) }
    }

    /** The part of it that belongs to nobody. */
    @Synchronized
    fun prepare(dnsServers: List<String>) {
        if (!isClean) {
            // Left behind by commands of a process that is gone.
            for (directory in listOf(own, scripts, temporary)) SandboxFiles.deleteTree(directory.toPath())
            isClean = true
        }
        scripts.mkdirs()
        temporary.mkdirs()
        for ((name, content) in ProcFiles.CONTENTS) keepFile(procFile(name), content)
        // Without a network the last servers stay.
        if (dnsServers.isNotEmpty() || !Files.isRegularFile(resolvers.toPath(), NOFOLLOW_LINKS)) {
            keepFile(resolvers, dnsServers.joinToString("") { "nameserver $it\n" })
        }
        close(bound)
    }

    /**
     * Deletes what [owner] has, none of whose commands may run any more. When it is interrupted,
     * it can be called again.
     */
    @Synchronized
    fun forget(owner: String) {
        for (above in placesOf(owner).all.map { it.parentFile!! }.distinct()) {
            SandboxFiles.deleteTree(above.toPath())
        }
    }

    /** A file for a script that is too long for an argument. Whoever asks for it deletes it. */
    fun store(script: ByteArray): File =
        File.createTempFile("script-", ".sh", scripts).apply { writeBytes(script) }

    /**
     * Makes [directory] the home of [owner], or a directory [name] in it if it is in use already.
     * If it fails, nothing in [directory] is lost.
     */
    @Synchronized
    fun adoptHome(directory: File, owner: String, name: String) {
        val home = placesOf(owner).home
        keepDirectory(home)
        // A directory that nobody may write to cannot get another parent.
        allowOwner(directory.toPath(), OWNER_ALL)
        if (home.list()?.isEmpty() == true) {
            change(home.parentFile!!) {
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
        close(directory.parentFile!!)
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
            close(directory)
        }
    }

    /** Also what is closed already: the process can have been killed while it was open. */
    private fun close(directory: File) {
        Files.setPosixFilePermissions(directory.toPath(), CLOSED)
    }

    private fun allowOwner(path: Path, wanted: Set<PosixFilePermission>) {
        val permissions = Files.getPosixFilePermissions(path, NOFOLLOW_LINKS)
        if (!permissions.containsAll(wanted)) Files.setPosixFilePermissions(path, permissions + wanted)
    }

    /** Sixteen bytes of a hash: short, because the path of a socket has only 108 of them. */
    private fun nameOf(owner: String) = MessageDigest.getInstance("SHA-256").digest(owner.toByteArray())
        .take(16).joinToString("") { "%02x".format(it) }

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
