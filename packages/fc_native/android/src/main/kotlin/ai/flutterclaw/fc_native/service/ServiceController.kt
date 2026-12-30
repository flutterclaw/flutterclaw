package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeServiceNotice
import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceStop
import ai.flutterclaw.fc_native.ServiceStopped
import ai.flutterclaw.fc_native.SystemEvent
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Failures
import ai.flutterclaw.fc_native.engine.FcEngine
import ai.flutterclaw.fc_native.engine.UiState
import android.Manifest.permission.RECORD_AUDIO
import android.annotation.SuppressLint
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
import android.os.Build
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** Starts and stops [FcService] and knows whether it runs. Main thread only. */
internal class ServiceController(
    private val context: Context,
    private val notice: ServiceNotice,
    private val engine: FcEngine,
    private val ui: UiState,
    private val events: EventOutbox<SystemEvent>,
    private val log: ServiceLog,
) {
    private var service: Service? = null
        set(value) {
            field = value
            notice.isShown = value != null
            onRunning(isRunning)
        }

    /** Called when the service has begun or ended, after [log] knows of it. */
    var onRunning: (isRunning: Boolean) -> Unit = {}

    /** Android has begun to start it and does not let it stay. `isRestart` as in [started]. */
    var onRefused: (isRestart: Boolean) -> Unit = {}
    private var starting: CompletableDeferred<NativeError?>? = null

    /** Somebody changed their mind before Android had started it. */
    private var isStopWanted = false
    private var startReason = NativeServiceStartReason.APP

    val isRunning get() = service != null

    /** Returns when the notification is there, and fails when Android does not allow it now. */
    suspend fun start(next: NativeServiceNotice) {
        // One that runs with it keeps it, wherever the user is by now.
        val hasMicrophone = isRunning && notice.current.usesMicrophone
        if (next.usesMicrophone && !hasMicrophone) checkMicrophone()
        notice.current = next
        service?.let { running ->
            // Going to the foreground again brings back what was swiped away. That is worth it
            // only for the type, which cannot change in another way.
            if (notice.isShown || next.usesMicrophone != hasMicrophone) renew(running)?.let { throw it }
            return
        }
        val started = requestStart(NativeServiceStartReason.APP)
        val answer = withTimeoutOrNull(START_TIMEOUT_MILLIS) { started.await() to true }
        if (answer == null) {
            // The next request asks Android again, and one that comes too late is not wanted.
            if (starting === started) {
                starting = null
                isStopWanted = true
            }
            throw Failures.failed("The service did not start in time")
        }
        answer.first?.let { throw it }
    }

    /** From a boot, an update, the charger or a pulse. False when Android does not allow it. */
    fun startFromBackground(reason: NativeServiceStartReason): Boolean {
        if (isRunning) return true
        return requestStart(reason).let { !it.isCompleted }
    }

    private fun requestStart(reason: NativeServiceStartReason): CompletableDeferred<NativeError?> {
        isStopWanted = false
        starting?.takeIf { it.isActive }?.let { return it }
        startReason = reason
        val result = CompletableDeferred<NativeError?>()
        starting = result
        try {
            // Nothing is started, and nothing thrown, when the user has restricted the app.
            context.startForegroundService(Intent(context, FcService::class.java))
                ?: result.complete(Failures.background("Android has restricted the app"))
        } catch (error: IllegalStateException) {
            result.complete(refused(error))
        } catch (error: SecurityException) {
            result.complete(refused(error))
        }
        return result
    }

    fun update(next: NativeServiceNotice) {
        val hadMicrophone = notice.current.usesMicrophone
        if (next.usesMicrophone && !hadMicrophone) checkMicrophone()
        val isNews = next != notice.current
        notice.current = next
        val running = service ?: return
        val failure = if (next.usesMicrophone != hadMicrophone) renew(running) else null
        // Going to the foreground shows the new words, unless it failed.
        if (failure != null || next.usesMicrophone == hadMicrophone && isNews) notice.refresh()
        failure?.let { throw it }
    }

    fun stop() {
        val running = service
        if (running != null) stopped(running, NativeServiceStop.APP) else isStopWanted = starting?.isActive == true
    }

    /**
     * Called by the service. False when it cannot stay. [isRestart] when the system had to end the
     * process and has started it again.
     */
    fun started(running: Service, isRestart: Boolean): Boolean {
        // Even when it ends right away: Android insists on the notification once it was asked.
        val refusal = goToForeground(running)
        val failure = refusal
            ?: if (isStopWanted) NativeError("cancelled", "The service was stopped") else null
        isStopWanted = false
        starting?.complete(failure)
        starting = null
        if (failure != null) {
            running.stopSelf()
            if (refusal != null) onRefused(isRestart)
            return false
        }
        if (service == null) log.started(if (isRestart) NativeServiceStartReason.SYSTEM else startReason)
        service = running
        engine.start()
        return true
    }

    /** Called by the service, or for it, when it must end. */
    fun stopped(running: Service, by: NativeServiceStop) {
        val wasRunning = service != null
        if (wasRunning || by == NativeServiceStop.USER) log.ended(by)
        service = null
        ServiceCompat.stopForeground(running, ServiceCompat.STOP_FOREGROUND_REMOVE)
        running.stopSelf()
        if (wasRunning) events.send(ServiceStopped(by))
    }

    fun destroyed(running: Service) {
        if (service === running) {
            log.ended(NativeServiceStop.SYSTEM)
            service = null
            events.send(ServiceStopped(NativeServiceStop.SYSTEM))
        }
    }

    /** The user swiped the notification away. */
    fun hidden() = notice.hidden()

    /** For one that runs: its words, its type, and its notification if that was gone. */
    private fun renew(running: Service): NativeError? = goToForeground(running).also { notice.isShown = true }

    private fun goToForeground(running: Service): NativeError? {
        val failure = show(running, notice.current.usesMicrophone)
        if (failure == null || !notice.current.usesMicrophone) return failure
        // The conversation cannot start, but what ran before goes on. A service that was asked
        // to go to the foreground and does not is ended together with the app.
        notice.current = notice.current.copy(usesMicrophone = false)
        show(running, usesMicrophone = false)
        return failure
    }

    @SuppressLint("InlinedApi") // ServiceCompat leaves the type out before Android 10.
    private fun show(running: Service, usesMicrophone: Boolean): NativeError? {
        var type = FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        if (usesMicrophone && Build.VERSION.SDK_INT >= 30) type = type or FOREGROUND_SERVICE_TYPE_MICROPHONE
        return try {
            ServiceCompat.startForeground(running, ServiceNotice.ID, notice.build(), type)
            null
        } catch (error: IllegalStateException) {
            refused(error)
        } catch (error: SecurityException) {
            refused(error)
        }
    }

    private fun checkMicrophone() {
        if (ContextCompat.checkSelfPermission(context, RECORD_AUDIO) != PERMISSION_GRANTED) {
            throw Failures.permission("The microphone is not allowed")
        }
        // Later it would start as well, but record silence.
        if (!ui.isForeground) throw Failures.background("The microphone can only start while the app is on screen")
    }

    /** `ForegroundServiceStartNotAllowedException` is an IllegalStateException, on Android 12 and later. */
    private fun refused(error: RuntimeException): NativeError {
        Log.w("FcService", "Android does not let the service start", error)
        return Failures.background(error.message ?: "Android does not let the service start now")
    }

    private companion object {
        /** Android itself gives a service ten seconds to show its notification. */
        const val START_TIMEOUT_MILLIS = 10_000L
    }
}
