package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.concurrent.Callable
import java.util.concurrent.Executors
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
    private val places by lazy { scratch.placesOf(ADA) }
    private val home get() = places.home

    private fun prepare(dnsServers: List<String> = emptyList()) = scratch.prepare(dnsServers, ADA)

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
        val closed = (places.all + scratch.resolvers).map { it.parentFile!! }.distinct()
        prepare()
        assertEquals(setOf("r-x------"), closed.map(::modeOf).toSet())
        // As if the process had been killed while they were open.
        closed.forEach { setMode(it, "rwxr-xr-x") }
        prepare()
        assertEquals(setOf("r-x------"), closed.map(::modeOf).toSet())
    }

    @Test
    fun `a link in the place of a directory is replaced and not followed`() {
        val private = folder.newFolder("private").also { File(it, "database").writeText("private") }
        prepare()
        for (directory in places.all) {
            replaceByLink(directory, private)
            prepare()
            assertFalse(Files.isSymbolicLink(directory.toPath()))
            assertContentEquals(emptyArray(), directory.list())
        }
        assertEquals("private", File(private, "database").readText())
    }

    @Test
    fun `a link in the place of a file is replaced and not written through`() {
        val database = folder.newFile("database").apply { writeText("private") }
        prepare(listOf("192.0.2.1"))
        for (file in listOf(scratch.resolvers, scratch.procFile("stat"))) {
            replaceByLink(file, database)
            prepare(listOf("192.0.2.2"))
            assertFalse(Files.isSymbolicLink(file.toPath()))
        }
        assertEquals("private", database.readText())
        assertEquals("nameserver 192.0.2.2\n", scratch.resolvers.readText())
        assertEquals(ProcFiles.CONTENTS["stat"], scratch.procFile("stat").readText())
    }

    @Test
    fun `what a command did to a file is undone`() {
        prepare(listOf("192.0.2.1"))
        scratch.resolvers.writeText("nameserver 192.0.2.9\n")
        setMode(scratch.resolvers, "---------")
        prepare(listOf("192.0.2.1"))
        assertEquals("nameserver 192.0.2.1\n", scratch.resolvers.readText())
        assertEquals("rw-------", modeOf(scratch.resolvers))

        // More than the memory of any phone, to show that it is not read.
        RandomAccessFile(scratch.resolvers, "rw").use { it.setLength(1L shl 40) }
        prepare(listOf("192.0.2.1"))
        assertEquals("nameserver 192.0.2.1\n", scratch.resolvers.readText())
    }

    @Test
    fun `a home without rights is usable again and keeps its files`() {
        prepare()
        File(home, "notes").writeText("mine")
        setMode(home, "---r-x---")
        prepare()
        assertEquals("rwxr-x---", modeOf(home))
        assertEquals("mine", File(home, "notes").readText())
    }

    @Test
    fun `resolvers of the last network stay without one`() {
        prepare()
        assertEquals("", scratch.resolvers.readText())
        prepare(listOf("192.0.2.1", "2001:db8::1"))
        prepare()
        assertEquals("nameserver 192.0.2.1\nnameserver 2001:db8::1\n", scratch.resolvers.readText())
    }

    @Test
    fun `scripts of a killed process are deleted, others are not`() {
        prepare()
        val script = scratch.store("echo".toByteArray())
        prepare()
        assertEquals("echo", script.readText())
        Scratch(base).prepare(emptyList(), ADA)
        assertFalse(script.exists())
        assertTrue(script.parentFile!!.isDirectory)
    }

    @Test
    fun `every owner has places of its own, whatever it is called`() {
        val names = listOf(
            ADA, "machine:ada", "agent:ben", "agent:Ada", "agent:ada ", "", ".", "..", "../..", "/", "agent:../ada",
            "agent:ada/../ben", "\u0000", "agent:" + "a".repeat(10_000),
        )
        val all = names.map { scratch.prepare(emptyList(), it) }
        assertEquals(names.size * 3, all.flatMap { it.all }.map { it.canonicalFile }.distinct().size)
        // Each lies directly below its kind: no name leads up or into the place of another.
        for (kind in 0..2) {
            assertEquals(1, all.map { it.all[kind].canonicalFile.parentFile!!.parentFile!! }.distinct().size)
        }
        assertEquals(all.first().all, Scratch(base).placesOf(ADA).all)
    }

    @Test
    fun `a new owner does not open what is closed for another`() {
        prepare()
        val closed = places.all.map { it.parentFile!!.toPath() }.distinct()
        fun changes() = closed.map { Files.getAttribute(it, "unix:ctime") }
        val before = changes()
        scratch.prepare(emptyList(), "agent:ben")
        assertEquals(before, changes())
    }

    @Test
    fun `owners that start at the same moment find everything, and closed`() {
        val threads = Executors.newFixedThreadPool(8)
        val all = try {
            val wanted = List(64) { "agent:${it % 16}" }
            threads.invokeAll(wanted.map { Callable { scratch.prepare(listOf("192.0.2.1"), it) } }).map { it.get() }
        } finally {
            threads.shutdown()
        }
        assertEquals(16 * 3, all.flatMap { it.all }.distinct().size)
        for (place in all.flatMap { it.all }.distinct()) {
            assertTrue(place.isDirectory)
            assertEquals("r-x------", modeOf(place.parentFile!!))
        }
    }

    @Test
    fun `a new process begins with empty temporary files and the old home`() {
        prepare()
        for (place in places.all) File(place, "note").writeText("mine")
        prepare()
        assertTrue(places.all.all { File(it, "note").exists() })
        // Whoever starts first, those of all others go as well.
        Scratch(base).prepare(emptyList(), "agent:ben")
        assertEquals("mine", File(home, "note").readText())
        assertFalse(places.temporary.exists() || places.sharedMemory.exists())
    }

    @Test
    fun `one owner is forgotten, the other keeps everything`() {
        val ben = scratch.prepare(emptyList(), "agent:ben")
        prepare()
        for (place in places.all + ben.all) File(place, "note").writeText("mine")
        scratch.forget(ADA)
        assertTrue(places.all.none { it.parentFile!!.exists() })
        assertTrue(ben.all.all { File(it, "note").exists() })
        // It was interrupted, or somebody has the name again.
        scratch.forget(ADA)
        prepare()
        assertEquals(emptyList(), home.list()!!.toList())
    }

    private companion object {
        const val ADA = "agent:ada"
    }
}
