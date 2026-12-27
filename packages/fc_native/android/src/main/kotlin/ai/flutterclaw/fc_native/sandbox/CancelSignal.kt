package ai.flutterclaw.fc_native.sandbox

/** Tells one installation to stop, also while it is blocked on the network or a process. */
internal class CancelSignal {
    private var action: (() -> Unit)? = null

    @get:Synchronized
    var isCancelled = false
        private set

    fun cancel() {
        val interrupt = synchronized(this) {
            isCancelled = true
            action.also { action = null }
        }
        interrupt?.invoke()
    }

    fun throwIfCancelled() {
        if (isCancelled) throw CancelledException()
    }

    /**
     * Runs [block], which must return or throw soon after [interrupt] was called. That happens at
     * once if the signal was given before, and otherwise from the thread that cancels.
     */
    fun <T> interruptible(interrupt: () -> Unit, block: () -> T): T {
        val isLate = synchronized(this) {
            if (!isCancelled) action = interrupt
            isCancelled
        }
        if (isLate) interrupt()
        try {
            return block()
        } catch (error: Exception) {
            if (isCancelled) throw CancelledException()
            throw error
        } finally {
            synchronized(this) { action = null }
        }
    }
}
