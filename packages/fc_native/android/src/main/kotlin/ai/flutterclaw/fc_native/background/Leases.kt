package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.LeaseExpired
import ai.flutterclaw.fc_native.NativeLease
import ai.flutterclaw.fc_native.SystemEvent
import ai.flutterclaw.fc_native.core.EventOutbox
import android.os.Handler
import android.os.PowerManager

/**
 * Keeps the processor awake while an agent works, and never longer: each lease is a wake lock
 * with a time limit that the system enforces, whatever happens to Dart. Main thread only.
 */
internal class Leases(
    private val power: PowerManager,
    private val main: Handler,
    private val events: EventOutbox<SystemEvent>,
) {
    private class Held(val lock: PowerManager.WakeLock, val expiry: Runnable)

    private val held = HashMap<String, Held>()

    /** Called after the first lease came or the last one went. */
    var onIdleChanged: () -> Unit = {}

    val isIdle get() = held.isEmpty()

    /** Renews a lease that exists. */
    fun acquire(lease: NativeLease) {
        val millis = lease.limitSeconds.coerceIn(1, MOST_SECONDS) * 1000
        val wasIdle = isIdle
        held.remove(lease.id)?.let(::drop)
        val lock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FlutterClaw:${lease.kind.name.lowercase()}")
        lock.setReferenceCounted(false)
        lock.acquire(millis)
        val expiry = Runnable { expire(lease.id) }
        main.postDelayed(expiry, millis)
        held[lease.id] = Held(lock, expiry)
        if (wasIdle) onIdleChanged()
    }

    fun release(id: String) {
        drop(held.remove(id) ?: return)
        if (isIdle) onIdleChanged()
    }

    /** The system stops our work now. */
    fun expireAll() = held.keys.toList().forEach(::expire)

    private fun expire(id: String) {
        if (id !in held) return
        // The event first: with the lock gone the processor may sleep before Dart sees it.
        events.send(LeaseExpired(id))
        release(id)
    }

    private fun drop(lease: Held) {
        main.removeCallbacks(lease.expiry)
        if (lease.lock.isHeld) lease.lock.release()
    }

    private companion object {
        /** A bug in the caller must not empty the battery. */
        const val MOST_SECONDS = 3600L
    }
}
