package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxMount
import java.io.File
import java.nio.file.Files
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SharedDirectoriesTest {
    @get:Rule
    val folder = TemporaryFolder()

    /** On a phone the directory of the app has two names, and one of them is a link. */
    private lateinit var real: File
    private lateinit var given: File
    private lateinit var shared: SharedDirectories

    @Before
    fun create() {
        real = folder.newFolder("data").canonicalFile
        given = File(folder.root, "user").also { Files.createSymbolicLink(it.toPath(), real.toPath()) }
        for (path in listOf("files/agents/one/workspace", "files/agents/two", "databases/deep/er")) {
            File(real, path).mkdirs()
        }
        shared = SharedDirectories(listOf(File(given, "files"), File(given, "cache")))
    }

    private fun find(path: String) = shared.find("$given/$path")

    @Test
    fun `both names lead to the real place`() {
        val workspace = File(real, "files/agents/one/workspace")
        assertEquals(workspace, find("files/agents/one/workspace"))
        assertEquals(workspace, shared.find(workspace.path))
        assertEquals(workspace, find("files/./agents/two/../one/workspace/"))
    }

    @Test
    fun `what lies next to the workspaces stays private`() {
        for (path in listOf("files", "files/agents", "files/agents/one/..", "databases/deep/er", "", "..")) {
            assertNull(find(path), path)
        }
        assertNull(shared.find("/etc/ssl/certs"))
        assertNull(find("files/agents/one/workspace/../../../../databases/deep/er"))
    }

    @Test
    fun `a directory that was replaced by a link is refused`() {
        val workspace = File(real, "files/agents/one/workspace")
        workspace.delete()
        Files.createSymbolicLink(workspace.toPath(), File(real, "files/agents/two").toPath())
        assertNull(find("files/agents/one/workspace"))
        val deeper = File(real, "files/agents/two/inner").apply { mkdirs() }
        assertNull(find("files/agents/one/workspace/inner"))
        assertEquals(deeper, find("files/agents/two/inner"))
    }

    @Test
    fun `only a directory that exists can be shown`() {
        File(real, "files/agents/one/file").writeText("")
        assertNull(find("files/agents/one/file"))
        assertNull(find("files/agents/one/missing"))
    }

    @Test
    fun `places that hold the system are refused`() {
        val path = "$given/files/agents/two"
        assertEquals("/root/work", shared.open(SandboxMount(path, "/root/./work/")).guest)
        for (guest in listOf("/", "", "relative", "/proc", "/proc/x", "/x/../dev/shm", "/sys", "/a:b", "/root", "/tmp/")) {
            assertFailsWith<NativeError>(guest) { shared.open(SandboxMount(path, guest)) }
        }
    }
}
