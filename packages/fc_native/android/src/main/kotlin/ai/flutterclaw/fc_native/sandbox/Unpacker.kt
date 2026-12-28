package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.PosixFilePermission
import java.util.zip.GZIPInputStream

/**
 * Unpacks a `.tar.gz` below [root].
 *
 * Nothing is ever written outside of [root]: names that leave it are an error, and so is a name
 * that leads through a symbolic link, because the link could point anywhere on the phone.
 * Links themselves may point outside; inside of the sandbox they are resolved against its root.
 */
internal class Unpacker(root: File) {
    private val root: Path = root.toPath().toAbsolutePath().normalize()
    private val directoryModes = LinkedHashMap<Path, Int>()

    /** [onRead] gets the number of bytes read from [archive] so far. */
    fun unpack(archive: InputStream, cancel: CancelSignal = CancelSignal(), onRead: (Long) -> Unit = {}) {
        val counted = CountingStream(archive)
        val reader = TarReader(GZIPInputStream(counted, BUFFER).buffered(BUFFER))
        val buffer = ByteArray(BUFFER)
        Files.createDirectories(root)
        while (true) {
            cancel.throwIfCancelled()
            val entry = reader.next() ?: break
            write(entry, reader, buffer)
            onRead(counted.count)
        }
        // Last, because a directory without the right to write could not be filled.
        for ((path, mode) in directoryModes.entries.reversed()) setMode(path, mode)
    }

    private fun write(entry: TarEntry, reader: TarReader, buffer: ByteArray) {
        val path = resolve(entry.name)
        if (path == root) {
            if (entry.kind != TarKind.DIRECTORY) throw IOException("Bad name: ${entry.name}")
            return
        }
        Files.createDirectories(path.parent)
        when (entry.kind) {
            TarKind.DIRECTORY -> {
                if (!Files.isDirectory(path, NOFOLLOW_LINKS)) Files.createDirectory(path)
                setMode(path, OWNER_ALL)
                directoryModes[path] = entry.mode
            }
            TarKind.SYMLINK -> {
                if (entry.linkTarget.isEmpty()) throw IOException("Empty link: ${entry.name}")
                makeRoom(path)
                Files.createSymbolicLink(path, path.fileSystem.getPath(entry.linkTarget))
            }
            TarKind.HARD_LINK -> {
                val target = resolve(entry.linkTarget)
                if (!Files.isRegularFile(target, NOFOLLOW_LINKS)) {
                    throw IOException("${entry.name} links to something that is not a file")
                }
                makeRoom(path)
                link(target, path)
            }
            TarKind.FILE -> {
                makeRoom(path)
                Files.newOutputStream(path).use { out ->
                    while (true) {
                        val count = reader.read(buffer)
                        if (count < 0) break
                        out.write(buffer, 0, count)
                    }
                }
                setMode(path, entry.mode)
            }
        }
    }

    /** Android does not let apps create hard links, so there the content exists twice. */
    private fun link(target: Path, path: Path) {
        try {
            Files.createLink(path, target)
        } catch (_: IOException) {
            Files.copy(target, path, StandardCopyOption.COPY_ATTRIBUTES)
        } catch (_: UnsupportedOperationException) {
            Files.copy(target, path, StandardCopyOption.COPY_ATTRIBUTES)
        }
    }

    private fun resolve(name: String): Path {
        if (name.isEmpty() || name.startsWith("/") || '\u0000' in name) throw IOException("Bad name: $name")
        var path = root
        val parts = name.split('/').filter { it.isNotEmpty() && it != "." }
        for ((index, part) in parts.withIndex()) {
            if (part == "..") throw IOException("Bad name: $name")
            path = path.resolve(part)
            if (index < parts.lastIndex && Files.isSymbolicLink(path)) {
                throw IOException("$name leads through a link")
            }
        }
        return path
    }

    private fun makeRoom(path: Path) {
        if (Files.isDirectory(path, NOFOLLOW_LINKS)) throw IOException("$path is a directory")
        Files.deleteIfExists(path)
    }

    private fun setMode(path: Path, mode: Int) {
        // PRoot plays root without having its rights, so the owner can always read and write.
        val usable = mode or if (Files.isDirectory(path, NOFOLLOW_LINKS)) OWNER_ALL else OWNER_READ_WRITE
        val permissions = PERMISSIONS.filterIndexed { bit, _ -> usable and (0x100 shr bit) != 0 }
        Files.setPosixFilePermissions(path, permissions.toSet())
    }

    private class CountingStream(private val input: InputStream) : InputStream() {
        var count = 0L
            private set

        override fun read(): Int = input.read().also { if (it >= 0) count++ }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
            input.read(buffer, offset, length).also { if (it > 0) count += it }

        override fun close() = input.close()
    }

    private companion object {
        const val BUFFER = 64 * 1024
        const val OWNER_ALL = 0x1C0
        const val OWNER_READ_WRITE = 0x180

        /** From the highest bit of `rwxrwxrwx` to the lowest. */
        val PERMISSIONS = listOf(
            PosixFilePermission.OWNER_READ,
            PosixFilePermission.OWNER_WRITE,
            PosixFilePermission.OWNER_EXECUTE,
            PosixFilePermission.GROUP_READ,
            PosixFilePermission.GROUP_WRITE,
            PosixFilePermission.GROUP_EXECUTE,
            PosixFilePermission.OTHERS_READ,
            PosixFilePermission.OTHERS_WRITE,
            PosixFilePermission.OTHERS_EXECUTE,
        )
    }
}

/** The user stopped the installation. */
internal class CancelledException : IOException("cancelled")

/** The storage of the phone is full, or too full to begin. */
internal class NoSpaceException(message: String?) : IOException(message)
