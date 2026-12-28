package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class InstallerTest {
    @get:Rule
    val folder = TemporaryFolder()

    /** What is free, each time somebody asks. */
    private val space = ArrayDeque<Long>()
    private val base by lazy { File(folder.root, "sandbox") }
    private val content = "This is no archive".toByteArray()

    /** The archive is there already, and is damaged in a way its hash does not tell. */
    private fun install() {
        val files = SandboxFiles(base) { space.removeFirst() }
        files.download.mkdirs()
        File(files.download, "root.tar.gz").writeBytes(content)
        val sha = MessageDigest.getInstance("SHA-256").digest(content).joinToString("") { "%02x".format(it) }
        val image = SystemImage("1-r1", RemoteFile("https://localhost/root.tar.gz", content.size.toLong(), sha), 0)
        val nowhere = File(folder.root, "none")
        val host = SandboxHost(PRoot(nowhere, nowhere), image, { emptyList() }, SharedDirectories(emptyList()))
        Installer(files, host, image).run(CancelSignal()) { _, _, _ -> }
    }

    @Test
    fun `a full phone is told before anything is downloaded`() {
        space += 200L shl 20
        assertFailsWith<NoSpaceException> { install() }
    }

    @Test
    fun `a phone that fills up meanwhile is told as well`() {
        space += listOf(400L shl 20, 1L shl 20, 60L shl 20)
        assertFailsWith<NoSpaceException> { install() }
        assertEquals(emptyList(), File(base, "system").list().orEmpty().toList())
    }

    @Test
    fun `any other failure stays what it is`() {
        space += listOf(400L shl 20, 300L shl 20, 300L shl 20)
        val error = assertFailsWith<IOException> { install() }
        assertTrue(error !is NoSpaceException)
    }
}
