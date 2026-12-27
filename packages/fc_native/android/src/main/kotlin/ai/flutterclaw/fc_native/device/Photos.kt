package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.PhotoData
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore.Images.Media
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.ByteArrayOutputStream
import java.io.IOException

/** The newest pictures of the phone, small enough for a model. Does blocking work. */
internal class Photos(context: Context) {
    private class Entry(val uri: Uri, val takenMillis: Long?, val rotation: Int)

    private val content = context.contentResolver

    fun latest(limit: Int, maxSize: Int, quality: Int): List<PhotoData> {
        val size = maxSize.coerceIn(16, 8192)
        return entries(limit.coerceIn(1, MOST)).mapNotNull { entry ->
            val bitmap = try {
                if (Build.VERSION.SDK_INT >= 28) decode(entry, size) else decodeOld(entry, size)
            } catch (error: IOException) {
                // Deleted since, still in the cloud, or damaged. The others are worth having.
                Log.w("Photos", "Cannot read a photo", error)
                null
            } ?: return@mapNotNull null
            val jpeg = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(1, 100), jpeg)
            PhotoData(jpeg.toByteArray(), bitmap.width.toLong(), bitmap.height.toLong(), entry.takenMillis)
                .also { bitmap.recycle() }
        }
    }

    private fun entries(limit: Int): List<Entry> {
        val columns = arrayOf(Media._ID, Media.DATE_TAKEN, Media.DATE_ADDED, Media.ORIENTATION)
        val order = Bundle()
        // A picture without a date, such as a screenshot, counts from when it was saved.
        order.putString(
            ContentResolver.QUERY_ARG_SQL_SORT_ORDER,
            "COALESCE(${Media.DATE_TAKEN}, ${Media.DATE_ADDED} * 1000) DESC",
        )
        order.putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
        val cursor = content.query(Media.EXTERNAL_CONTENT_URI, columns, order, null)
            ?: throw IOException("The photos are not available")
        return cursor.use {
            buildList {
                // Old versions do not know the limit.
                while (size < limit && it.moveToNext()) {
                    val taken = if (it.isNull(1)) it.getLong(2) * 1000 else it.getLong(1)
                    add(
                        Entry(
                            ContentUris.withAppendedId(Media.EXTERNAL_CONTENT_URI, it.getLong(0)),
                            taken.takeIf { millis -> millis > 0 },
                            it.getInt(3),
                        ),
                    )
                }
            }
        }
    }

    @RequiresApi(28)
    private fun decode(entry: Entry, maxSize: Int): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(content, entry.uri)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            // It turns the picture itself.
            val (width, height) = info.size.width to info.size.height
            val longer = maxOf(width, height)
            if (longer > maxSize) {
                decoder.setTargetSize(
                    (width * maxSize / longer).coerceAtLeast(1),
                    (height * maxSize / longer).coerceAtLeast(1),
                )
            }
        }

    private fun decodeOld(entry: Entry, maxSize: Int): Bitmap? {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        content.openInputStream(entry.uri)?.use { BitmapFactory.decodeStream(it, null, size) }
        val longer = maxOf(size.outWidth, size.outHeight)
        if (longer <= 0) return null
        val options = BitmapFactory.Options().apply { inSampleSize = (longer / maxSize).coerceAtLeast(1) }
        val bitmap = content.openInputStream(entry.uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: return null
        val scale = minOf(1f, maxSize.toFloat() / maxOf(bitmap.width, bitmap.height))
        val matrix = Matrix().apply {
            postScale(scale, scale)
            postRotate(entry.rotation.toFloat())
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }

    private companion object {
        const val MOST = 50
    }
}
