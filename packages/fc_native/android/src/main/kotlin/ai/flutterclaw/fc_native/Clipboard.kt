package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.engine.ShareReader
import ai.flutterclaw.fc_native.engine.UiState
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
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
    private val readerInto: (File) -> ShareReader = { ShareReader(context, it) },
) {
    private val manager get() = context.getSystemService(ClipboardManager::class.java)

    fun copy(text: String, isSecret: Boolean) {
        val clip = ClipData.newPlainText(null, text)
        if (isSecret) {
            clip.description.extras = PersistableBundle().apply { putBoolean(IS_SENSITIVE, true) }
        }
        manager.setPrimaryClip(clip)
    }

    /** Reads only the description, for which Android shows no notice. */
    fun hasFiles() = manager.primaryClipDescription?.let(::offersFiles) ?: false

    /** Empty when the user has copied a text. Fails when no file can be read. */
    suspend fun files(directory: String): List<NativeFile> {
        // Android would answer as if there were nothing.
        if (!ui.isForeground) throw Failures.background("The app is not on screen")
        val clip = manager.primaryClip ?: return emptyList()
        val items = (0 until clip.itemCount).map(clip::getItemAt)
        // A document of plain text is described like a text.
        if (!offersFiles(clip.description) && items.any { !it.text.isNullOrEmpty() }) return emptyList()
        // The address of a web page is not a file.
        val uris = items.mapNotNull { it.uri }.filter { it.scheme in FILE_SCHEMES }
        if (uris.isEmpty()) {
            // Such as only the address of a page. Pasting it as a text would do nothing.
            if (items.all { it.text == null }) throw Failures.notFound("Neither a file nor a text was copied")
            return emptyList()
        }
        val type = clip.description.takeIf { it.mimeTypeCount > 0 }?.getMimeType(0)
        val reader = readerInto(File(directory))
        return withContext(worker) { reporting { reader.copyAll(uris, type) } }.ifEmpty {
            throw if (reader.wasTooMuch) {
                Failures.tooLarge("What was copied is too large")
            } else {
                Failures.notFound("Nothing that was copied can be read")
            }
        }
    }

    /**
     * What comes first is what was copied: a picture can have a caption, and a text from a page can
     * have pictures in it.
     */
    private fun offersFiles(description: ClipDescription): Boolean {
        val types = (0 until description.mimeTypeCount).mapNotNull(description::getMimeType)
        val text = types.indexOfFirst { it in TEXTS }
        if (text < 0) return types.any { it != ClipDescription.MIMETYPE_TEXT_INTENT }
        // An app can put a form of its own before its text, which nobody asked for.
        return types.take(text).any { type -> MEDIA.any(type::startsWith) }
    }

    private companion object {
        val TEXTS = setOf(ClipDescription.MIMETYPE_TEXT_PLAIN, ClipDescription.MIMETYPE_TEXT_HTML)
        val MEDIA = listOf("image/", "video/", "audio/")
        val FILE_SCHEMES = setOf(ContentResolver.SCHEME_CONTENT, ContentResolver.SCHEME_FILE)

        /** `ClipDescription.EXTRA_IS_SENSITIVE`. Keyboards look for it before Android 13 too. */
        const val IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"
    }
}
