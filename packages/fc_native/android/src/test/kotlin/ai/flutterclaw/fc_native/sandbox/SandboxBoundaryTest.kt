package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.SandboxMount
import java.io.File
import java.nio.file.Files
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Test

/** What commands see and reach of the phone and of the app, with a real PRoot. */
class SandboxBoundaryTest {
    private lateinit var lab: SandboxLab

    /** Belongs to the app and must never be seen inside. */
    private lateinit var database: File

    @Before
    fun open() {
        lab = SandboxLab.ready()
        database = File(lab.data, "databases/app.db")
        SandboxFiles.deleteTree(database.parentFile!!.toPath())
        database.parentFile!!.mkdirs()
        database.writeText(PRIVATE)
    }

    private fun run(script: String, mounts: List<SandboxMount> = emptyList(), owner: String = "agent:default"): String =
        runBlocking { String(lab.manager.run(lab.command(script, owner, mounts = mounts)).output) }

    @Test
    fun `only what is asked for is visible, and links do not lead out`() {
        File(lab.workspace, "note.txt").writeText("note\n")
        val link = File(lab.workspace, "link").toPath()
        Files.deleteIfExists(link)
        Files.createSymbolicLink(link, database.toPath())
        val output = run(
            "cat /workspace/note.txt; echo new > /workspace/new.txt; cat /workspace/link; " +
                "cat $database; cat /workspace/../../../..$database; ls /home /mnt",
            listOf(SandboxMount(lab.workspace.path, "/workspace")),
        )
        assertTrue(output.startsWith("note\n"), output)
        assertFalse(PRIVATE in output, output)
        assertEquals("new\n", File(lab.workspace, "new.txt").readText())
        assertFalse("note.txt" in run("ls /workspace"))
    }

    @Test
    fun `directories that must stay private are refused`() {
        for (path in listOf(lab.base, database.parentFile!!, lab.workspace.parentFile!!, File("/etc"))) {
            assertFailsWith<NativeError>("$path") { run("true", listOf(SandboxMount(path.path, "/x"))) }
        }
    }

    @Test
    fun `what the next command sees cannot be replaced by files of the app`() {
        for (directory in listOf("/root", "/tmp", "/dev/shm")) {
            run("cd /; rm -rf $directory; ln -s ${database.parent} $directory")
            val output = run("cat $directory/app.db; ls -A $directory/")
            assertFalse(PRIVATE in output || "app.db\n" in output, output)
            assertEquals("works\n", run("echo works > $directory/new && cat $directory/new && rm $directory/new"))
        }
        run("rm -f /etc/resolv.conf; ln -s $database /etc/resolv.conf")
        assertEquals(SandboxLab.DNS.map { "nameserver $it" }, run("cat /etc/resolv.conf").lines().dropLast(1))
        assertEquals(PRIVATE, database.readText())
    }

    @Test
    fun `an owner sees nothing of another, and the system is for all`() {
        val owners = listOf("agent:ada", "machine:ada", "agent:ada/../ben")
        val places = listOf("/root", "/tmp", "/dev/shm")
        for ((number, owner) in owners.withIndex()) {
            run(places.joinToString("; ") { "echo of $number > $it/secret-$number" }, owner = owner)
        }
        for ((number, owner) in owners.withIndex()) {
            assertEquals("secret-$number\n".repeat(3), run("ls -A ${places.joinToString(" ")} | grep secret", owner = owner))
            assertEquals("of $number\n".repeat(3), run("cat ${places.joinToString(" ") { "$it/secret-*" }}", owner = owner))
        }
        val shared = "/usr/local/bin/of-ada"
        run("printf '#!/bin/sh\necho shared\n' > $shared; chmod +x $shared", owner = "agent:ada")
        assertEquals("shared\n", run("of-ada; rm $shared", owner = "machine:ada"))
        // PRoot warns when it is told to show two things at one place.
        assertEquals("", run("true"))
        for (owner in owners) runBlocking { lab.manager.forget(owner) }
    }

    @Test
    fun `sockets work wherever an owner puts them`() {
        val name = "a-name-that-is-long-but-still-fits-into-the-address-of-a-socket"
        for (directory in listOf("/root", "/tmp", "/dev/shm")) {
            val output = run(
                """
                python3 - <<'END'
                import os, socket
                path = '$directory/$name'
                server = socket.socket(socket.AF_UNIX)
                server.bind(path)
                server.listen()
                client = socket.socket(socket.AF_UNIX)
                client.connect(path)
                server.accept()[0].send(b'works')
                print(client.recv(9).decode())
                os.unlink(path)
                END
                """.trimIndent(),
            )
            assertEquals("works\n", output, directory)
        }
    }

