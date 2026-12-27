package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ShareReader
import ai.flutterclaw.fc_native.engine.UiState
import android.content.ClipboardManager
import android.content.Context
import java.io.File
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The pictures and files that the user has copied in another app. */
internal class Clipboard(
    private val context: Context,
    private val ui: UiState,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
) {
    suspend fun files(directory: String): List<NativeFile> {
        // Android would answer as if there were nothing.
        if (!ui.isForeground) throw Failures.background("The app is not on screen")
        val clip = context.getSystemService(ClipboardManager::class.java).primaryClip ?: return emptyList()
        val uris = (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        val type = clip.description.takeIf { it.mimeTypeCount > 0 }?.getMimeType(0)
        return withContext(worker) { reporting { ShareReader(context, File(directory)).copyAll(uris, type) } }
    }
}
