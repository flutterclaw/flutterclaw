package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ShareReader
import ai.flutterclaw.fc_native.engine.UiState
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import java.io.File
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What the user copies here, and the pictures and files that they have copied in another app. */
internal class Clipboard(
    private val context: Context,
    private val ui: UiState,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
) {
    private val manager get() = context.getSystemService(ClipboardManager::class.java)

    fun copy(text: String, isSecret: Boolean) {
        val clip = ClipData.newPlainText(null, text)
        if (isSecret) {
            clip.description.extras = PersistableBundle().apply { putBoolean(IS_SENSITIVE, true) }
        }
        manager.setPrimaryClip(clip)
    }

    suspend fun files(directory: String): List<NativeFile> {
        // Android would answer as if there were nothing.
        if (!ui.isForeground) throw Failures.background("The app is not on screen")
        val clip = manager.primaryClip ?: return emptyList()
        val uris = (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        val type = clip.description.takeIf { it.mimeTypeCount > 0 }?.getMimeType(0)
        return withContext(worker) { reporting { ShareReader(context, File(directory)).copyAll(uris, type) } }
    }

    private companion object {
        /** `ClipDescription.EXTRA_IS_SENSITIVE`. Keyboards look for it before Android 13 too. */
        const val IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"
    }
}
