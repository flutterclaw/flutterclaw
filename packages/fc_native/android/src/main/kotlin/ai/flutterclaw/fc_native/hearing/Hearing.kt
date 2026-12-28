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
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

/** Writes down recordings with the recognition that works on the phone itself. */
internal class Hearing(
    private val context: Context,
    private val permissions: Permissions,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
) : HearingHostApi {
    /** The system has one recognition, and it refuses a second listener. */
    private val turns = Mutex()

    override suspend fun transcribe(path: String, language: String?): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return null
        // It is asked for when the user dictates, never in the middle of a chat with an agent.
        if (!permissions.isGranted(Manifest.permission.RECORD_AUDIO)) return null
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) return null
        return turns.withLock { withTimeoutOrNull(LIMIT) { hear(File(path), language) } }
    }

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
            }
        }
        val listener = Listener(context, read, language)
        return try {
            // Half of what was said would be worse than nothing.
            listener.listen().takeIf { isComplete.get() }
        } finally {
            isWanted.set(false)
            listener.close()
        }
    }

    private companion object {
        const val TAG = "FcHearing"
        const val LIMIT = 5 * 60 * 1000L
    }
}
