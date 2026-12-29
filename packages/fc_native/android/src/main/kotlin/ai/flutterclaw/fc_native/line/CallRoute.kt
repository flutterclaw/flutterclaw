package ai.flutterclaw.fc_native.line

import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi

/**
 * Where the sound of a call goes: to headphones when there are some, otherwise to the loudspeaker.
 * By itself Android would play it into the ear, as with a phone at the head. Open and closed on any
 * thread.
 */
internal class CallRoute(private val audio: AudioManager) {
    private val main = Handler(Looper.getMainLooper())
    private var before = AudioManager.MODE_NORMAL
    private var isOpen = false
    private var isOnBluetooth = false

    /** Headphones that come and go during the call. Called once at the start as well. */
    private val watch = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = choose()

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = choose()
    }

    @Synchronized
    fun open() {
        before = audio.mode
        isOpen = true
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        choose()
        audio.registerAudioDeviceCallback(watch, main)
    }

    @Synchronized
    fun close() {
        if (!isOpen) return
        isOpen = false
        audio.unregisterAudioDeviceCallback(watch)
        if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice() else letGoOld()
        audio.mode = before
    }

    @Synchronized
    private fun choose() {
        if (!isOpen) return
        if (Build.VERSION.SDK_INT >= 31) chooseDevice() else chooseOld()
    }

    @RequiresApi(31)
    private fun chooseDevice() {
        val all = audio.availableCommunicationDevices
        val best = PREFERRED.firstNotNullOfOrNull { type -> all.find { it.type == type } } ?: return
        if (audio.communicationDevice == best) return
        try {
            audio.setCommunicationDevice(best)
        } catch (_: IllegalArgumentException) {
            // It went away just now. The system reports that too, and then another one is chosen.
        }
    }

    @Suppress("DEPRECATION") // Its successor comes with Android 12.
    private fun chooseOld() {
        val types = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }.toSet()
        val hasBluetooth = AudioDeviceInfo.TYPE_BLUETOOTH_SCO in types && audio.isBluetoothScoAvailableOffCall
        val hasWire = types.any { it in WIRED }
        useBluetooth(hasBluetooth)
        audio.isSpeakerphoneOn = !hasBluetooth && !hasWire
    }

    @Suppress("DEPRECATION")
    private fun letGoOld() {
        useBluetooth(false)
        audio.isSpeakerphoneOn = false
    }

    /** Android counts how often it was started. */
    @Suppress("DEPRECATION")
    private fun useBluetooth(isWanted: Boolean) {
        if (isWanted == isOnBluetooth) return
        isOnBluetooth = isWanted
        if (isWanted) audio.startBluetoothSco() else audio.stopBluetoothSco()
        audio.isBluetoothScoOn = isWanted
    }

    private companion object {
        val WIRED = listOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET,
        )

        /** Headphones the user has put on come first. */
        @get:RequiresApi(31)
        val PREFERRED
            get() = listOf(
                AudioDeviceInfo.TYPE_BLE_HEADSET,
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                AudioDeviceInfo.TYPE_HEARING_AID,
            ) + WIRED + AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
    }
}
