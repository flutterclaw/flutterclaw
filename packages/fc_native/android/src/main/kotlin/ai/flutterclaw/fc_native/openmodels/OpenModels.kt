package ai.flutterclaw.fc_native.openmodels

import ai.flutterclaw.fc_native.BuiltInAnswered
import ai.flutterclaw.fc_native.BuiltInCall
import ai.flutterclaw.fc_native.BuiltInEvent
import ai.flutterclaw.fc_native.BuiltInRequest
import ai.flutterclaw.fc_native.BuiltInText
import ai.flutterclaw.fc_native.OpenModel
import ai.flutterclaw.fc_native.OpenModelAbility
import ai.flutterclaw.fc_native.OpenModelSpeed
import android.app.ActivityManager
import android.content.Context
import android.os.Process
import android.os.SystemClock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** A model that is in memory. */
internal interface OpenEngine {
    /** Ends with [OpenAnswer]. */
    fun answer(request: BuiltInRequest, model: OpenModel): Flow<OpenPiece>

    fun close()
}

internal sealed interface OpenPiece

internal data class OpenText(val text: String) : OpenPiece

internal data class OpenAnswer(
    val calls: List<BuiltInCall> = emptyList(),
    val isCut: Boolean = false,
    val inputTokens: Int = 0,
    val outputTokens: Int = 0,
    val readPerSecond: Double = 0.0,
    val writtenPerSecond: Double = 0.0,
) : OpenPiece

/** Question and answer do not fit into the window. */
internal class TooLong(message: String) : Exception(message) {
    companion object {
        /** LiteRT-LM has one code for this and for a phone without memory. */
        fun isMeantBy(message: String?) =
            message != null && ("ContextLimitReached" in message || "maximum number of tokens" in message)
    }
}

/**
 * Runs the open models that the user has downloaded, one at a time and one question after the other. Main thread only.
 *
 * A model takes gigabytes, so it leaves the memory some minutes after its last answer, and when the phone needs the room.
 */
internal class OpenModels(
    private val scope: CoroutineScope,
    private val ability: OpenModelAbility,
    private val patience: Duration = 3.minutes,
    private val worker: CoroutineDispatcher = Dispatchers.IO,
    private val load: (OpenModel) -> OpenEngine,
) {
    private val turn = Mutex()
    private var engine: OpenEngine? = null
    private var path: String? = null
    private var waiting = 0
    private var leaving: Job? = null

    fun ability() = ability

    fun answer(request: BuiltInRequest, model: OpenModel): Flow<BuiltInEvent> = flow {
        leaving?.cancel()
        waiting++
        try {
            turn.withLock {
                val before = SystemClock.elapsedRealtime()
                val engine = engineFor(model)
                val start = SystemClock.elapsedRealtime()
                var first = 0L
                try {
                    engine.answer(request, model).collect { piece ->
                        if (first == 0L) first = SystemClock.elapsedRealtime()
                        when (piece) {
                            is OpenText -> if (piece.text.isNotEmpty()) emit(BuiltInText(request.id, piece.text))
                            is OpenAnswer -> emit(piece.told(request.id, start - before, first - start))
                        }
                    }
                } catch (error: TooLong) {
                    throw error
                } catch (error: RuntimeException) {
                    // Whatever it was, a new start is more likely to help than what is left. Calling off is no failure.
                    if (error !is kotlinx.coroutines.CancellationException) clear()
                    throw error
                }
            }
        } finally {
            if (--waiting == 0) leaveLater()
        }
    }

    private suspend fun engineFor(model: OpenModel): OpenEngine {
        engine?.takeIf { path == model.path }?.let { return it }
        clear()
        // It cannot be called off, and an engine that nobody knows would stay in memory.
        return withContext(NonCancellable) {
            withContext(worker) { load(model) }.also {
                engine = it
                path = model.path
            }
        }
    }

    /** Returns when nothing of the model is in memory. */
    suspend fun close() {
        leaving?.cancel()
        turn.withLock { clear() }
    }

    private suspend fun clear() {
        val old = engine ?: return
        engine = null
        path = null
        withContext(NonCancellable + worker) { old.close() }
    }

    fun memoryLow() {
        if (waiting == 0) scope.launch { close() }
    }

    private fun leaveLater() {
        leaving?.cancel()
        if (engine == null) return
        leaving = scope.launch {
            delay(patience)
            leaving = null
            close()
        }
    }

    private fun OpenAnswer.told(id: String, loading: Long, first: Long) = BuiltInAnswered(
        id,
        calls,
        isCut,
        inputTokens.toLong(),
        outputTokens.toLong(),
        OpenModelSpeed(loading, first, readPerSecond, writtenPerSecond),
    )

    companion object {
        fun of(context: Context, scope: CoroutineScope): OpenModels {
            val memory = ActivityManager.MemoryInfo()
            context.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
            // LiteRT-LM has nothing for the processors of old phones.
            val ability = OpenModelAbility(isPossible = Process.is64Bit(), memoryBytes = memory.totalMem)
            return OpenModels(scope, ability) { LiteRtEngine(it) }
        }
    }
}
