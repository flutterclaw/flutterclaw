package ai.flutterclaw.fc_native.engine

import android.app.Activity
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContract
import ai.flutterclaw.fc_native.core.Failures
import kotlinx.coroutines.CompletableDeferred

/**
 * Starts activities of the system and waits for their results.
 *
 * Our own activity may be destroyed in the meantime, by a rotation or because memory is short.
 * The system then hands the result to the next one, provided that it asks for it under the same
 * key, which [onActivity] does.
 */
internal class ActivityCalls(private val ui: UiState) : UiState.Listener {
    private class Call<I, O>(val key: String, val contract: ActivityResultContract<I, O>) {
        val result = CompletableDeferred<O?>()
        private var launcher: ActivityResultLauncher<I>? = null

        fun register(activity: ComponentActivity): ActivityResultLauncher<I> {
            launcher?.unregister()
            return activity.activityResultRegistry
                .register(key, contract) { result.complete(it) }
                .also { launcher = it }
        }

        fun unregister() = launcher?.unregister()
    }

    private val calls = HashMap<String, Call<*, *>>()

    /** Null when the user left the app instead of answering. */
    suspend fun <I, O> start(key: String, contract: ActivityResultContract<I, O>, input: I): O? {
        val activity = ui.activity as? ComponentActivity
            ?: throw Failures.background("The app is not on screen")
        if (key in calls) throw Failures.failed("$key is waiting for an answer already")
        val call = Call("fc_native.$key", contract)
        calls[key] = call
        try {
            reportingMissing { call.register(activity).launch(input) }
            return call.result.await()
        } finally {
            calls -= key
            call.unregister()
        }
    }

    override fun onActivity(activity: Activity) {
        if (activity is ComponentActivity) calls.values.toList().forEach { it.register(activity) }
    }

    override fun onFinished() = calls.values.toList().forEach { it.result.complete(null) }

    private inline fun reportingMissing(block: () -> Unit) = try {
        block()
    } catch (error: android.content.ActivityNotFoundException) {
        throw Failures.unsupported(error.message ?: "No app can do this")
    }
}
