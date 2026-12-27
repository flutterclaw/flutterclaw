package ai.flutterclaw.fc_native.sandbox

import android.annotation.SuppressLint
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.attribute.BasicFileAttributes
import java.nio.file.attribute.PosixFilePermissions

/** A Linux system on disk. */
internal data class InstalledSystem(val version: String, val root: File) {
    /** Whether the parts that every command needs are still there. */
    val isIntact get() = NEEDED.all { Files.exists(File(root, it).toPath(), NOFOLLOW_LINKS) }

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
internal class SandboxFiles(private val base: File) {
    private val pointer = File(base, "current")
    private val systems = File(base, "system")
    val download = File(base, "download")
    val scratch = Scratch(base)

    /** What is free without asking Android to clear the caches of other apps. */
    val usableSpace: Long
        @SuppressLint("UsableSpace")
        get() {
            base.mkdirs()
            return base.usableSpace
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

        /** Never follows a link: a command can create one that leads to files of the app. */
        fun deleteTree(path: Path) {
            if (Files.isDirectory(path, NOFOLLOW_LINKS)) {
                Files.setPosixFilePermissions(path, ALL)
                Files.newDirectoryStream(path).use { children -> children.forEach(::deleteTree) }
            }
            Files.deleteIfExists(path)
        }

        private fun sizeOf(path: Path): Long {
            val attributes = try {
                Files.readAttributes(path, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
            } catch (_: IOException) {
                return 0  // Gone since its directory was listed.
            }
            if (!attributes.isDirectory) return attributes.size()
            return try {
                Files.newDirectoryStream(path).use { children -> children.sumOf(::sizeOf) }
            } catch (_: IOException) {
                0  // A command made it unreadable.
            }
        }
    }
}
