package ai.flutterclaw.fc_native.sandbox

import android.annotation.SuppressLint
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.DirectoryIteratorException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.attribute.BasicFileAttributes
import java.nio.file.attribute.PosixFilePermissions
import java.util.UUID

/** A Linux system on disk. */
internal data class InstalledSystem(val version: String, val root: File) {
    /** Whether the parts that every command needs are still there, and not empty after a power failure. */
    val isIntact get() = NEEDED.map { File(root, it).toPath() }
        .all { Files.exists(it, NOFOLLOW_LINKS) && !(Files.isRegularFile(it, NOFOLLOW_LINKS) && Files.size(it) == 0L) }

    private companion object {
        val NEEDED = listOf("bin/busybox", "bin/sh", "bin/bash", "lib/apk/db/installed", "tmp")
    }
}

/**
 * Where the sandbox lives:
 *
 * ```
 * current            version and directory of the system in use
 * system/<name>/     one directory per installation, never renamed
 * download/          the archive, also half of it
 * home/, run/        see [Scratch]
 * ```
 *
 * A system counts only once [current] names it, and that file is replaced in one step. An
 * installation that was interrupted therefore leaves a directory that nobody looks at. Its
 * directory cannot get its final name afterwards, because links that stand in for hard links
 * contain the full path.
 */
internal class SandboxFiles(
    private val base: File,
    @SuppressLint("UsableSpace") private val spaceAt: (File) -> Long = { it.usableSpace },
) {
    private val pointer = File(base, "current")
    private val systems = File(base, "system")
    val download = File(base, "download")
    val scratch = Scratch(base)

    /** What is free without asking Android to clear the caches of other apps. */
    val usableSpace: Long
        get() {
            base.mkdirs()
            return spaceAt(base)
        }

    fun current(): InstalledSystem? {
        val lines = try {
            pointer.readLines()
        } catch (_: IOException) {
            return null
        }
        if (lines.size < 2) return null
        return InstalledSystem(lines[0], File(systems, lines[1]))
    }

    fun newRoot(version: String): File {
        var number = 1
        while (true) {
            val root = File(systems, "$version.$number")
            if (!root.exists()) return root
            number++
        }
    }

    fun setCurrent(system: InstalledSystem) {
        val next = File(base, "current.new")
        FileOutputStream(next).use { out ->
            out.write("${system.version}\n${system.root.name}\n".toByteArray())
            out.fd.sync()
        }
        if (!next.renameTo(pointer)) throw IOException("Cannot store the version of the sandbox")
    }

    /** Deletes every system that is neither current nor in [used]. */
    fun deleteUnused(used: Set<File>) {
        val current = current()?.root
        systems.listFiles()?.filter { it != current && it !in used }?.forEach { deleteTree(it.toPath()) }
    }

    fun deleteEverything() = deleteTree(base.toPath())

    fun sizeOnDisk(): Long = sizeOf(base.toPath())

    companion object {
        private val ALL = PosixFilePermissions.fromString("rwx------")

        /** Linux takes 4096 bytes, and one name can have 255. */
        private const val LONG_PATH = 2000

        /**
         * Never follows a link: a command can create one that leads to files of the app.
         *
         * A command can also nest directories until their path is longer than the system takes.
         * Those that lie deep are therefore moved up to [path] first.
         */
        fun deleteTree(path: Path) {
            if (!Files.isDirectory(path, NOFOLLOW_LINKS)) {
                Files.deleteIfExists(path)
                return
            }
            // The one to empty next is the last. It is looked at again when those in it are gone.
            val open = ArrayDeque(listOf(path))
            while (open.isNotEmpty()) {
                val directory = open.last()
                val inner = deleteFiles(directory)
                if (inner.isEmpty()) {
                    Files.deleteIfExists(directory)
                    open.removeLast()
                } else if (directory == path || "$directory".toByteArray().size < LONG_PATH) {
                    open += inner
                } else {
                    for (child in inner) {
                        // Without the right to write, a directory cannot change its place.
                        Files.setPosixFilePermissions(child, ALL)
                        Files.move(child, path.resolve("deep-${UUID.randomUUID()}"))
                    }
                }
            }
        }

        /** Returns the directories that are left in [directory]. */
        private fun deleteFiles(directory: Path): List<Path> {
            Files.setPosixFilePermissions(directory, ALL)
            return Files.newDirectoryStream(directory).use { children ->
                children.filter { child ->
                    val isDirectory = Files.isDirectory(child, NOFOLLOW_LINKS)
                    if (!isDirectory) Files.deleteIfExists(child)
                    isDirectory
                }
            }
        }

        /** What cannot be read counts nothing. */
        private fun sizeOf(path: Path): Long {
            var size = 0L
            val waiting = ArrayDeque(listOf(path))
            while (waiting.isNotEmpty()) {
                val next = waiting.removeLast()
                try {
                    val attributes = Files.readAttributes(next, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
                    if (attributes.isDirectory) {
                        Files.newDirectoryStream(next).use { waiting += it }
                    } else {
                        size += attributes.size()
                    }
                } catch (_: IOException) {
                    // Gone since its directory was listed, or a command made it unreadable.
                } catch (_: DirectoryIteratorException) {
                    // The same, in the middle of it.
                }
            }
            return size
        }
    }
}
