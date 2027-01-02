package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.PhoneTest
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.fakes.RoboCursor

class ShareReaderTest : PhoneTest() {
    private val shares = File(application.cacheDir, "shares")
    private val reader = ShareReader(application, shares)

    private fun offer(address: String, content: InputStream): Uri {
        val uri = Uri.parse(address)
        shadowOf(application.contentResolver).registerInputStream(uri, content)
        return uri
    }

    private fun send(uri: Uri) = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, uri)

    @Test
    fun `a file is copied, because the right to read it ends`() {
        val uri = offer("content://gallery/1", ByteArrayInputStream("hello".toByteArray()))
        val launch = assertNotNull(reader.read(send(uri), "lola"))
        val file = launch.files.single()
        assertEquals("hello", File(file.path).readText())
        assertEquals(5, file.size)
        assertEquals("text/plain", file.mimeType)
        assertEquals("lola", launch.agentId)
        assertTrue(File(file.path).startsWith(shares))
    }

    @Test
    fun `our own files cannot be smuggled in`() {
        val database = File(application.filesDir, "state.db").apply { writeText("secret") }
        assertNull(reader.read(send(Uri.fromFile(database)), null))
        val own = offer("content://${application.packageName}.files/state.db", ByteArrayInputStream(ByteArray(3)))
        assertNull(reader.read(send(own), null))
    }

    @Test
    fun `half a file is thrown away, the text stays`() {
        val broken = object : InputStream() {
            override fun read(): Int = throw IOException("gone")
        }
        val intent = send(offer("content://gallery/2", broken)).putExtra(Intent.EXTRA_TEXT, "Look")
        val launch = assertNotNull(reader.read(intent, null))
        assertEquals("Look", launch.text)
        assertTrue(launch.files.isEmpty())
        assertFalse(shares.walk().any { it.isFile })
    }

    @Test
    fun `an address is recognized, a sentence with one is text`() {
        fun uriOf(text: String) =
            reader.read(Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_TEXT, text), null)?.uri
        assertEquals("https://example.com/a", uriOf(" https://example.com/a "))
        assertNull(uriOf("See https://example.com/a"))
    }

    @Test
    fun `a provider of another app that fails does not end ours`() {
        val rude = object : InputStream() {
            override fun read(): Int = throw UnsupportedOperationException("no")
        }
        val good = offer("content://gallery/4", ByteArrayInputStream(ByteArray(3)))
        val files = reader.copyAll(listOf(offer("content://gallery/3", rude), good), null)
        assertEquals(listOf(3L), files.map { it.size })
    }

    @Test
    fun `all files together have a limit`() {
        val small = ShareReader(application, shares, mostBytes = 10)
        val offered = List(4) { offer("content://gallery/1$it", ByteArrayInputStream(ByteArray(4))) }
        assertEquals(2, small.copyAll(offered, null).size)
        assertEquals(8, shares.walk().filter { it.isFile }.sumOf { it.length() })
    }

    @Test
    fun `tables, contacts and dates without a name get their ending`() {
        fun nameOf(type: String): String {
            val uri = offer("content://bank/${type.hashCode()}", ByteArrayInputStream(ByteArray(3)))
            return reader.copyAll(listOf(uri), type).single().name
        }
        assertEquals("file.csv", nameOf("text/csv"))
        assertEquals("file.csv", nameOf("text/comma-separated-values"))
        assertEquals("file.vcf", nameOf("text/x-vcard"))
        assertEquals("file.vcf", nameOf("text/vcard"))
        assertEquals("file.ics", nameOf("text/calendar"))
        assertEquals("file.md", nameOf("text/markdown"))
    }

    @Test
    fun `a long name keeps its ending and fits in a file system`() {
        fun nameOf(shared: String): String {
            val uri = offer("content://gallery/5", ByteArrayInputStream(ByteArray(3)))
            shadowOf(application.contentResolver).setCursor(
                uri,
                RoboCursor().apply {
                    setColumnNames(listOf(OpenableColumns.DISPLAY_NAME))
                    setResults(arrayOf(arrayOf<Any>(shared)))
                },
            )
            return reader.copyAll(listOf(uri), null).single().name
        }
        assertEquals("notes.txt", nameOf("notes.txt"))
        val chinese = nameOf("报".repeat(100) + ".pdf")
        assertTrue(chinese.endsWith("报.pdf"))
        assertTrue(chinese.toByteArray().size <= 255)
        // Half an emoji is no character.
        val smiling = nameOf("a" + "\uD83D\uDE00".repeat(100) + ".pdf")
        assertFalse('?' in String(smiling.toByteArray()))
    }
}
