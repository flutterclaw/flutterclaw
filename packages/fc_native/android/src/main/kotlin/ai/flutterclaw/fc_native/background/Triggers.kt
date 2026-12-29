package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.FcNative
import ai.flutterclaw.fc_native.NativeServiceStartReason
import ai.flutterclaw.fc_native.NativeServiceTriggers
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.service.ServiceController
import ai.flutterclaw.fc_native.service.ServiceLog
import android.app.AlarmManager
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import androidx.core.content.ContextCompat
import androidx.core.content.edit

/** Starts the service without the app being opened, if the user chose so. */
internal class Triggers(
    private val context: Context,
    private val settings: Settings,
    private val service: ServiceController,
    private val log: ServiceLog,
    private val main: Handler,
    /** Whether Dart hears of the charger, and decides itself what becomes of the service. */
    private val isHeard: () -> Boolean,
) {
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private var unplugged: BroadcastReceiver? = null

    /** The service runs only because the phone charges. */
    private var hasStartedService = false
    private var job: Pair<JobService, JobParameters>? = null

    /** Called when Dart has decided anew. */
    var onChanged: () -> Unit = {}

    /**
     * Until Dart has decided for the first time, what version 1 was told counts: its user expects
     * answers after the update without opening the app.
     */
    var current: NativeServiceTriggers
        get() = NativeServiceTriggers(
            onBoot = settings.preferences.getBoolean(ON_BOOT, OldService.wasMeantToRun(context)),
            whileCharging = settings.preferences.getBoolean(WHILE_CHARGING, false),
        )
        set(value) {
            settings.preferences.edit {
                putBoolean(ON_BOOT, value.onBoot)
                putBoolean(WHILE_CHARGING, value.whileCharging)
            }
            if (value.whileCharging) {
                arm()
            } else {
                jobs.cancel(JOB_ID)
                endJob(again = false)
                forgetCharger()
            }
            onChanged()
        }

    /**
     * Sees to it that the next charger is noticed. A job is used up when it has run, and what
     * watched instead of it ends with the process, so every new process asks.
     */
    fun arm() {
        val isArmed = unplugged != null || job != null || jobs.getPendingJob(JOB_ID) != null
        if (current.whileCharging && !isArmed) waitForCharger()
    }

    /** Android tells an app about the charger only through the conditions of a job. */
    private fun waitForCharger(delayMillis: Long = 0) {
        val info = JobInfo.Builder(JOB_ID, ComponentName(context, ChargingJob::class.java))
            .setRequiresCharging(true)
            .setPersisted(true)
        if (delayMillis > 0) info.setMinimumLatency(delayMillis)
        jobs.schedule(info.build())
    }

    /** True while the job must go on. */
    fun plugged(running: JobService, parameters: JobParameters): Boolean {
        if (!current.whileCharging) return false
        if (log.wasStoppedByUser) {
            // Another job would come at once while the phone still charges.
            watchCharger()
            return false
        }
        val wasRunning = service.isRunning
        if (service.startFromBackground(NativeServiceStartReason.CHARGER)) {
            // It runs as long as the phone charges, unless somebody else had started it.
            if (!wasRunning) hasStartedService = true
            watchCharger()
            return false
        }
        // Android 12 and later allow that only to apps without battery optimization. The job
        // itself then gives the agent a few minutes from time to time.
        job = running to parameters
        main.postDelayed(endOfWindow, WINDOW_MILLIS)
        return true
    }

    fun jobStopped() {
        job = null
        main.removeCallbacks(endOfWindow)
    }

    private val endOfWindow = Runnable { endJob(again = true) }

    private fun endJob(again: Boolean) {
        val (running, parameters) = job ?: return
        jobStopped()
        running.jobFinished(parameters, false)
        if (again) waitForCharger(PAUSE_MILLIS)
    }

    private fun watchCharger() {
        if (unplugged != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val isOurs = hasStartedService
                forgetCharger()
                // A call or the work of an agent may still need it, and once it has ended Android
                // does not let it begin again from the background.
                if (isOurs && !isHeard()) service.stop()
                arm()
            }
        }
        unplugged = receiver
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(Intent.ACTION_POWER_DISCONNECTED),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
    }

    private fun forgetCharger() {
        unplugged?.let(context::unregisterReceiver)
        unplugged = null
        hasStartedService = false
    }

    private companion object {
        const val JOB_ID = 0x5C2B
        const val ON_BOOT = "service.on_boot"
        const val WHILE_CHARGING = "service.while_charging"
        const val WINDOW_MILLIS = 5L * 60 * 1000
        const val PAUSE_MILLIS = 15L * 60 * 1000
    }
}

internal class ChargingJob : JobService() {
    override fun onStartJob(parameters: JobParameters): Boolean {
        val native = FcNative.of(this)
        val goesOn = native.triggers.plugged(this, parameters)
        if (goesOn || native.service.isRunning) native.wake(NativeWakeReason.CHARGING, null)
        return goesOn
    }

    override fun onStopJob(parameters: JobParameters): Boolean {
        FcNative.of(this).triggers.jobStopped()
        return true
    }
}

/** The phone restarted, the app was updated, or the clock changed. */
internal class SystemReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val native = FcNative.of(context)
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> restarted(
                native,
                // Without a boot it means that somebody uses the app again after stopping it.
                if (native.serviceLog.isNewBoot) NativeServiceStartReason.BOOT else NativeServiceStartReason.APP,
            )
            in QUICK_BOOTS -> restarted(native, NativeServiceStartReason.BOOT)
            Intent.ACTION_MY_PACKAGE_REPLACED -> restarted(native, NativeServiceStartReason.UPDATE)
            // "Every day at nine" is at another moment now, and only Dart can tell which.
            Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED -> {
                native.reminders.clockChanged()
                if (native.alarm.isPending) native.wake(NativeWakeReason.ALARM, goAsync())
            }
            // The system has kept the alarms that are not exact.
            AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> {
                native.reminders.arm()
                native.alarm.arm()
                native.pulse.arm()
            }
        }
    }

    private fun restarted(native: FcNative, reason: NativeServiceStartReason) {
        native.alarm.arm()
        native.reminders.start()
        native.triggers.arm()
        native.places.arm()
        val isWanted = native.triggers.current.onBoot && !native.serviceLog.wasStoppedByUser
        if (isWanted && native.service.startFromBackground(reason)) {
            native.wake(NativeWakeReason.BOOT, goAsync())
        }
        // Looks again soon if Android did not allow it now.
        native.pulse.arm()
    }

    private companion object {
        /** Phones that only seem to switch off send one of these instead, or as well. */
        val QUICK_BOOTS = setOf(
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON",
        )
    }
}
