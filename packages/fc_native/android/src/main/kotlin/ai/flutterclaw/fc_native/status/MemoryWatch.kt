package ai.flutterclaw.fc_native.status

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration

/** Reports that caches should go. Critical means that the system starts to end processes. */
internal class MemoryWatch(private val context: Context, private val onLow: (isCritical: Boolean) -> Unit) {
    private val callbacks = object : ComponentCallbacks2 {
        override fun onConfigurationChanged(configuration: Configuration) = Unit

        @Deprecated("Android 14 and later no longer call it")
        override fun onLowMemory() = onLow(true)

        // Android 14 and later only send the first two levels below. The others still come on
        // older versions.
        @Suppress("DEPRECATION")
        override fun onTrimMemory(level: Int) {
            when (level) {
                // The window is gone, which says nothing about memory.
                ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN -> Unit
                ComponentCallbacks2.TRIM_MEMORY_BACKGROUND,
                ComponentCallbacks2.TRIM_MEMORY_MODERATE,
                ComponentCallbacks2.TRIM_MEMORY_RUNNING_MODERATE,
                ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW,
                -> onLow(false)
                else -> onLow(true)
            }
        }
    }
    private var isRunning = false

    fun start() {
        if (!isRunning) context.registerComponentCallbacks(callbacks)
        isRunning = true
    }

    fun stop() {
        if (isRunning) context.unregisterComponentCallbacks(callbacks)
        isRunning = false
    }
}
