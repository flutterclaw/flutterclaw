package ai.flutterclaw.fc_native.sandbox

import java.io.File
import java.nio.file.Files
import kotlin.test.assertContains
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GuestTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val scratch by lazy { Scratch(File(folder.root, "sandbox")) }

    /** Stands for the root of a phone. */
    private val phone by lazy {
        folder.newFolder("phone").also { root ->
            for (path in listOf("dev/null", "dev/tty", "dev/binder", "dev/hwbinder", "dev/ashmem", "proc/uptime")) {
                File(root, path).apply { parentFile!!.mkdirs() }.writeText("")
            }
            File(root, "dev/pts").mkdirs()
        }
    }

    private fun bindings(line: GuestCommandLine): Map<String, String> = line.argv.zipWithNext()
        .filter { it.first == "-b" }.associate { (_, value) -> value.substringAfterLast(':') to value.substringBeforeLast(':') }

    private val own by lazy { scratch.placesOf("agent:ada") }

    private fun guest() = Guest(PRoot(File("/proot"), File("/loader")), File("/system"), scratch, phone)

    @Test
    fun `of the devices only harmless ones are visible`() {
        val line = guest().command(Guest.Script("true", false), own, null, emptyMap(), emptyList(), hasInput = false)
        val devices = bindings(line).filterKeys { it.startsWith("/dev") }
        assertEquals(
            mapOf(
                "/dev/null" to "/dev/null",
                "/dev/tty" to "/dev/tty",
                "/dev/pts" to "/dev/pts",
                "/dev/shm" to own.sharedMemory.path,
            ),
            devices,
        )
    }

    @Test
    fun `stand-ins below proc are only for what the phone hides`() {
        val files = bindings(guest().bare(listOf("true"))).filterKeys { it.startsWith("/proc/") }
        assertEquals(setOf("/proc/loadavg", "/proc/stat", "/proc/version"), files.keys)
        assertEquals(scratch.procFile("stat").path, files["/proc/stat"])
    }

    @Test
    fun `a long script is shown alone and last`() {
        val file = File("/scripts/one.sh")
        val mounts = listOf(GuestMount(File("/files/agents/one"), "/workspace"))
        val line = guest().command(Guest.Script("", isLogin = true, file), own, null, emptyMap(), mounts, hasInput = false)
        assertEquals(file.path, bindings(line)["/run/command.sh"])
        assertEquals("/files/agents/one", bindings(line)["/workspace"])
        assertEquals(listOf("/bin/bash", "-l", "/run/command.sh"), line.argv.takeLast(3))
    }

    @Test
    fun `a command sees what its owner has, and the installation nothing of anybody`() {
        val line = guest().command(Guest.Script("true", false), own, null, emptyMap(), emptyList(), hasInput = false)
        val places = listOf("/root", "/tmp", "/dev/shm")
        assertEquals(own.all.map { it.path }, places.map(bindings(line)::get))
        val guests = line.argv.zipWithNext().filter { it.first == "-b" }.map { it.second.substringAfterLast(':') }
        assertEquals(guests.distinct(), guests)
        assertTrue(bindings(guest().bare(listOf("true"))).keys.none { it in places })
    }

    @Test
    fun `the environment cannot change what PRoot does`() {
        val wanted = mapOf("PROOT_LOADER" to "/evil", "PROOT_TMP_DIR" to "/evil", "HOME" to "/tmp", "A" to "b")
        val line = guest().command(Guest.Script("true", false), own, null, wanted, emptyList(), hasInput = false)
        assertEquals("/loader", line.environment["PROOT_LOADER"])
        assertEquals(scratch.temporary.path, line.environment["PROOT_TMP_DIR"])
        assertEquals("/tmp", line.environment["HOME"])
        assertContains(line.environment, "A")
    }

    @Test
    fun `a new system has a place for all of it`() {
        val root = folder.newFolder("system")
        for (name in listOf("etc", "run")) File(root, name).mkdirs()
        repeat(2) { Guest.addPlaces(root) }
        assertTrue(File(root, "dev/pts").isDirectory && File(root, "dev/shm").isDirectory)
        assertTrue(File(root, "dev/null").isFile && File(root, "etc/resolv.conf").isFile)
        assertEquals("/proc/self/fd", Files.readSymbolicLink(File(root, "dev/fd").toPath()).toString())
        assertFalse(File(root, "dev/binder").exists())
    }
}
