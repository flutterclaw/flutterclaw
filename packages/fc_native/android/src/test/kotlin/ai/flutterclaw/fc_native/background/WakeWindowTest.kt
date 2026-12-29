package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.NativeLeaseKind
import ai.flutterclaw.fc_native.NativeLease
import ai.flutterclaw.fc_native.NativeWakeReason
import ai.flutterclaw.fc_native.PhoneTest
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Robolectric.buildService
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowJobScheduler

/** A phone that has granted all the urgent work of the day, as Android 12 and later do. */
@Implements(className = "android.app.JobSchedulerImpl", isInAndroidSdk = false)
class SpentQuota : ShadowJobScheduler.ShadowJobSchedulerImpl() {
    @Implementation
    override fun schedule(job: JobInfo): Int =
        if (job.isExpedited) JobScheduler.RESULT_FAILURE else super.schedule(job)
}

class WakeWindowTest : PhoneTest() {
    private val parameters = Shadow.newInstanceOf(JobParameters::class.java)

    private fun startJob(): WakeJob {
        native.runDart(null)
        val job = buildService(WakeJob::class.java).create().get()
        assertTrue(job.onStartJob(parameters))
        return job
    }

    private val WakeJob.isOver get() = shadowOf(this).isJobFinished

    private fun lease(id: String) = NativeLease(id, NativeLeaseKind.TURN, 600, "", "", false)

    @Test
    fun `it lasts as long as there are leases`() {
        val job = startJob()
        pass(Duration.ofSeconds(5))
        native.leases.acquire(lease("a"))
        pass(Duration.ofSeconds(60))
        assertFalse(job.isOver)
        native.leases.acquire(lease("b"))
        native.leases.release("a")
        assertFalse(job.isOver)
        native.leases.release("b")
        assertTrue(job.isOver)
    }

    @Test
    fun `it ends soon when Dart has nothing to do`() {
        val job = startJob()
        pass(Duration.ofSeconds(19))
        assertFalse(job.isOver)
        pass(Duration.ofSeconds(2))
        assertTrue(job.isOver)
    }

    @Test
    fun `when the system takes the time back, the leases end`() {
        val job = startJob()
        native.leases.acquire(lease("a"))
        assertFalse(job.onStopJob(parameters))
        assertTrue(native.leases.isIdle)
    }

    @Test
    fun `a job nobody waits for ends at once`() {
        val job = buildService(WakeJob::class.java).create().get()
        assertNotNull(native)
        assertFalse(job.onStartJob(parameters))
    }

    @Test
    fun `another wake does not make the system stop the one that works`() {
        val job = startJob()
        native.leases.acquire(lease("a"))
        val jobs = application.getSystemService(JobScheduler::class.java)
        // The system still lists the job that runs. Cleared here, so that a new request shows.
        jobs.cancelAll()
        native.wake(NativeWakeReason.ALARM, null)
        settle()
        // The same number again would replace the running job.
        assertEquals(emptyList(), jobs.allPendingJobs)
        assertFalse(job.isOver)
    }

    @Test
    @Config(sdk = [31, 36], shadows = [SpentQuota::class])
    fun `without quota for urgent work it asks for ordinary time`() {
        native.wake(NativeWakeReason.ALARM, null)
        settle()
        val jobs = application.getSystemService(JobScheduler::class.java)
        assertEquals(WakeJob::class.java.name, jobs.allPendingJobs.single().service.className)
    }
}
