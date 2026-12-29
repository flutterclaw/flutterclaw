package ai.flutterclaw.fc_native.status

import ai.flutterclaw.fc_native.NativeStatus
import ai.flutterclaw.fc_native.NativeThermal
import ai.flutterclaw.fc_native.engine.UiState
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager.ACTION_RESTRICT_BACKGROUND_CHANGED
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.PowerManager
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import java.util.TimeZone

/**
 * The state of the phone, read when somebody asks and reported when the system says that it
 * changed. Nothing is polled. Main thread only.
 */
internal class StatusMonitor(
    private val context: Context,
    private val main: Handler,
    private val network: NetworkState,
    private val ui: UiState,
    private val onChange: (NativeStatus) -> Unit,
) : UiState.Listener {
    private val power = context.getSystemService(PowerManager::class.java)
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = changed()
    }
    private val battery = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = changed()
    }
    private val report = Runnable { reportIfDifferent() }
    private val thermal: Any? = if (Build.VERSION.SDK_INT >= 29) ThermalListener(::changed) else null
    private var isRunning = false
    private var isBatteryWatched = false
    private var last: NativeStatus? = null

    init {
        ui.listen(this)
    }

    fun start() {
        if (isRunning) return
        isRunning = true
        val filter = IntentFilter().apply {
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            addAction(ACTION_RESTRICT_BACKGROUND_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_LOCALE_CHANGED)
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_BATTERY_LOW)
            addAction(Intent.ACTION_BATTERY_OKAY)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        if (Build.VERSION.SDK_INT >= 29) power.addThermalStatusListener(thermal as ThermalListener)
        network.listen { main.post(::changed) }
        watchBattery(ui.isForeground)
        changed()
    }

    fun stop() {
        if (!isRunning) return
        isRunning = false
        context.unregisterReceiver(receiver)
        if (Build.VERSION.SDK_INT >= 29) power.removeThermalStatusListener(thermal as ThermalListener)
        network.stop()
        watchBattery(false)
        main.removeCallbacks(report)
        last = null
    }

    override fun onForeground(isForeground: Boolean) {
        if (!isRunning) return
        watchBattery(isForeground)
        // At once: what an agent may do depends on it.
        reportIfDifferent()
    }

    /**
     * This broadcast also comes for every change of the voltage. While nobody looks at the
     * percentage, the charger and the two thresholds of the system are enough, and [read] always
     * has the current value.
     */
    private fun watchBattery(isOn: Boolean) {
        if (isOn == isBatteryWatched) return
        isBatteryWatched = isOn
        if (isOn) {
            ContextCompat.registerReceiver(context, battery, BATTERY, ContextCompat.RECEIVER_NOT_EXPORTED)
        } else {
            context.unregisterReceiver(battery)
        }
    }

    /** Joins the many signals of one change, such as switching from Wi-Fi to mobile data. */
    private fun changed() {
        if (!isRunning) return
        main.removeCallbacks(report)
        main.postDelayed(report, SETTLE_MILLIS)
    }

    private fun reportIfDifferent() {
        main.removeCallbacks(report)
        val status = read()
        if (status == last) return
        last = status
        onChange(status)
    }

    fun read(): NativeStatus {
        // A broadcast that stays; without a receiver this only reads it.
        val battery = ContextCompat.registerReceiver(context, null, BATTERY, ContextCompat.RECEIVER_NOT_EXPORTED)
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val net = network.read()
        return NativeStatus(
            batteryPercent = if (level >= 0 && scale > 0) level * 100L / scale else null,
            isCharging = battery?.let { it.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0 },
            isLowPowerMode = power.isPowerSaveMode,
            thermal = if (Build.VERSION.SDK_INT >= 29) thermal() else NativeThermal.NOMINAL,
            transport = net.transport,
            isOnline = net.isOnline,
            isProven = net.isProven,
            isMetered = net.isMetered,
            isConstrained = net.isConstrained,
            hasVpn = net.hasVpn,
            localAddresses = net.localAddresses,
            timeZone = TimeZone.getDefault().id,
            locale = context.resources.configuration.locales[0].toLanguageTag(),
            isForeground = ui.isForeground,
        )
    }

    @RequiresApi(29)
    private fun thermal() = when (power.currentThermalStatus) {
        PowerManager.THERMAL_STATUS_NONE -> NativeThermal.NOMINAL
        PowerManager.THERMAL_STATUS_LIGHT, PowerManager.THERMAL_STATUS_MODERATE -> NativeThermal.FAIR
        PowerManager.THERMAL_STATUS_SEVERE -> NativeThermal.SERIOUS
        else -> NativeThermal.CRITICAL
    }

    @RequiresApi(29)
    private class ThermalListener(private val onChange: () -> Unit) : PowerManager.OnThermalStatusChangedListener {
        override fun onThermalStatusChanged(status: Int) = onChange()
    }

    private companion object {
        val BATTERY = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        const val SETTLE_MILLIS = 100L
    }
}
