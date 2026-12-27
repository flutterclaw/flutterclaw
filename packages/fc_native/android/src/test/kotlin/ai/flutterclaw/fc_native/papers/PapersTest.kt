package ai.flutterclaw.fc_native.papers

import ai.flutterclaw.fc_native.NativeError
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.core.graphics.createBitmap
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/** Everything but what Android itself reads, which needs a phone. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class PapersTest {
    private class Document(override val pages: Int = 3) : PaperDocument {
        var isClosed = false
        var most = 0
        private var busy = 0
        val sizes = mutableListOf<Int>()

        override fun text(page: Int): String {
            most = maxOf(most, ++busy)
            Thread.sleep(5)
            busy--
            return "page $page"
        }

        override fun picture(page: Int, size: Int): Bitmap {
            if (page == 2) throw OutOfMemoryError()
            sizes += size
            return createBitmap(20, 10)
        }

        override fun close() {
            isClosed = true
        }
    }

    private val worker = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val document = Document()
    private val papers = Papers(worker) { file, password ->
        when {
            file.name == "broken" -> throw IOException("not a PDF")
            password == "wrong" -> throw SecurityException("password")
            else -> document
        }
    }

    @After
    fun end() = worker.close()

    private fun codeOf(call: suspend () -> Unit) =
        assertFailsWith<NativeError> { runBlocking { call() } }.code

    @Test
    fun `pages are counted from one`() = runBlocking {
        val paper = papers.open("/a", null)
        assertEquals(3, paper.pages)
        assertEquals("page 0", papers.text(paper.id, 1))
        assertEquals("page 2", papers.text(paper.id, 3))
        for (page in listOf(0L, 4L, -1L)) assertEquals("notFound", codeOf { papers.text(paper.id, page) })
        assertEquals("failed", codeOf { papers.open("/broken", null) })
    }

    @Test
    fun `a picture is a JPEG, and never larger than allowed`() = runBlocking {
        val paper = papers.open("/a", null)
        val jpeg = papers.picture(paper.id, 1, 100_000)
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size, size)
        assertEquals("image/jpeg", size.outMimeType)
        assertEquals(listOf(20, 10), listOf(size.outWidth, size.outHeight))
        papers.picture(paper.id, 1, 0)
        assertEquals(listOf(4096, 1), document.sizes)
        assertEquals("failed", codeOf { papers.picture(paper.id, 3, 4096) })
    }

    @Test
    fun `everything happens one after the other`() = runBlocking {
        val paper = papers.open("/a", null)
        (1..10).map { async(Dispatchers.Default) { papers.text(paper.id, 1) } }.awaitAll()
        assertEquals(1, document.most)
    }

    @Test
    fun `what is closed cannot be read, and nothing stays open without Dart`() = runBlocking {
        val first = papers.open("/a", null)
        papers.close(first.id)
        papers.close(first.id)
        assertTrue(document.isClosed)
        assertEquals("notFound", codeOf { papers.text(first.id, 1) })
        document.isClosed = false
        val second = papers.open("/a", null)
        papers.closeAll()
        assertEquals("notFound", codeOf { papers.text(second.id, 1) })
        assertTrue(document.isClosed)
    }

    @Test
    fun `a file that is not there`() {
        val missing = File("/nothing/here.pdf")
        assertEquals("notFound", assertFailsWith<NativeError> { PaperDocument.open(missing, null) }.code)
    }
}
