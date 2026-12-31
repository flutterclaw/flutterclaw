package ai.flutterclaw.fc_native.builtin

import ai.flutterclaw.fc_native.BuiltInAnswered
import ai.flutterclaw.fc_native.BuiltInDownloading
import ai.flutterclaw.fc_native.BuiltInEvent
import ai.flutterclaw.fc_native.BuiltInFailed
import ai.flutterclaw.fc_native.BuiltInHostApi
import ai.flutterclaw.fc_native.BuiltInReadiness
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInStatus
import ai.flutterclaw.fc_native.BuiltInText
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.openmodels.OpenModels
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch

/** The model of the system. All of it can throw whatever the libraries of the system throw. */
internal interface BuiltInModel {
    suspend fun status(): BuiltInStatus

    fun answer(request: BuiltInRequest): Flow<BuiltInEvent>

    /** How much is here, from 0 to 1. Ends when all of it is. */
    fun download(): Flow<Double?>
}

/**
 * Answers with the model that Android brings with it, or with an open one that the user has downloaded. Nothing is loaded
 * and nothing runs until somebody asks. Main thread only.
 */
internal class BuiltIn(
    private val scope: CoroutineScope,
    private val openModels: OpenModels,
    open: () -> BuiltInModel,
) : BuiltInHostApi {
    private val model by lazy(open)
    private val outbox = EventOutbox<BuiltInEvent>()
    private val answers = mutableMapOf<String, Job>()

    override fun events() = outbox.events

    override suspend fun status(): BuiltInStatus = try {
        model.status()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        // A phone without the service of the system that has the model.
        Log.i(TAG, "No model of the system: ${error.message}")
        BuiltInStatus(BuiltInReadiness.NONE, contextWindow = 0, takesTools = false)
    }

    override fun answer(request: BuiltInRequest) {
        val id = request.id
        val job = scope.launch {
            var isComplete = false
            try {
                val open = request.openModel
                (if (open == null) model.answer(request) else openModels.answer(request, open)).collect {
                    if (it is BuiltInAnswered || it is BuiltInFailed) isComplete = true
                    outbox.send(it)
                }
                if (!isComplete) outbox.send(BuiltInFailed(id, NanoFailures.unknown, "It ended without an answer"))
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                outbox.send(NanoFailures.of(id, error))
            }
        }
        answers[id] = job
        job.invokeOnCompletion { answers.remove(id, job) }
    }

    override fun cancel(id: String) {
        answers.remove(id)?.cancel()
    }

    override fun openModelAbility() = openModels.ability()

    override suspend fun closeOpenModel() = openModels.close()

    override suspend fun download() {
        try {
            model.download().collect { outbox.send(BuiltInDownloading(it)) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            throw NanoFailures.ofDownload(error)
        }
    }

    /** Dart is gone, and with it whoever waits. */
    fun stop() {
        answers.values.toList().forEach { it.cancel() }
        answers.clear()
    }

    companion object {
        private const val TAG = "fc.builtin"

        /** Text of the answer to [id], if there is any. */
        fun text(id: String, text: String?) = text?.takeIf { it.isNotEmpty() }?.let { BuiltInText(id, it) }
    }
}
