package ai.flutterclaw.fc_native.status

import ai.flutterclaw.fc_native.NativeInfo
import ai.flutterclaw.fc_native.NativeResources
import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import android.os.SystemClock
import android.provider.Settings
import androidx.core.content.pm.PackageInfoCompat

/** What the phone and this build are. */
internal class PhoneInfo(
    private val context: Context,
    private val hasSandbox: Boolean,
    private val hasScreenControl: Boolean,
) {
    fun info(): NativeInfo {
        val app = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_META_DATA)
        val model = model()
        return NativeInfo(
            osVersion = Build.VERSION.RELEASE,
            apiLevel = Build.VERSION.SDK_INT.toLong(),
            manufacturer = Build.MANUFACTURER,
            model = model,
            deviceName = Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
                ?.takeIf { it.isNotBlank() } ?: model,
            isTablet = context.resources.configuration.smallestScreenWidthDp >= TABLET_WIDTH,
            appVersion = app.versionName.orEmpty(),
            buildNumber = PackageInfoCompat.getLongVersionCode(app).toString(),
            packageName = context.packageName,
            flavor = app.applicationInfo?.metaData?.getString(FLAVOR) ?: "play",
            hasSandbox = hasSandbox,
            hasScreenControl = hasScreenControl,
            hasLiveRuns = Build.VERSION.SDK_INT >= 36,
        )
    }

    /** `Pixel 9`, `Samsung SM-S931B`: many manufacturers use names that say nothing alone. */
    private fun model(): String {
        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
        val isKnown = Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true) || maker == "Google"
        return if (isKnown) Build.MODEL else "$maker ${Build.MODEL}"
    }

    fun resources(): NativeResources {
        val memory = ActivityManager.MemoryInfo()
        context.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
        val storage = StatFs(context.filesDir.path)
        return NativeResources(
            totalMemory = memory.totalMem,
            availableMemory = memory.availMem,
            totalStorage = storage.totalBytes,
            freeStorage = storage.availableBytes,
            uptimeSeconds = SystemClock.elapsedRealtime() / 1000,
            isMemoryLow = memory.lowMemory,
            lowMemoryLimit = memory.threshold,
            isDozing = context.getSystemService(PowerManager::class.java).isDeviceIdleMode,
        )
    }

    private companion object {
        /** Set by the app module for each flavor. */
        const val FLAVOR = "ai.flutterclaw.fc_native.flavor"
        const val TABLET_WIDTH = 600
    }
}
