package ai.flutterclaw.fc_native.background

import ai.flutterclaw.fc_native.NativeBackgroundLimits
import ai.flutterclaw.fc_native.NativeExit
import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE
import android.app.ApplicationExitInfo
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import android.os.PowerManager
import androidx.annotation.RequiresApi

/** What the system does to our work, for the screen that explains it to the user. */
internal class BackgroundReport(private val context: Context) {
    private val activities = context.getSystemService(ActivityManager::class.java)

    fun limits() = NativeBackgroundLimits(
        isExemptFromBatteryOptimization = context.getSystemService(PowerManager::class.java)
            .isIgnoringBatteryOptimizations(context.packageName),
        isBackgroundRestricted = Build.VERSION.SDK_INT >= 28 && activities.isBackgroundRestricted,
        standbyBucket = if (Build.VERSION.SDK_INT >= 28) bucket() else null,
        isBackgroundRefreshOn = true,
    )

    @RequiresApi(28)
    private fun bucket(): String {
        val bucket = context.getSystemService(UsageStatsManager::class.java).appStandbyBucket
        return when {
            bucket <= UsageStatsManager.STANDBY_BUCKET_ACTIVE -> "active"
            bucket <= UsageStatsManager.STANDBY_BUCKET_WORKING_SET -> "workingSet"
            bucket <= UsageStatsManager.STANDBY_BUCKET_FREQUENT -> "frequent"
            bucket <= UsageStatsManager.STANDBY_BUCKET_RARE -> "rare"
            else -> "restricted"
        }
    }

    /** Android 10 and older do not tell. */
    fun lastExit(): NativeExit? {
        if (Build.VERSION.SDK_INT < 30) return null
        // The newest comes first. Web pages have processes of their own.
        return activities.getHistoricalProcessExitReasons(null, 0, 0)
            .firstOrNull { it.processName == context.packageName }
            ?.let { NativeExit(it.timestamp, reason(it), it.importance == IMPORTANCE_FOREGROUND_SERVICE) }
    }

    @RequiresApi(30)
    private fun reason(exit: ApplicationExitInfo): String = when (exit.reason) {
        ApplicationExitInfo.REASON_USER_REQUESTED, ApplicationExitInfo.REASON_USER_STOPPED -> "user"
        ApplicationExitInfo.REASON_CRASH, ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "memory"
        ApplicationExitInfo.REASON_PACKAGE_UPDATED -> "update"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE,
        ApplicationExitInfo.REASON_FREEZER,
        ApplicationExitInfo.REASON_SIGNALED,
        ApplicationExitInfo.REASON_PERMISSION_CHANGE,
        ApplicationExitInfo.REASON_PACKAGE_STATE_CHANGE,
        -> "system"
        else -> "other"
    }
}
