package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class OldSandboxTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val directory by lazy { File(folder.root, "old") }
    private val oldHome by lazy { File(directory, "rootfs/root") }
    private val old by lazy { OldSandbox(directory) }
    private val scratch by lazy { Scratch(File(folder.root, "new")) }

    private fun fill() {
        oldHome.mkdirs()
        File(oldHome, "notes").writeText("mine")
        File(directory, "rootfs/bin").mkdirs()
    }

    @Test
    fun `the home moves and then the rest goes`() {
        fill()
        old.moveHome(scratch)
        scratch.prepare(emptyList())
        old.delete()
        assertEquals("mine", File(scratch.home, "notes").readText())
        assertFalse(directory.exists())
    }

    @Test
    fun `a new home in use gets the old one as a directory`() {
        fill()
        scratch.prepare(emptyList())
        File(scratch.home, "notes").writeText("new")
        old.moveHome(scratch)
        assertEquals("new", File(scratch.home, "notes").readText())
        assertEquals("mine", File(scratch.home, "flutterclaw-1/notes").readText())
    }

    @Test
    fun `nothing is deleted while the home could not be moved`() {
        fill()
        scratch.prepare(emptyList())
        File(scratch.home, "flutterclaw-1").mkdirs()
        assertFailsWith<IOException> { old.moveHome(scratch) }
        old.delete()
        assertEquals("mine", File(oldHome, "notes").readText())
    }

    @Test
    fun `a link in the place of the home is not followed`() {
        fill()
        val private = folder.newFolder("private").also { File(it, "database").writeText("x") }
        SandboxFiles.deleteTree(oldHome.toPath())
        Files.createSymbolicLink(oldHome.toPath(), private.toPath())
        old.moveHome(scratch)
        old.delete()
        assertFalse(directory.exists())
        assertFalse(scratch.home.exists())
        assertTrue(File(private, "database").exists())
    }

    @Test
    fun `without an old sandbox nothing happens`() {
        old.moveHome(scratch)
        old.delete()
        assertFalse(scratch.home.exists())
    }
}
