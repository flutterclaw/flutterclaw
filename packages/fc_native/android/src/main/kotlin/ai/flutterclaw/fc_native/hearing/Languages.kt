package ai.flutterclaw.fc_native.hearing

import ai.flutterclaw.fc_native.HeardLanguages
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import androidx.annotation.RequiresApi
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** Finds out which languages the phone recognizes. Used on the main thread. */
internal class Languages(private val context: Context) {
    suspend fun find(): HeardLanguages {
        val usual = withTimeoutOrNull(PATIENCE) { ofUsualRecognition() }.orEmpty()
        // `Hearing` needs the recognition on the phone, which nothing before Android 13 can feed with a file.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            !SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        ) {
            return HeardLanguages(usual.distinct(), emptyList())
        }
        val support = withTimeoutOrNull(PATIENCE) { onPhone() } ?: return HeardLanguages(usual.distinct(), null)
        val all = usual + support.onlineLanguages + support.supportedOnDeviceLanguages +
            support.pendingOnDeviceLanguages + support.installedOnDeviceLanguages
        return HeardLanguages(all.distinct(), support.installedOnDeviceLanguages.distinct())
    }

    /** What the recognition for dictating knows. It answers a broadcast. */
    private suspend fun ofUsualRecognition(): List<String> {
        val answer = CompletableDeferred<List<String>>()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val tags = getResultExtras(true).getStringArrayList(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES)
                answer.complete(tags.orEmpty())
            }
        }
        val question = RecognizerIntent.getVoiceDetailsIntent(context)
            ?: Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS).setPackage(GOOGLE)
        context.sendOrderedBroadcast(question, null, receiver, null, Activity.RESULT_OK, null, null)
        return answer.await()
    }

    /** Null when the recognition on the phone does not tell. */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private suspend fun onPhone(): RecognitionSupport? {
        val answer = CompletableDeferred<RecognitionSupport?>()
        val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        try {
            recognizer.checkRecognitionSupport(
                Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH),
                context.mainExecutor,
                object : RecognitionSupportCallback {
                    override fun onSupportResult(support: RecognitionSupport) {
                        answer.complete(support)
                    }

                    override fun onError(error: Int) {
                        Log.i(TAG, "The languages are not known: $error")
                        answer.complete(null)
                    }
                },
            )
            return answer.await()
        } finally {
            recognizer.destroy()
        }
    }

    private companion object {
        const val TAG = "FcHearing"
        const val PATIENCE = 5_000L

        /** Has the recognition of most phones, and does not say so where the system looks. */
        const val GOOGLE = "com.google.android.googlequicksearchbox"
    }
}
