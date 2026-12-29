package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.SandboxChanged
import ai.flutterclaw.fc_native.SandboxCommand
import ai.flutterclaw.fc_native.SandboxEvent
import ai.flutterclaw.fc_native.SandboxInstallProgress
import ai.flutterclaw.fc_native.SandboxMount
import ai.flutterclaw.fc_native.SandboxPhase
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.assertEquals
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue

/**
 * A sandbox on this computer, with the PRoot of the app for x86_64 and a real Alpine.
 * `scripts/ci/sandbox-conformance.sh` provides both through system properties; without them the
 * tests that need it are skipped.
 */
internal class SandboxLab(name: String) {
    /** Stands for the directory of the app, with its files next to the sandbox. */
    val data = File(DIRECTORY!!).canonicalFile
    val base = File(data, "no_backup/$name")
    val events = CopyOnWriteArrayList<SandboxEvent>()
    val workspace = File(data, "files/agents/$name").apply { mkdirs() }
    val files = SandboxFiles(base)
    val host = SandboxHost(
        proot = File(PROOT!!).let { PRoot(File(it, "libproot.so"), File(it, "libproot-loader.so")) },
        image = SystemImage.forAbis(listOf("x86_64")),
        dnsServers = { DNS },
        shared = SharedDirectories(listOf(File(data, "files"))),
        environment = InstallEnvironment(proxyVariables(), ::trustProxy),
    )
    val manager = SandboxManager(files, host) { events += it }

    private var number = 0

    fun command(
        script: String,
        owner: String = "agent:default",
        directory: String? = null,
        environment: Map<String, String> = emptyMap(),
        mounts: List<SandboxMount> = emptyList(),
        stdin: ByteArray? = null,
        timeoutMillis: Long = 30_000,
        isLogin: Boolean = false,
        maxOutputBytes: Long = 1 shl 20,
        streamsOutput: Boolean = false,
        id: String = "command-${synchronized(this) { number++ }}",
        keepsInputOpen: Boolean = false,
    ) = SandboxCommand(
        id, owner, script, directory, environment, mounts, stdin, timeoutMillis, isLogin, maxOutputBytes,
        streamsOutput, keepsInputOpen,
    )

    private fun install() = runBlocking {
        val status = manager.status()
        if (status.phase == SandboxPhase.READY) return@runBlocking
        assertEquals(SandboxPhase.MISSING, status.phase)
        manager.install()
        val stages = events.filterIsInstance<SandboxInstallProgress>().map { it.stage }.distinct()
        // An archive that is complete already is only verified.
        assertEquals(listOf("unpack", "packages", "check"), stages - setOf("download", "verify"))
        assertEquals(SandboxPhase.READY, events.filterIsInstance<SandboxChanged>().last().status.phase)
    }

    companion object {
        private val installed by lazy { SandboxLab("shared").apply { install() } }

        /** One system for all tests, installed by the first that needs it. */
        fun ready(): SandboxLab {
            assumeTrue("needs scripts/ci/sandbox-conformance.sh", DIRECTORY != null && PROOT != null)
            return installed
        }

        private val DIRECTORY: String? = System.getProperty("fc.sandbox.directory")
        private val PROOT: String? = System.getProperty("fc.sandbox.proot")

        /** The ones of this computer. Behind a proxy nobody is asked for a name, and any address will do. */
        val DNS: List<String> = File("/etc/resolv.conf").takeIf { proxyVariables().isEmpty() && it.canRead() }
            ?.readLines()?.filter { it.startsWith("nameserver ") }?.map { it.substringAfter(' ').trim() }
            ?: listOf("192.0.2.53", "2001:db8::53")

        /** A computer behind a proxy needs it inside of the sandbox as well. A phone does not. */
        private fun proxyVariables() = listOf("http_proxy", "https_proxy", "HTTPS_PROXY", "NO_PROXY")
            .mapNotNull { name -> System.getenv(name)?.let { name to it } }.toMap()

        private fun trustProxy(root: File) {
            val authority = File(System.getenv("SSL_CERT_FILE") ?: return)
            val bundle = File(root, "etc/ssl/certs/ca-certificates.crt")
            if (authority.exists()) bundle.appendText("\n" + authority.readText())
        }
    }
}
