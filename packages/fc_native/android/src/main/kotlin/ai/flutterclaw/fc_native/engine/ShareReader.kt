package ai.flutterclaw.fc_native.engine

import ai.flutterclaw.fc_native.NativeFile
import ai.flutterclaw.fc_native.NativeLaunch
import ai.flutterclaw.fc_native.NativeLaunchKind
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Copies what another app shares, or has put on the clipboard, to a directory of ours, because the right to read it ends with the
 * activity. Does blocking work.
 */
internal class ShareReader(
    private val context: Context,
    private val directory: File = File(context.cacheDir, "shares"),
) {
    fun isShare(intent: Intent) =
        intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE

    /** Null when there is nothing in it. */
    fun read(intent: Intent, agentId: String?): NativeLaunch? {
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

    /** Leaves out what cannot be read. */
    fun copyAll(uris: List<Uri>, declaredType: String?): List<NativeFile> =
        uris.take(MOST_FILES).mapNotNull { copy(it, declaredType) }

    private fun streams(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND_MULTIPLE ->
            IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        else -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
    }

    private fun copy(uri: Uri, declaredType: String?): NativeFile? {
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
                        if (total > MOST_BYTES) throw IOException("The file is too large")
                        output.write(buffer, 0, count)
                    }
                    total
                }
            } ?: throw IOException("The other app does not hand out the file")
            NativeFile(target.path, name, type, size)
        } catch (error: IOException) {
            giveUp(folder, error)
        } catch (error: SecurityException) {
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
        if (clean.isNotEmpty()) return clean.takeLast(MOST_NAME)
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(type)
        return if (extension == null) "file" else "file.$extension"
    }

    private companion object {
        const val TAG = "ShareReader"
        const val MOST_FILES = 20
        const val MOST_BYTES = 200L * 1024 * 1024
        const val MOST_TEXT = 200_000
        const val MOST_NAME = 100
    }
}
