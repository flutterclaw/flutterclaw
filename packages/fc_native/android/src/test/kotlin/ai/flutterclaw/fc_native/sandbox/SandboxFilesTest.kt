package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.nio.file.Files
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SandboxFilesTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val files by lazy { SandboxFiles(File(folder.root, "sandbox")) }

    private val home by lazy { files.scratch.placesOf("agent:ada").home }

    private fun prepare() = files.scratch.prepare(emptyList(), "agent:ada")

    private fun install(version: String): InstalledSystem {
        val system = InstalledSystem(version, files.newRoot(version))
        for (name in listOf("bin/busybox", "bin/sh", "bin/bash", "lib/apk/db/installed", "tmp/x")) {
            File(system.root, name).apply { parentFile!!.mkdirs() }.writeText("x")
        }
        return system
    }

    @Test
    fun `a system counts once it is named`() {
        assertNull(files.current())
        val system = install("1")
        assertNull(files.current())
        files.setCurrent(system)
        assertEquals(system, files.current())
        assertTrue(files.current()!!.isIntact)
        // What a phone that lost its power can leave behind.
        File(system.root, "bin/bash").writeText("")
        assertFalse(files.current()!!.isIntact)
        File(system.root, "bin/bash").delete()
        assertFalse(files.current()!!.isIntact)
    }

    @Test
    fun `the home directory survives a new version, the old system does not`() {
        val old = install("1")
        files.setCurrent(old)
        prepare()
        File(home, "notes").writeText("mine")
        val interrupted = install("2")
        val new = install("2")
        assertTrue(interrupted.root != new.root)
        files.setCurrent(new)

        files.deleteUnused(used = setOf(old.root))
        assertTrue(old.root.exists() && !interrupted.root.exists())
        files.deleteUnused(used = emptySet())
        assertFalse(old.root.exists())
        assertTrue(new.root.exists())
        assertEquals("mine", File(home, "notes").readText())
    }

    @Test
    fun `deleting does not follow links`() {
        val precious = folder.newFolder("precious").also { File(it, "file").writeText("x") }
        prepare()
        Files.createSymbolicLink(File(home, "link").toPath(), precious.toPath())
        val closed = File(home, "closed").apply { mkdirs() }
        File(closed, "file").writeText("x")
        closed.setReadable(false)
        closed.setExecutable(false)
        files.deleteEverything()
        assertFalse(home.exists())
        assertTrue(File(precious, "file").exists())
    }

    @Test
    fun `what every owner has is counted, and goes with everything`() {
        val places = listOf("agent:ada", "machine:studio").flatMap { files.scratch.prepare(emptyList(), it).all }
        val before = files.sizeOnDisk()
        for (place in places) File(place, "file").writeText("12345")
        assertEquals(before + places.size * 5, files.sizeOnDisk())
        files.deleteEverything()
        assertEquals(0, files.sizeOnDisk())
    }

    @Test
    fun `directories inside of directories without end are measured and deleted`() {
        prepare()
        // Each is made at the top and then put around the others, because no path reaches the last.
        val names = List(2) { "x".repeat(200) + it }
        var deep = File(home, "deep").apply { mkdirs() }
        File(deep, "file").writeText("12345")
        repeat(6_000) { round ->
            val around = File(home, names[round % 2]).apply { mkdirs() }
            Files.move(deep.toPath(), File(around, "d").toPath())
            deep = around
        }
        assertTrue(files.sizeOnDisk() >= 0)
        files.deleteEverything()
        assertFalse(home.exists())
    }

    @Test
    fun `slots are given in order and back`() = runBlocking {
        val slots = Slots(1)
        assertEquals(Slots.Entry.ENTERED, slots.enter(slots.Ticket(), 1000))
        val given = slots.Ticket()
        val order = mutableListOf<Int>()
        val first = async { slots.enter(slots.Ticket(), 10_000).also { order += 1 } }
        val cancelled = async { slots.enter(given, 10_000) }
        val second = async { slots.enter(slots.Ticket(), 10_000).also { order += 2 } }
        repeat(3) { yield() }
        assertEquals(Slots.Entry.TIMED_OUT, slots.enter(slots.Ticket(), 1))
        given.cancel()
        assertEquals(Slots.Entry.CANCELLED, cancelled.await())
        slots.leave()
        assertEquals(Slots.Entry.ENTERED, first.await())
        slots.leave()
        assertEquals(Slots.Entry.ENTERED, second.await())
        assertEquals(listOf(1, 2), order)
        slots.leave()
        assertEquals(Slots.Entry.ENTERED, slots.enter(slots.Ticket(), 0))
    }
}
