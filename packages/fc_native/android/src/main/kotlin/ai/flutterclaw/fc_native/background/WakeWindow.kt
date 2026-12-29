package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.FcNative
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler

/**
 * Time to work after something woke the process without a window: an alarm, a button of a
 * notification, a place.
 *
 * A broadcast alone gives a few seconds, which is not enough to start Dart and answer a
 * question. The job keeps the process, and its network, for as long as there are leases, and at
 * most for the minutes that the system grants. Work beyond that needs the service.
 */
internal class WakeWindow(
    private val context: Context,
    private val main: Handler,
    private val leases: Leases,
    private val isKeptOtherwise: () -> Boolean,
) {
    private var broadcast: BroadcastReceiver.PendingResult? = null
    private var job: Pair<JobService, JobParameters>? = null
    private var isStarting = false
    private val finishBroadcast = Runnable { endBroadcast() }
    private val endStart = Runnable {
        isStarting = false
        review()
    }

    /** [pending] comes from `goAsync()`. */
    fun open(pending: BroadcastReceiver.PendingResult?) {
        endBroadcast()
        broadcast = pending
        main.postDelayed(finishBroadcast, BROADCAST_MILLIS)
        isStarting = true
        main.removeCallbacks(endStart)
        main.postDelayed(endStart, START_MILLIS)
        // Asking again would make the system stop the job that runs, and all its work with it.
        if (isKeptOtherwise() || job != null) return
        // Android refuses it once the few minutes that it grants for this each day are used up.
        if (Build.VERSION.SDK_INT >= 31 && schedule { setExpedited(true) }) return
        // Starts at once as well while the phone is awake, but the system can let it wait.
        schedule { setOverrideDeadline(0) }
    }

    private fun schedule(kind: JobInfo.Builder.() -> Unit): Boolean {
        val info = JobInfo.Builder(JOB_ID, ComponentName(context, WakeJob::class.java)).apply(kind).build()
        return context.getSystemService(JobScheduler::class.java).schedule(info) == JobScheduler.RESULT_SUCCESS
    }

    fun started(service: JobService, parameters: JobParameters): Boolean {
        job = service to parameters
        endBroadcast()
        review()
        return job != null
    }

    /** The system takes the time back. */
    fun stopped() {
        job = null
        if (!isKeptOtherwise()) leases.expireAll()
    }

    /** The first lease means that Dart is there; without a lease nothing is left to do. */
    fun leasesChanged() {
        if (!leases.isIdle) {
            isStarting = false
            main.removeCallbacks(endStart)
            // A job that is about to start needs the process to stay important until then.
            if (isKeptOtherwise()) endBroadcast()
        }
        review()
    }

    /** Ends the job as soon as nothing needs it. */
    private fun review() {
        val (service, parameters) = job ?: return
        if (isStarting || !leases.isIdle) return
        job = null
        service.jobFinished(parameters, false)
    }

    private fun endBroadcast() {
        main.removeCallbacks(finishBroadcast)
        broadcast?.finish()
        broadcast = null
    }

    private companion object {
        const val JOB_ID = 0x5C2A

        /** Below the ten seconds after which Android reports an app that does not answer. */
        const val BROADCAST_MILLIS = 8_000L

        /** For Dart to start and to take a lease. */
        const val START_MILLIS = 20_000L
    }
}

internal class WakeJob : JobService() {
    private val window get() = FcNative.of(this).wakeWindow

    override fun onStartJob(parameters: JobParameters) = window.started(this, parameters)

    override fun onStopJob(parameters: JobParameters): Boolean {
        window.stopped()
        return false
    }
}
