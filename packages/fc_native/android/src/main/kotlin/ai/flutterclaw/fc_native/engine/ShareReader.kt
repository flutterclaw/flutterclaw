package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.NativeFile
import ai.flutterclaw.fc_native.NativeLaunch
import ai.flutterclaw.fc_native.NativeLaunchKind
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.BadParcelableException
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Copies what another app shares, or has put on the clipboard, to a directory of ours, because
 * the right to read it ends with the activity. Does blocking work.
 *
 * The other app can send anything, and its provider can throw anything.
 */
internal class ShareReader(
    private val context: Context,
    private val directory: File = File(context.cacheDir, "shares"),
    /** All files of one share together. */
    private val mostBytes: Long = 500L * 1024 * 1024,
) {
    /** Whether something was left out because it is too large. */
    var wasTooMuch = false
        private set

    fun isShare(intent: Intent) =
        intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE

    /** Null when there is nothing in it. */
    fun read(intent: Intent, agentId: String?): NativeLaunch? = try {
        launch(intent, agentId)
    } catch (error: BadParcelableException) {
        Log.w(TAG, "Another app shared what cannot be read", error)
        null
    }

    private fun launch(intent: Intent, agentId: String?): NativeLaunch? {
        val files = copyAll(streams(intent), intent.type)
        val text = listOfNotNull(
            intent.getStringExtra(Intent.EXTRA_SUBJECT)?.takeIf { it.isNotBlank() },
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotBlank() },
        ).distinct().joinToString("\n").take(MOST_TEXT)
        if (files.isEmpty() && text.isEmpty()) return null
        val uri = text.trim().takeIf { it.startsWith("https://") || it.startsWith("http://") }
            ?.takeIf { address -> address.none { it.isWhitespace() } }
        return NativeLaunch(NativeLaunchKind.SHARE, uri, text.ifEmpty { null }, files, agentId, null)
    }

    /** Leaves out what cannot be read, and what is too much. */
    fun copyAll(uris: List<Uri>, declaredType: String?): List<NativeFile> {
        var left = mostBytes
        return uris.take(MOST_FILES).mapNotNull { uri ->
            copy(uri, declaredType, minOf(left, MOST_BYTES))?.also { left -= it.size }
        }
    }

    private fun streams(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND_MULTIPLE ->
            IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        else -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
    }

    private fun copy(uri: Uri, declaredType: String?, most: Long): NativeFile? {
        // With a path, or with a provider of ours, another app could make us hand over a file
        // that only we can read.
        val isForeign = uri.scheme == ContentResolver.SCHEME_CONTENT &&
            uri.authority?.contains(context.packageName) == false
        if (!isForeign) return null
        val type = context.contentResolver.getType(uri)
            ?: declaredType?.takeIf { '*' !in it }
            ?: "application/octet-stream"
        val name = safeName(displayName(uri), type)
        val folder = File(directory, UUID.randomUUID().toString()).apply { mkdirs() }
        val target = File(folder, name)
        return try {
            val size = context.contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        if (total > most) {
                            wasTooMuch = true
                            throw IOException("The file is too large")
                        }
                        output.write(buffer, 0, count)
                    }
                    total
                }
            } ?: throw IOException("The other app does not hand out the file")
            NativeFile(target.path, name, type, size)
        } catch (error: IOException) {
            giveUp(folder, error)
        } catch (error: RuntimeException) {
            // Not allowed, or whatever the provider of the other app came up with.
            giveUp(folder, error)
        }
    }

    private fun giveUp(folder: File, error: Exception): NativeFile? {
        Log.w(TAG, "Cannot read a shared file", error)
        folder.deleteRecursively()
        return null
    }

    private fun displayName(uri: Uri): String? = try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (error: RuntimeException) {
        // The provider of the other app failed, which is not our problem.
        Log.w(TAG, "No name for a shared file", error)
        null
    }

    private fun safeName(name: String?, type: String): String {
        val clean = name.orEmpty().map { if (it.isISOControl() || it in "/\\:*?\"<>|") '_' else it }
            .joinToString("").trim('.', ' ')
        if (clean.isNotEmpty()) return shortened(clean)
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(type) ?: ENDINGS[type]
        return if (extension == null) "file" else "file.$extension"
    }

    /** The end stays, because it says what the file is. */
    private fun shortened(name: String): String {
        val end = name.takeLast(MOST_NAME)
        var start = if (end.first().isLowSurrogate()) 1 else 0
        while (end.substring(start).toByteArray().size > MOST_NAME_BYTES) {
            start += Character.charCount(end.codePointAt(start))
        }
        return end.substring(start)
    }

    private companion object {
        const val TAG = "ShareReader"
        const val MOST_FILES = 20

        /** What apps share as text and not every version of Android has an ending for. */
        val ENDINGS = mapOf(
            "text/csv" to "csv",
            "text/comma-separated-values" to "csv",
            "text/vcard" to "vcf",
            "text/x-vcard" to "vcf",
            "text/calendar" to "ics",
            "text/markdown" to "md",
        )

        /** One file. */
        const val MOST_BYTES = 200L * 1024 * 1024
        const val MOST_TEXT = 200_000
        const val MOST_NAME = 100

        /** Android refuses a name of more than 255 bytes, and a Chinese character has three. */
        const val MOST_NAME_BYTES = 200
    }
}
