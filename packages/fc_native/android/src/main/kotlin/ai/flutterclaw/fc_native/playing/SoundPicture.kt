package ai.flutterclaw.fc_native.playing

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.util.Log

/** The picture that most files with music or a podcast hold. */
internal object SoundPicture {
    /** Larger ones are made smaller while they are read. */
    private const val MOST_PIXELS = 1024

    fun read(path: String): Bitmap? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            retriever.embeddedPicture?.let(::decode)
        } catch (error: RuntimeException) {
            // It says the same of a file without a picture and of one it does not know.
            Log.i("SoundPicture", "None: ${error.javaClass.simpleName}")
            null
        } finally {
            retriever.release()
        }
    }

    private fun decode(bytes: ByteArray): Bitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        val longest = maxOf(options.outWidth, options.outHeight)
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (longest / options.inSampleSize > MOST_PIXELS) options.inSampleSize *= 2
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }
}
