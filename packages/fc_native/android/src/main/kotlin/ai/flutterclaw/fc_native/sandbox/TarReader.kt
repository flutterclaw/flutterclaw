package ai.flutterclaw.fc_native.sandbox

import java.io.EOFException
import java.io.IOException
import java.io.InputStream

internal enum class TarKind { FILE, DIRECTORY, SYMLINK, HARD_LINK }

internal class TarEntry(
    val name: String,
    val kind: TarKind,
    val mode: Int,
    val size: Long,
    val linkTarget: String,
)

/**
 * Reads ustar archives with the extensions of PAX and GNU for long names, which is what
 * distributions publish. Everything else, such as devices, is an error and not skipped: an
 * archive with a surprise in it is not the one we expect.
 */
internal class TarReader(private val input: InputStream) {
    private val header = ByteArray(BLOCK)
    private var remaining = 0L
    private var padding = 0L

    /** The next entry, or null at the end. Its content is what [read] returns afterwards. */
    fun next(): TarEntry? {
        skipFully(remaining + padding)
        remaining = 0
        padding = 0
        var name: String? = null
        var link: String? = null
        var size: Long? = null
        while (true) {
            if (!readBlock() || header.all { it == 0.toByte() }) return null
            verifyChecksum()
            val length = size ?: number(124, 12)
            when (val type = header[156].toInt().toChar()) {
                'x' -> for ((key, value) in paxRecords(content(length))) {
                    when (key) {
                        "path" -> name = value
                        "linkpath" -> link = value
                        "size" -> size = value.toLongOrNull() ?: throw IOException("Bad size")
                    }
                }
                'g' -> content(length)
                'L' -> name = content(length).untilNul(0, length.toInt())
                'K' -> link = content(length).untilNul(0, length.toInt())
                else -> {
                    val kind = when (type) {
                        '0', '\u0000', '7' -> TarKind.FILE
                        '1' -> TarKind.HARD_LINK
                        '2' -> TarKind.SYMLINK
                        '5' -> TarKind.DIRECTORY
                        else -> throw IOException("Unexpected entry of the type $type")
                    }
                    remaining = if (kind == TarKind.FILE) length else 0
                    padding = paddingOf(remaining)
                    return TarEntry(
                        name ?: plainName(),
                        kind,
                        number(100, 8).toInt() and 0xFFF,
                        remaining,
                        link ?: header.untilNul(157, 100),
                    )
                }
            }
        }
    }

    /** Reads from the current entry, or returns -1 at its end. */
    fun read(buffer: ByteArray): Int {
        if (remaining == 0L) return -1
        val count = input.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
        if (count < 0) throw EOFException("The archive ends inside of a file")
        remaining -= count
        return count
    }

    private fun plainName(): String {
        val name = header.untilNul(0, 100)
        val isUstar = String(header, 257, 5, Charsets.US_ASCII) == "ustar"
        val prefix = if (isUstar && header[262] == 0.toByte()) header.untilNul(345, 155) else ""
        return if (prefix.isEmpty()) name else "$prefix/$name"
    }

    private fun content(length: Long): ByteArray {
        if (length !in 0..MOST_METADATA) throw IOException("Metadata of $length bytes")
        val bytes = ByteArray(length.toInt())
        readFully(bytes, bytes.size)
        skipFully(paddingOf(length))
        return bytes
    }

    private fun paxRecords(bytes: ByteArray): Map<String, String> = buildMap {
        var start = 0
        while (start < bytes.size) {
            val space = (start until bytes.size).firstOrNull { bytes[it] == ' '.code.toByte() }
                ?: throw IOException("Bad metadata")
            val length = String(bytes, start, space - start, Charsets.US_ASCII).toIntOrNull()
            if (length == null || length < 5 || start + length > bytes.size) {
                throw IOException("Bad metadata")
            }
            val record = String(bytes, space + 1, start + length - space - 2, Charsets.UTF_8)
            put(record.substringBefore('='), record.substringAfter('='))
            start += length
        }
    }

    private fun number(offset: Int, length: Int): Long {
        if (header[offset].toInt() and 0x80 != 0) {
            // GNU stores large numbers in base 256.
            var value = (header[offset].toLong() and 0x7F)
            for (index in 1 until length) {
                if (value > Long.MAX_VALUE shr 8) throw IOException("Bad number")
                value = (value shl 8) or (header[offset + index].toLong() and 0xFF)
            }
            return value
        }
        val text = header.untilNul(offset, length).trim()
        if (text.isEmpty()) return 0
        return text.toLongOrNull(8) ?: throw IOException("Bad number")
    }

    private fun verifyChecksum() {
        var sum = 0
        for (index in header.indices) {
            sum += if (index in 148..155) ' '.code else header[index].toInt() and 0xFF
        }
        if (number(148, 8) != sum.toLong()) throw IOException("The archive is damaged")
    }

    private fun readBlock(): Boolean {
        val first = input.read()
        if (first < 0) return false
        header[0] = first.toByte()
        readFully(header, BLOCK, from = 1)
        return true
    }

    private fun readFully(bytes: ByteArray, length: Int, from: Int = 0) {
        var offset = from
        while (offset < length) {
            val count = input.read(bytes, offset, length - offset)
            if (count < 0) throw EOFException("The archive is incomplete")
            offset += count
        }
    }

    private fun skipFully(count: Long) {
        var left = count
        while (left > 0) {
            val skipped = input.skip(left)
            if (skipped > 0) {
                left -= skipped
            } else {
                if (input.read() < 0) throw EOFException("The archive is incomplete")
                left--
            }
        }
    }

    private fun paddingOf(length: Long) = (BLOCK - length % BLOCK) % BLOCK

    private fun ByteArray.untilNul(offset: Int, length: Int): String {
        var end = offset
        while (end < offset + length && this[end] != 0.toByte()) end++
        return String(this, offset, end - offset, Charsets.UTF_8)
    }

    private companion object {
        const val BLOCK = 512
        const val MOST_METADATA = 1L shl 20
    }
}
