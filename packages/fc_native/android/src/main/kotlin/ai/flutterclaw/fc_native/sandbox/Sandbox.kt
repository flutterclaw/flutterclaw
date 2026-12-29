package ai.flutterclaw.fc_native.sandbox

import ai.flutterclaw.fc_native.SandboxCommand
import ai.flutterclaw.fc_native.SandboxEvent
import ai.flutterclaw.fc_native.SandboxHostApi
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.status.NetworkState
import android.content.Context
import android.os.Build
import android.util.Log
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The sandbox of this phone, or its absence in a build without PRoot. */
internal class Sandbox(context: Context, network: NetworkState) {
    private val proot = File(context.applicationInfo.nativeLibraryDir).let {
        PRoot(executable = File(it, "libproot.so"), loader = File(it, "libproot-loader.so"))
    }
    private val image = SystemImage.forAbis(Build.SUPPORTED_ABIS.toList())

    val isIncluded = proot.isAvailable && image != null

    // Dart asks for the status when it starts.
    private val events = EventOutbox<SandboxEvent>(keepsUnheard = false)

    /** Not in filesDir, which backups include. A system can always be downloaded again. */
    private val files = SandboxFiles(File(context.noBackupFilesDir, "sandbox"))
    private val old = OldSandbox(File(context.filesDir, "sandbox"))

    private val manager by lazy {
        val host = SandboxHost(
            proot = proot,
            image = image,
            dnsServers = network::dnsServers,
            shared = SharedDirectories(listOf(context.filesDir, context.cacheDir)),
        )
        SandboxManager(files, host, events::send)
    }

    val api: SandboxHostApi = object : SandboxHostApi {
        override fun events() = events.events

        override suspend fun status() = manager.status()

        override suspend fun install() {
            // The installation does not depend on either. What fails is tried again next time.
            withContext(Dispatchers.IO) { attempt("move the old home") { old.moveHome(files.scratch) } }
            manager.install()
            withContext(Dispatchers.IO) { attempt("delete the old sandbox") { old.delete() } }
        }

        override fun cancelInstall() = manager.cancelInstall()

        override suspend fun remove() = manager.remove()

        override suspend fun run(command: SandboxCommand) = manager.run(command)

        override fun cancel(commandId: String) = manager.cancel(commandId)

        override fun write(commandId: String, bytes: ByteArray) = manager.write(commandId, bytes)

        override fun closeInput(commandId: String) = manager.write(commandId, null)

        override suspend fun forget(owner: String) {
            if (owner == OldSandbox.HEIR) withContext(Dispatchers.IO) { reporting { old.deleteHome() } }
            manager.forget(owner)
        }
    }

    private inline fun attempt(what: String, block: () -> Unit) {
        try {
            block()
        } catch (error: IOException) {
            Log.w("Sandbox", "Cannot $what", error)
        }
    }
}
