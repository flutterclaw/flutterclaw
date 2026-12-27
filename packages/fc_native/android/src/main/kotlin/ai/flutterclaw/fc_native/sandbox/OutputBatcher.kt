package ai.flutterclaw.fc_native.sandbox

import java.io.ByteArrayOutputStream
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * Joins what a command prints within one frame into one event. A command that prints faster than
 * the app can show has to wait, as it would for a slow terminal.
 */
internal class OutputBatcher(
    private val timer: ScheduledExecutorService,
    private val emit: (ByteArray) -> Unit,
) {
    private val lock = ReentrantLock()
    private val hasRoom = lock.newCondition()
    private val pending = ByteArrayOutputStream()
    private var isScheduled = false

    fun add(bytes: ByteArray) {
        lock.withLock {
            while (pending.size() >= MOST_PENDING && isScheduled) hasRoom.await()
            pending.write(bytes, 0, bytes.size)
            if (!isScheduled) {
                isScheduled = true
                timer.schedule(::flush, FRAME_MILLIS, TimeUnit.MILLISECONDS)
            }
        }
    }

    fun flush() {
        lock.withLock {
            isScheduled = false
            hasRoom.signalAll()
            if (pending.size() == 0) return
            val batch = pending.toByteArray()
            pending.reset()
            // Inside of the lock, so that two batches cannot overtake each other.
            emit(batch)
        }
    }

    private companion object {
        const val FRAME_MILLIS = 16L
        const val MOST_PENDING = 256 * 1024
    }
}
