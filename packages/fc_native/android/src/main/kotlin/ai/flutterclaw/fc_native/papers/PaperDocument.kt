package ai.flutterclaw.fc_native.papers

import ai.flutterclaw.fc_native.core.Failures
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.LoadParams
import android.graphics.pdf.PdfRenderer
import android.graphics.pdf.PdfRendererPreV
import android.graphics.pdf.RenderParams
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.ext.SdkExtensions
import androidx.annotation.RequiresApi
import androidx.annotation.RequiresExtension
import androidx.core.graphics.createBitmap
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException

/** An open PDF. Only one thread at a time may use it. Pages are counted from 0. */
internal interface PaperDocument : AutoCloseable {
    val pages: Int

    fun text(page: Int): String

    /** The page on white, with a longer side of [size] pixels. */
    fun picture(page: Int, size: Int): Bitmap

    companion object {
        /**
         * Every phone draws pages. Text and passwords came with Android 15, and with the system
         * updates of Google Play to phones from Android 12 on, under another name.
         */
        fun open(file: File, password: String?): PaperDocument {
            val descriptor = try {
                ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            } catch (_: FileNotFoundException) {
                throw Failures.notFound("There is no file to read")
            }
            try {
                return when {
                    Build.VERSION.SDK_INT >= 35 -> NewPaper(descriptor, password)
                    Build.VERSION.SDK_INT in 31..34 &&
                        SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S) >= 13 ->
                        UpdatedPaper(descriptor, password)
                    else -> OldPaper(descriptor, password)
                }
            } catch (error: SecurityException) {
                // This is how Android says that the password is missing or wrong.
                descriptor.close()
                throw Failures.protected(error.message ?: "The file has a password")
            } catch (error: Exception) {
                descriptor.close()
                throw error
            }
        }
    }
}

/** Calls [draw] with an empty picture that has the shape of a page. */
private inline fun onWhite(width: Int, height: Int, size: Int, draw: (Bitmap) -> Unit): Bitmap {
    val scale = size.toDouble() / maxOf(width, height, 1)
    val bitmap = createBitmap((width * scale).toInt().coerceAtLeast(1), (height * scale).toInt().coerceAtLeast(1))
    // A PDF paints only what is on the paper, and JPEG would make the rest black.
    bitmap.eraseColor(Color.WHITE)
    draw(bitmap)
    return bitmap
}

private class OldPaper(descriptor: ParcelFileDescriptor, password: String?) : PaperDocument {
    private val renderer = try {
        PdfRenderer(descriptor)
    } catch (error: SecurityException) {
        if (password == null) throw error
        throw Failures.unsupported("This version of Android cannot use the password of a PDF")
    }

    override val pages get() = renderer.pageCount

    override fun text(page: Int) =
        throw Failures.unsupported("This version of Android cannot read the text of a PDF")

    override fun picture(page: Int, size: Int) = renderer.openPage(page).use {
        onWhite(it.width, it.height, size) { bitmap ->
            it.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        }
    }

    override fun close() = renderer.close()
}

@RequiresApi(35)
private class NewPaper(descriptor: ParcelFileDescriptor, password: String?) : PaperDocument {
    private val renderer = PdfRenderer(descriptor, LoadParams.Builder().setPassword(password).build())

    override val pages get() = renderer.pageCount

    override fun text(page: Int) =
        renderer.openPage(page).use { opened -> opened.textContents.joinToString("\n") { it.text } }

    override fun picture(page: Int, size: Int) = renderer.openPage(page).use {
        onWhite(it.width, it.height, size) { bitmap ->
            it.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        }
    }

    override fun close() = renderer.close()
}

@RequiresExtension(extension = Build.VERSION_CODES.S, version = 13)
private class UpdatedPaper(descriptor: ParcelFileDescriptor, password: String?) : PaperDocument {
    private val renderer = PdfRendererPreV(descriptor, LoadParams.Builder().setPassword(password).build())

    override val pages get() = renderer.pageCount

    override fun text(page: Int) =
        renderer.openPage(page).use { opened -> opened.textContents.joinToString("\n") { it.text } }

    override fun picture(page: Int, size: Int) = renderer.openPage(page).use {
        onWhite(it.width, it.height, size) { bitmap ->
            it.render(bitmap, null, null, RenderParams.Builder(RenderParams.RENDER_MODE_FOR_DISPLAY).build())
        }
    }

    override fun close() = renderer.close()
}
