package ai.flutterclaw.fc_native.papers

import ai.flutterclaw.fc_native.NativePaper
import ai.flutterclaw.fc_native.PapersHostApi
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.reporting
import android.graphics.Bitmap
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The PDF files that Dart has open.
 *
 * Android can neither use a document from two threads nor open two of its pages, so everything
 * happens one after the other. That also bounds the memory to one picture.
 */
internal class Papers(
    private val worker: CoroutineDispatcher = Dispatchers.IO.limitedParallelism(1),
    private val read: (File, String?) -> PaperDocument = PaperDocument::open,
) : PapersHostApi {
    /** Only [worker] touches it. */
    private val open = HashMap<String, PaperDocument>()

    override suspend fun open(path: String, password: String?) = work {
        val document = read(File(path), password)
        val id = UUID.randomUUID().toString()
        open[id] = document
        NativePaper(id, document.pages.toLong())
    }

    override suspend fun text(id: String, page: Long) = work { find(id, page).text(page.toInt() - 1) }

    override suspend fun picture(id: String, page: Long, maxSize: Long) = work {
        val bitmap = try {
            find(id, page).picture(page.toInt() - 1, maxSize.coerceIn(1, LARGEST).toInt())
        } catch (_: OutOfMemoryError) {
            // One large picture did not fit. The app itself is fine.
            throw Failures.failed("Not enough memory for a picture of this size")
        }
        val jpeg = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, QUALITY, jpeg)
        bitmap.recycle()
        jpeg.toByteArray()
    }

    override suspend fun close(id: String) = work { open.remove(id)?.close() ?: Unit }

    /** Dart is gone, and with it everybody who could close them. */
    fun closeAll() {
        CoroutineScope(worker).launch {
            open.values.forEach(PaperDocument::close)
            open.clear()
        }
    }

    private suspend fun <T> work(block: () -> T): T = withContext(worker) { reporting(block) }

    private fun find(id: String, page: Long): PaperDocument {
        val document = open[id] ?: throw Failures.notFound("This PDF is not open")
        if (page !in 1..document.pages) throw Failures.notFound("There is no page $page")
        return document
    }

    private companion object {
        const val LARGEST = 4096L
        const val QUALITY = 85
    }
}
