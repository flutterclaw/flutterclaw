package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ScratchTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val base by lazy { File(folder.root, "sandbox") }
    private val scratch by lazy { Scratch(base) }

    private fun modeOf(file: File) = PosixFilePermissions.toString(Files.getPosixFilePermissions(file.toPath()))

    private fun setMode(file: File, mode: String) {
        Files.setPosixFilePermissions(file.toPath(), PosixFilePermissions.fromString(mode))
    }

    /** Does what a command could do if the directory above were not closed. */
    private fun replaceByLink(file: File, target: File) {
        setMode(file.parentFile!!, "rwx------")
        SandboxFiles.deleteTree(file.toPath())
        Files.createSymbolicLink(file.toPath(), target.toPath())
    }

    @Test
    fun `the directories above what commands see are closed`() {
        val closed = listOf(scratch.home, scratch.sharedMemory, scratch.resolvers).map { it.parentFile!! }.distinct()
        assertEquals(2, closed.size)
        scratch.prepare(emptyList())
        assertEquals(listOf("r-x------", "r-x------"), closed.map(::modeOf))
        closed.forEach { setMode(it, "rwxr-xr-x") }
        scratch.prepare(emptyList())
        assertEquals(listOf("r-x------", "r-x------"), closed.map(::modeOf))
    }

    @Test
    fun `a link in the place of a directory is replaced and not followed`() {
        val private = folder.newFolder("private").also { File(it, "database").writeText("private") }
        scratch.prepare(emptyList())
        for (directory in listOf(scratch.home, scratch.sharedMemory)) {
            replaceByLink(directory, private)
            scratch.prepare(emptyList())
            assertFalse(Files.isSymbolicLink(directory.toPath()))
            assertContentEquals(emptyArray(), directory.list())
        }
        assertEquals("private", File(private, "database").readText())
    }

    @Test
    fun `a link in the place of a file is replaced and not written through`() {
        val database = folder.newFile("database").apply { writeText("private") }
        scratch.prepare(listOf("192.0.2.1"))
        for (file in listOf(scratch.resolvers, scratch.procFile("stat"))) {
            replaceByLink(file, database)
            scratch.prepare(listOf("192.0.2.2"))
            assertFalse(Files.isSymbolicLink(file.toPath()))
        }
        assertEquals("private", database.readText())
        assertEquals("nameserver 192.0.2.2\n", scratch.resolvers.readText())
        assertEquals(ProcFiles.CONTENTS["stat"], scratch.procFile("stat").readText())
    }

    @Test
    fun `what a command did to a file is undone`() {
        scratch.prepare(listOf("192.0.2.1"))
        scratch.resolvers.writeText("nameserver 192.0.2.9\n")
        setMode(scratch.resolvers, "---------")
        scratch.prepare(listOf("192.0.2.1"))
        assertEquals("nameserver 192.0.2.1\n", scratch.resolvers.readText())
        assertEquals("rw-------", modeOf(scratch.resolvers))

        // More than the memory of any phone, to show that it is not read.
        RandomAccessFile(scratch.resolvers, "rw").use { it.setLength(1L shl 40) }
        scratch.prepare(listOf("192.0.2.1"))
        assertEquals("nameserver 192.0.2.1\n", scratch.resolvers.readText())
    }

    @Test
    fun `a home without rights is usable again and keeps its files`() {
        scratch.prepare(emptyList())
        File(scratch.home, "notes").writeText("mine")
        setMode(scratch.home, "---r-x---")
        scratch.prepare(emptyList())
        assertEquals("rwxr-x---", modeOf(scratch.home))
        assertEquals("mine", File(scratch.home, "notes").readText())
    }

    @Test
    fun `resolvers of the last network stay without one`() {
        scratch.prepare(emptyList())
        assertEquals("", scratch.resolvers.readText())
        scratch.prepare(listOf("192.0.2.1", "2001:db8::1"))
        scratch.prepare(emptyList())
        assertEquals("nameserver 192.0.2.1\nnameserver 2001:db8::1\n", scratch.resolvers.readText())
    }

    @Test
    fun `scripts of a killed process are deleted, others are not`() {
        scratch.prepare(emptyList())
        val script = scratch.store("echo".toByteArray())
        scratch.prepare(emptyList())
        assertEquals("echo", script.readText())
        Scratch(base).prepare(emptyList())
        assertFalse(script.exists())
        assertTrue(script.parentFile!!.isDirectory)
    }
}
