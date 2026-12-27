package ai.flutterclaw.fc_native.sandbox

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlin.random.Random
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DownloadTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val content = Random(1).nextBytes(300_000)
    private val requests = mutableListOf<String?>()

    /** Answers like a web server, or breaks off after [breakAfter] bytes. */
    private inner class Server(
        url: URL,
        private val body: ByteArray,
        private val breakAfter: Int? = null,
        private val supportsRanges: Boolean = true,
        private val status: Int = 200,
    ) : HttpURLConnection(url) {
        private var from = 0

        override fun connect() = Unit

        override fun disconnect() = Unit

        override fun usingProxy() = false

        override fun getResponseCode(): Int {
            val range = getRequestProperty("Range")
            requests += range
            if (range == null || !supportsRanges || status != 200) return status
            from = range.removePrefix("bytes=").removeSuffix("-").toInt()
            return 206
        }

        override fun getHeaderField(name: String) =
            if (name == "Content-Range") "bytes $from-${body.size - 1}/${body.size}" else null

        override fun getInputStream(): InputStream {
            val rest = body.copyOfRange(from, body.size)
            return ByteArrayInputStream(if (breakAfter == null) rest else rest.copyOf(breakAfter))
        }
    }

    private fun sha256(bytes: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun download(hash: String = sha256(content), connect: (URL) -> HttpURLConnection): File =
        Download(RemoteFile("https://example.org/a.tar.gz", content.size.toLong(), hash), folder.root, connect)
            .run(CancelSignal()) { _, _ -> }

    @Test
    fun `goes on where it stopped`() {
        assertFailsWith<IOException> { download { Server(it, content, breakAfter = 100_000) } }
        assertEquals(100_000, File(folder.root, "a.tar.gz.part").length())
        val file = download { Server(it, content) }
        assertContentEquals(content, file.readBytes())
        assertEquals(listOf(null, "bytes=100000-"), requests)
        assertFalse(File(folder.root, "a.tar.gz.part").exists())
    }

    @Test
    fun `starts over when the server cannot continue`() {
        assertFailsWith<IOException> { download { Server(it, content, breakAfter = 7) } }
        assertContentEquals(content, download { Server(it, content, supportsRanges = false) }.readBytes())
    }

    @Test
    fun `a complete file is not loaded again`() {
        download { Server(it, content) }
        download { error("no request expected") }
    }

    @Test
    fun `a wrong file is refused and not kept`() {
        val other = Random(2).nextBytes(content.size)
        assertFailsWith<IOException> { download { Server(it, other) } }
        assertEquals(2, requests.size)
        assertTrue(folder.root.list()!!.isEmpty())
    }

    @Test
    fun `a wrong beginning costs one more download`() {
        File(folder.root, "a.tar.gz.part").writeBytes(ByteArray(1000))
        assertContentEquals(content, download { Server(it, content) }.readBytes())
        assertEquals(listOf("bytes=1000-", null), requests)
    }

    @Test
    fun `an answer that never ends is cut off`() {
        val endless = object : InputStream() {
            override fun read() = 0

            override fun read(buffer: ByteArray, offset: Int, length: Int) = length
        }
        assertFailsWith<IOException> {
            download { url ->
                object : HttpURLConnection(url) {
                    override fun connect() = Unit

                    override fun disconnect() = Unit

                    override fun usingProxy() = false

                    override fun getResponseCode() = 200

                    override fun getInputStream() = endless
                }
            }
        }
    }

    @Test
    fun `errors of the server are reported`() {
        val error = assertFailsWith<IOException> { download { Server(it, content, status = 503) } }
        assertEquals("example.org answered with 503", error.message)
    }
}
