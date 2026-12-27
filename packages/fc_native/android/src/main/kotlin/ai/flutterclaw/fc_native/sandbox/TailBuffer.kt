package ai.flutterclaw.fc_native.sandbox

/** Keeps the last [limit] bytes written to it. Grows as needed, so that `echo hi` stays cheap. */
internal class TailBuffer(private val limit: Int) {
    private var bytes = ByteArray(minOf(limit, 4096))
    private var start = 0
    private var size = 0

    var wasTruncated = false
        private set

    fun add(chunk: ByteArray, count: Int) {
        if (count == 0) return
        if (count >= limit) {
            wasTruncated = wasTruncated || size > 0 || count > limit
            if (bytes.size < limit) bytes = ByteArray(limit)
            chunk.copyInto(bytes, 0, count - limit, count)
            start = 0
            size = limit
            return
        }
        if (size + count > bytes.size && bytes.size < limit) grow(size + count)
        val overflow = size + count - bytes.size
        if (overflow > 0) {
            wasTruncated = true
            start = (start + overflow) % bytes.size
            size -= overflow
        }
        val end = (start + size) % bytes.size
        val first = minOf(count, bytes.size - end)
        chunk.copyInto(bytes, end, 0, first)
        chunk.copyInto(bytes, 0, first, count)
        size += count
    }

    /**
     * What is left, without the pieces of a UTF-8 character that a cut left at an edge.
     * Whatever is not UTF-8 stays as it is.
     */
    fun toByteArray(wasCutAtEnd: Boolean): ByteArray {
        val out = ByteArray(size)
        val first = minOf(size, bytes.size - start)
        bytes.copyInto(out, 0, start, start + first)
        bytes.copyInto(out, first, 0, size - first)
        val from = if (wasTruncated) leadingFragment(out) else 0
        val to = if (wasCutAtEnd) out.size - trailingFragment(out, from) else out.size
        return if (from == 0 && to == out.size) out else out.copyOfRange(from, to)
    }

    private fun grow(needed: Int) {
        val grown = ByteArray(minOf(limit, maxOf(needed, minOf(limit, bytes.size * 2))))
        val first = minOf(size, bytes.size - start)
        bytes.copyInto(grown, 0, start, start + first)
        bytes.copyInto(grown, first, 0, size - first)
        bytes = grown
        start = 0
    }

    private companion object {
        fun isContinuation(byte: Byte) = byte.toInt() and 0xC0 == 0x80

        fun leadingFragment(data: ByteArray): Int {
            var index = 0
            while (index < minOf(3, data.size) && isContinuation(data[index])) index++
            // Four or more in a row are no character of ours to repair.
            return if (index < data.size && isContinuation(data[index])) 0 else index
        }

        fun trailingFragment(data: ByteArray, from: Int): Int {
            var length = 1
            while (length <= minOf(4, data.size - from)) {
                val byte = data[data.size - length]
                if (!isContinuation(byte)) {
                    val lead = byte.toInt() and 0xFF
                    val wanted = when {
                        lead >= 0xF0 -> 4
                        lead >= 0xE0 -> 3
                        lead >= 0xC0 -> 2
                        else -> 1
                    }
                    return if (wanted > length) length else 0
                }
                length++
            }
            return 0
        }
    }
}
