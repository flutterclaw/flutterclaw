package ai.flutterclaw.fc_native.engine

import android.app.Activity

/**
 * Whether the app has a window and whether the user sees it.
 *
 * Follows the activities by identity, because their callbacks overlap: when a second activity
 * takes over, it starts before the first one stops. A rotation, or folding the phone, destroys the
 * activity and creates it again; between the two nothing changes for the rest of the app.
 */
internal class UiState {
    interface Listener {
        fun onAttached(isAttached: Boolean) {}

        fun onForeground(isForeground: Boolean) {}

        /** [activity] can start other activities from now on. */
        fun onActivity(activity: Activity) {}

        /** The user left the app for good. */
        fun onFinished() {}
    }

    private val listeners = mutableListOf<Listener>()
    private val attached = LinkedHashSet<Activity>()
    private val started = LinkedHashSet<Activity>()
    private var isReplacing = false
    private var wasStarted = false

    var isAttached = false
        private set
    var isForeground = false
        private set

    /** The activity on top. */
    val activity: Activity? get() = started.lastOrNull() ?: attached.lastOrNull()

    fun listen(listener: Listener) {
        listeners += listener
    }

    fun attach(activity: Activity) {
        attached += activity
        // Its predecessor is gone, and this one starts right away.
        isReplacing = false
        update()
        listeners.forEach { it.onActivity(activity) }
    }

    fun start(activity: Activity) {
        started += activity
        wasStarted = false
        update()
    }

    fun stop(activity: Activity) {
        started -= activity
        wasStarted = activity.isChangingConfigurations && started.isEmpty()
        update()
    }

    fun detach(activity: Activity) {
        attached -= activity
        started -= activity
        isReplacing = activity.isChangingConfigurations && attached.isEmpty()
        if (!isReplacing) wasStarted = false
        update()
        if (attached.isEmpty() && activity.isFinishing) listeners.forEach { it.onFinished() }
    }

    private fun update() {
        val isAttachedNow = attached.isNotEmpty() || isReplacing
        val isForegroundNow = started.isNotEmpty() || wasStarted
        if (isAttachedNow != isAttached) {
            isAttached = isAttachedNow
            listeners.forEach { it.onAttached(isAttachedNow) }
        }
        if (isForegroundNow != isForeground) {
            isForeground = isForegroundNow
            listeners.forEach { it.onForeground(isForegroundNow) }
        }
    }
}
