package ai.flutterclaw.fc_native.sandbox

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Lets [count] commands run at a time, first come, first served. Android ends "phantom"
 * processes when all apps together have more than 32 of them, and each command needs at least
 * three.
 */
internal class Slots(count: Int) {
    enum class Entry { ENTERED, TIMED_OUT, CANCELLED }

    /** One wait, so that somebody else can give it up. */
    inner class Ticket {
        internal val turn = CompletableDeferred<Entry>()

        fun cancel() {
            synchronized(this@Slots) { waiting.remove(this) }
            turn.complete(Entry.CANCELLED)
        }
    }

    private var free = count
    private val waiting = ArrayDeque<Ticket>()

    /** After [Entry.ENTERED] the caller must call [leave]. */
    suspend fun enter(ticket: Ticket, timeoutMillis: Long): Entry {
        synchronized(this) {
            if (free > 0 && ticket.turn.isActive) {
                free--
                return Entry.ENTERED
            }
            waiting.addLast(ticket)
        }
        val entry = withTimeoutOrNull(timeoutMillis) { ticket.turn.await() }
        if (entry != null) return entry
        // The turn can have come in the same moment. Then it belongs to somebody else.
        if (!ticket.turn.complete(Entry.TIMED_OUT) && ticket.turn.await() == Entry.ENTERED) leave()
        synchronized(this) { waiting.remove(ticket) }
        return Entry.TIMED_OUT
    }

    fun leave() {
        while (true) {
            val next = synchronized(this) {
                waiting.removeFirstOrNull() ?: run {
                    free++
                    return
                }
            }
            if (next.turn.complete(Entry.ENTERED)) return
        }
    }
}
