package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.UiState
import android.Manifest.permission.ACTIVITY_RECOGNITION
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.SystemClock
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Reads the step counter, which counts in hardware and costs nothing while nobody reads it. */
internal class Steps(
    context: Context,
    settings: Settings,
    private val permissions: Permissions,
    private val scope: CoroutineScope,
) : UiState.Listener {
    private val sensors = context.getSystemService(SensorManager::class.java)
    private val counter: Sensor? = sensors.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
    private val log = StepLog(settings)

    val isSupported get() = counter != null

    val isAllowed get() = Build.VERSION.SDK_INT < 29 || permissions.isGranted(ACTIVITY_RECOGNITION)

    suspend fun count(fromMillis: Long, toMillis: Long): Long? {
        if (!isSupported) throw Failures.unsupported("This phone does not count steps")
        if (!isAllowed) throw Failures.permission("Counting steps is not allowed")
        look()
        return log.count(fromMillis, minOf(toMillis, System.currentTimeMillis()))
    }

    /** Whoever opens the app gives us a value for later questions. */
    override fun onForeground(isForeground: Boolean) {
        if (isSupported && isAllowed) scope.launch { look() }
    }

    /** The sensor repeats its last value to everybody who starts to listen. */
    private suspend fun look() {
        val value = CompletableDeferred<Long>()
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                value.complete(event.values[0].toLong())
            }

            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
        }
        if (!sensors.registerListener(listener, counter, SensorManager.SENSOR_DELAY_NORMAL)) return
        try {
            // Right after a restart there is none until the first step.
            val steps = withTimeoutOrNull(ANSWER_MILLIS) { value.await() } ?: return
            val now = System.currentTimeMillis()
            log.add(StepLog.Sample(now, now - SystemClock.elapsedRealtime(), steps))
        } finally {
            sensors.unregisterListener(listener)
        }
    }

    private companion object {
        const val ANSWER_MILLIS = 1_000L
    }
}
