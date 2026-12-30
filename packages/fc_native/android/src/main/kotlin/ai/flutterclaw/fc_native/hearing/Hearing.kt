package ai.flutterclaw.fc_native.hearing

import ai.flutterclaw.fc_native.HeardLanguages
import ai.flutterclaw.fc_native.HearingHostApi
import ai.flutterclaw.fc_native.core.Permissions
import android.Manifest
import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Writes down recordings with the recognition that works on the phone itself. */
internal class Hearing(
    private val context: Context,
    private val permissions: Permissions,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
) : HearingHostApi {
    /** The system has one recognition, and it refuses a second listener. */
    private val turns = Mutex()

    /** The one that is heard, and those that wait for it. Main thread. */
    private val asked = mutableListOf<Request>()

    private class Request(val path: String, val work: Job)

    override suspend fun transcribe(path: String, language: String?): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return null
        // It is asked for when the user dictates, never in the middle of a chat with an agent.
        if (!permissions.isGranted(Manifest.permission.RECORD_AUDIO)) return null
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) return null
        return coroutineScope {
            val work = async { turns.withLock { withTimeoutOrNull(LIMIT) { hear(File(path), language) } } }
            val request = Request(path, work)
            asked += request
            try {
                work.await()
            } catch (_: CancellationException) {
                // Either this recording was given up, or everything ends.
                ensureActive()
                null
            } finally {
                asked -= request
            }
        }
    }

    override fun cancel(path: String) = asked.filter { it.path == path }.forEach { it.work.cancel() }

    /** ExoPlayer looks into a file and does not go by its name. */
    override suspend fun playable(path: String): String? = path

    override suspend fun decode(path: String, to: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        return withContext(worker) {
            try {
                File(to).outputStream().buffered().use { SoundDecoder.decode(File(path), it) { isActive } }
                true
            } catch (error: IOException) {
                Log.w(TAG, "A recording could not be read: ${error.message}")
                false
            } catch (error: RuntimeException) {
                // As in `hear`.
                Log.w(TAG, "A recording could not be decoded", error)
                false
            }
        }
    }

    /** Dart opens `libtinyasr.so` itself. */
    override fun engine(): Long? = null

    override suspend fun languages(): HeardLanguages = Languages(context).find()

    /** Main thread, as the recognition wants it. */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private suspend fun hear(file: File, language: String?): String? {
        val (read, write) = ParcelFileDescriptor.createPipe()
        val isWanted = AtomicBoolean(true)
        val isComplete = AtomicBoolean(false)
        // Not a child of this call: writing to a full pipe cannot be cancelled. It ends when the
        // other end closes.
        CoroutineScope(worker).launch {
            try {
                ParcelFileDescriptor.AutoCloseOutputStream(write).use { output ->
                    SoundDecoder.decode(file, output, isWanted::get)
                    isComplete.set(true)
                }
            } catch (error: IOException) {
                if (isWanted.get()) Log.w(TAG, "A recording could not be read: ${error.message}")
            } catch (error: RuntimeException) {
                // The files come from anywhere, and decoders of some phones throw whatever they like.
                Log.w(TAG, "A recording could not be decoded", error)
            }
        }
        return try {
            // Half of what was said would be worse than nothing.
            read.use { pipe -> Listener(context, pipe, language).use { it.listen() } }.takeIf { isComplete.get() }
        } catch (error: SecurityException) {
            Log.w(TAG, "The recognition refused", error)
            null
        } finally {
            isWanted.set(false)
        }
    }

    private companion object {
        const val TAG = "FcHearing"
        const val LIMIT = 5 * 60 * 1000L
    }
}
