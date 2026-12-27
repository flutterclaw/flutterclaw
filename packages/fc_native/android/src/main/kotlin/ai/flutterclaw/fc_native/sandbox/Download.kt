package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** A file on a server that must have exactly this size and content. */
internal class RemoteFile(val url: String, val size: Long, val sha256: String) {
    val name get() = url.substringAfterLast('/')
}

/**
 * Downloads [file] into [directory] and returns it once its hash is right.
 *
 * An interrupted download stays as `.part` and goes on where it stopped, also after the process
 * died. Because the hash is checked over the whole file, a server that changed it in between can
 * only cause a second download, never a mix of two versions.
 */
internal class Download(
    private val file: RemoteFile,
    private val directory: File,
    private val connect: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
) {
    private val target = File(directory, file.name)
    private val part = File(directory, "${file.name}.part")

    fun run(
        cancel: CancelSignal,
        onVerify: () -> Unit = {},
        onProgress: (done: Long, total: Long) -> Unit,
    ): File {
        directory.mkdirs()
        if (target.length() == file.size && hash(target) == file.sha256) return target
        target.delete()
        repeat(ATTEMPTS) { attempt ->
            if (part.length() < file.size) fetch(cancel, onProgress)
            cancel.throwIfCancelled()
            onVerify()
            if (part.length() == file.size && hash(part) == file.sha256) {
                if (!part.renameTo(target)) throw IOException("Cannot store ${file.name}")
                return target
            }
            // Whatever is in it is wrong, so there is nothing to continue from.
            part.delete()
            if (attempt == ATTEMPTS - 1) throw IOException("${file.name} is not the expected file")
        }
        error("unreachable")
    }

    private fun fetch(cancel: CancelSignal, onProgress: (Long, Long) -> Unit) {
        val connection = connect(URL(file.url))
        cancel.interruptible(connection::disconnect) { receive(connection, cancel, onProgress) }
    }

    private fun receive(
        connection: HttpURLConnection,
        cancel: CancelSignal,
        onProgress: (Long, Long) -> Unit,
    ) {
        val have = part.length()
        cancel.throwIfCancelled()
        try {
            connection.connectTimeout = 20_000
            connection.readTimeout = 30_000
            // The bytes themselves count here, not what a server might compress on the way.
            connection.setRequestProperty("Accept-Encoding", "identity")
            if (have > 0) connection.setRequestProperty("Range", "bytes=$have-")
            val code = connection.responseCode
            val continues = code == HttpURLConnection.HTTP_PARTIAL && have > 0 &&
                connection.getHeaderField("Content-Range")?.startsWith("bytes $have-") == true
            if (!continues && code != HttpURLConnection.HTTP_OK) {
                throw IOException("${connection.url.host} answered with $code")
            }
            var done = if (continues) have else 0
            FileOutputStream(part, continues).use { out ->
                connection.inputStream.use { input ->
                    val buffer = ByteArray(64 * 1024)
                    onProgress(done, file.size)
                    while (true) {
                        cancel.throwIfCancelled()
                        val count = input.read(buffer)
                        if (count < 0) break
                        done += count
                        if (done > file.size) break
                        out.write(buffer, 0, count)
                        onProgress(done, file.size)
                    }
                }
                out.fd.sync()
            }
            if (done < file.size) throw IOException("The connection ended after $done of ${file.size} bytes")
        } finally {
            connection.disconnect()
        }
    }

    private fun hash(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private companion object {
        const val ATTEMPTS = 2
    }
}
