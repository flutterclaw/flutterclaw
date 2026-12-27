package ai.flutterclaw.fc_native.core

import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

/**
 * The events of one contract on their way to Dart.
 *
 * Dart starts after the process and can be restarted while it lives. Events therefore wait until
 * somebody listens, and each is delivered once. Only the newest listener gets them: the one
 * before belonged to Dart code that no longer runs.
 *
 * [stateOf] names the state that an event describes, or returns null. Of several waiting events
 * about the same state only the last one is delivered.
 *
 * [onListening] tells whether anybody listens, and [onListener] of each new listener.
 *
 * Everything runs on the main thread. [send] can be called from any.
 */
class EventOutbox<T : Any>(
    private val keepsUnheard: Boolean = true,
    private val stateOf: (T) -> Any? = { null },
    private val onListener: () -> Unit = {},
    private val onListening: (Boolean) -> Unit = {},
) {
    private val main = Handler(Looper.getMainLooper())
    private val waiting = ArrayDeque<T>()
    private var listener: Channel<Unit>? = null

    val isListening get() = listener != null

    val events: Flow<T> = flow {
        val wakeUps = Channel<Unit>(Channel.CONFLATED)
        val previous = listener
        listener = wakeUps
        previous?.trySend(Unit)
        try {
            if (previous == null) onListening(true)
            onListener()
            while (listener === wakeUps) {
                val event = waiting.firstOrNull()
                if (event == null) {
                    wakeUps.receive()
                    continue
                }
                // Removed only afterwards, so that an event survives a listener that just left.
                emit(event)
                // Not simply the first: a newer event about the same state may have replaced it.
                waiting.remove(event)
            }
        } finally {
            if (listener === wakeUps) {
                listener = null
                onListening(false)
            }
        }
    }

    fun send(event: T) {
        if (Looper.myLooper() == main.looper) add(event) else main.post { add(event) }
    }

    private fun add(event: T) {
        if (!keepsUnheard && !isListening) return
        val state = stateOf(event)
        if (state != null) waiting.removeAll { stateOf(it) == state }
        if (waiting.size >= CAPACITY) waiting.removeFirst()
        waiting.addLast(event)
        listener?.trySend(Unit)
    }

    private companion object {
        /** Only reached when Dart never starts. */
        const val CAPACITY = 500
    }
}