    @Test
    fun `a workspace that became a link is not shown any more`() {
        val other = File(lab.data, "files/agents/other").apply { mkdirs() }
        File(other, "note.txt").writeText("of another agent")
        val own = File(lab.data, "files/agents/replaced")
        SandboxFiles.deleteTree(own.toPath())
        own.mkdirs()
        val mounts = listOf(SandboxMount(own.path, "/workspace"))
        assertFalse("another" in run("rm -r /workspace; ln -s $other /workspace; cat /workspace/note.txt", mounts))
        // Whether a command can do this itself depends on PRoot, so here the test does it.
        SandboxFiles.deleteTree(own.toPath())
        Files.createSymbolicLink(own.toPath(), other.toPath())
        assertFailsWith<NativeError> { run("cat /workspace/note.txt", mounts) }
    }

    @Test
    fun `system calls that PRoot may not know fail as on an old kernel`() {
        val output = run(
            """
            cat > /tmp/calls.py <<'END'
            import ctypes, errno, os
            library = ctypes.CDLL(None, use_errno=True)
            def call(number, *arguments):
                ctypes.set_errno(0)
                result = library.syscall(ctypes.c_long(number), *arguments)
                return result, errno.errorcode.get(ctypes.get_errno())
            how = (ctypes.c_uint64 * 3)(os.O_RDONLY, 0, 0)
            print('openat2', call(437, ctypes.c_int(-100), b'$database', how, ctypes.c_size_t(24)))
            answers = {call(number, -1, 0, 0, 0, 0, 0) for number in range(424, 1000)}
            print('others', answers)
            print('old', call(39)[0] == os.getpid())
            END
            python3 /tmp/calls.py
            """.trimIndent(),
        )
        assertEquals("openat2 (-1, 'ENOSYS')\nothers {(-1, 'ENOSYS')}\nold True\n", output)
    }

    /** PRoot imitates hard links by moving the file, which must not happen to a file of the app. */
    @Test
    fun `nothing outside can be linked, moved, changed or created`() {
        val output = run(
            """
            cat > /tmp/outside.py <<'END'
            import os
            private, own = '$database', '/workspace/own'
            open(own, 'w').close()
            for call, arguments, options in (
                (os.link, (private, '/workspace/a'), {}),
                (os.link, (private, '/workspace/b'), {'follow_symlinks': False}),
                (os.link, (private, '${lab.workspace}/stolen'), {}),
                (os.link, (own, private + '.a'), {}),
                (os.rename, (private, '/workspace/c'), {}),
                (os.rename, (own, private + '.b'), {}),
                (os.symlink, (own, private + '.c'), {}),
                (os.mkdir, (private + '.d',), {}),
                (os.truncate, (private, 0), {}),
                (os.chmod, (private, 0o777), {}),
                (os.utime, (private,), {}),
                (os.unlink, (private,), {}),
            ):
                try:
                    call(*arguments, **options)
                    print(call.__name__, 'worked')
                except FileNotFoundError:
                    pass
            print(sorted(os.listdir('/workspace')))
            END
            rm -rf /workspace/*
            python3 /tmp/outside.py
            """.trimIndent(),
            listOf(SandboxMount(lab.workspace.path, "/workspace")),
        )
        assertEquals("['own']\n", output)
        assertEquals(listOf("app.db"), database.parentFile!!.list()!!.toList())
        assertFalse(Files.isSymbolicLink(database.toPath()))
        assertEquals(PRIVATE, database.readText())
    }

    @Test
    fun `the devices are those that programs need`() {
        assertEquals(
            "fd full null ptmx pts random shm stderr stdin stdout tty urandom zero",
            run("ls /dev").trim().lines().joinToString(" "),
        )
        val output = run(
            """
            for name in full null ptmx random tty urandom zero; do [ -c /dev/${'$'}name ] || echo "no ${'$'}name"; done
            echo text > /dev/null
            head -c 3 /dev/zero | base64
            head -c 9 /dev/urandom | wc -c
            echo input | cat /dev/stdin
            echo output > /dev/stdout
            echo x > /dev/full 2> /dev/null || echo full
            cat <(echo inner)
            """.trimIndent(),
        )
        assertEquals("AAAA\n9\ninput\noutput\nfull\ninner\n", output)
    }

    @Test
    fun `memory is shared between commands and terminals can be opened`() {
        run("echo shared > /dev/shm/fc-test")
        assertEquals("shared\n", run("cat /dev/shm/fc-test; rm /dev/shm/fc-test"))
        val terminal = run("python3 -c 'import pty; pty.spawn([\"tty\"])' < /dev/null")
        assertTrue(terminal.startsWith("/dev/pts/"), terminal)
    }

    companion object {
        private const val PRIVATE = "private of the app"

        @JvmStatic
        @BeforeClass
        fun install() {
            SandboxLab.ready()
        }
    }
}
