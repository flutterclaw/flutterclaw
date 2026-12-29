package ai.flutterclaw.fc_native.service

import ai.flutterclaw.fc_native.NativeHold
import ai.flutterclaw.fc_native.core.Settings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.PowerManager
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.core.content.edit

/**
 * Keeps the processor and the Wi-Fi awake while the service runs, as far as the user chose so.
 *
 * Without it the phone sleeps between two packets, and what a sleeping phone misses it hears of
 * at the next pulse. On a charger that costs nothing, so there the phone may stay awake. The hold
 * is a lease like all others: it ends after a time limit unless a pulse renews it. Main thread only.
 */
internal class ServiceHold(
    private val context: Context,
    private val settings: Settings,
    private val main: Handler,
    private val onShutdown: () -> Unit,
) {
    private val power = context.getSystemService(PowerManager::class.java)
    private val processor by lazy {
        power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, NAME).apply { setReferenceCounted(false) }
    }

    // Android 14 and later treat it as the kind for a visible app, which does little here. There
    // is none for a phone that lies around.
    @Suppress("DEPRECATION")
    private val wifi by lazy {
        context.getSystemService(WifiManager::class.java)
            ?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, NAME)
            ?.apply { setReferenceCounted(false) }
    }
    private val thermal: Any? = if (Build.VERSION.SDK_INT >= 29) ThermalListener(::review) else null
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SHUTDOWN -> return onShutdown()
                Intent.ACTION_POWER_CONNECTED -> isPlugged = true
                Intent.ACTION_POWER_DISCONNECTED -> isPlugged = false
            }
            review()
        }
    }

    /** A lock on the Wi-Fi knows no time limit of its own. */
    private val limit = Runnable { release() }
    private var isWatching = false
    private var isPlugged = false

    /** Kept, because the service can start before Dart does. */
    var wanted: NativeHold
        get() {
            val name = settings.preferences.getString(HOLD, null)
            return NativeHold.entries.firstOrNull { it.name == name } ?: NativeHold.NEVER
        }
        set(value) {
            settings.preferences.edit { putString(HOLD, value.name) }
            review()
        }

    var isServiceRunning = false
        set(value) {
            if (value == field) return
            field = value
            if (value) watch() else forget()
            review()
        }

    /** Compares what should be with what is, and renews what goes on. */
    fun review() {
        val holds = isServiceRunning && when (wanted) {
            NativeHold.NEVER -> false
            NativeHold.WHILE_CHARGING -> isPlugged && !isHot()
            NativeHold.ALWAYS -> true
        }
        if (!holds) return release()
        main.removeCallbacks(limit)
        // First, so that the processor is still awake for it.
        main.postDelayed(limit, LIMIT_MILLIS)
        processor.acquire(LIMIT_MILLIS)
        wifi?.takeUnless { it.isHeld }?.acquire()
    }

    private fun release() {
        main.removeCallbacks(limit)
        wifi?.takeIf { it.isHeld }?.release()
        processor.takeIf { it.isHeld }?.release()
    }

    private fun watch() {
        isWatching = true
        isPlugged = (battery()?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_SHUTDOWN)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        if (Build.VERSION.SDK_INT >= 29) power.addThermalStatusListener(thermal as ThermalListener)
    }

    private fun forget() {
        if (!isWatching) return
        isWatching = false
        context.unregisterReceiver(receiver)
        if (Build.VERSION.SDK_INT >= 29) power.removeThermalStatusListener(thermal as ThermalListener)
    }

    /** A phone that charges in the sun or under a pillow gets the chance to cool down. */
    private fun isHot(): Boolean {
        if (Build.VERSION.SDK_INT >= 29 && power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE) return true
        return (battery()?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0) >= HOT_TENTHS
    }

    /** A broadcast that stays; without a receiver this only reads it. */
    private fun battery(): Intent? = ContextCompat.registerReceiver(
        context,
        null,
        IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        ContextCompat.RECEIVER_NOT_EXPORTED,
    )

    @RequiresApi(29)
    private class ThermalListener(private val onChange: () -> Unit) : PowerManager.OnThermalStatusChangedListener {
        override fun onThermalStatusChanged(status: Int) = onChange()
    }

    private companion object {
        const val NAME = "FlutterClaw:service"
        const val HOLD = "service.hold"

        /** Longer than the longest time between two pulses. */
        const val LIMIT_MILLIS = 60L * 60 * 1000

        /** 45 °C, in the tenths of a degree that Android counts in. */
        const val HOT_TENTHS = 450
    }
}
