package ai.flutterclaw.fc_native.line

import ai.flutterclaw.fc_native.PhoneTest
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Looper
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.AudioDeviceInfoBuilder
import org.robolectric.shadows.ShadowAudioManager

/** The headphones are gone when they are chosen, which only the service of the system knows yet. */
@Implements(AudioManager::class)
class GoneHeadphones : ShadowAudioManager() {
    @Implementation
    override fun setCommunicationDevice(device: AudioDeviceInfo): Boolean =
        throw IllegalArgumentException("invalid device type: ${device.type}")
}

class SystemLineSoundTest : PhoneTest() {
    private val audio = application.getSystemService(AudioManager::class.java)

    private fun device(type: Int): AudioDeviceInfo = AudioDeviceInfoBuilder.newBuilder().setType(type).build()

    @Test
    fun `sets the phone up for a call and puts it back`() {
        val sound = SystemLineSound.open(application)
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audio.mode)
        assertTrue(sound.waiting > 0)
        assertTrue(sound.read(ByteArray(LinePump.HEARD_BYTES)))
        assertTrue(sound.write(ByteArray(1920), 0, 1920))
        sound.flush()
        sound.end()
        sound.release()
        assertEquals(AudioManager.MODE_NORMAL, audio.mode)
    }

    @Test
    fun `prefers headphones, and the loudspeaker to the ear`() {
        val speaker = device(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
        val headset = device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
        shadowOf(audio).setAvailableCommunicationDevices(
            listOf(device(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE), speaker),
        )
        val route = CallRoute(audio)
        route.open()
        assertEquals(speaker.type, audio.communicationDevice?.type)

        shadowOf(audio).setAvailableCommunicationDevices(listOf(speaker, headset))
        shadowOf(audio).addOutputDevice(headset, true)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(headset.type, audio.communicationDevice?.type)

        route.close()
        assertNull(audio.communicationDevice)
        route.close()
    }

    @Test
    @Config(sdk = [30])
    fun `switches the loudspeaker on before Android 12`() {
        val route = CallRoute(audio)
        route.open()
        assertTrue(audio.isSpeakerphoneOn)
        route.close()
        assertEquals(false, audio.isSpeakerphoneOn)
        assertEquals(AudioManager.MODE_NORMAL, audio.mode)
    }

    @Test
    @Config(sdk = [31, 36], shadows = [GoneHeadphones::class])
    fun `a call goes on when headphones vanish while they are chosen`() {
        shadowOf(audio).setAvailableCommunicationDevices(listOf(device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO)))
        val route = CallRoute(audio)
        route.open()
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audio.mode)
        route.close()
        assertEquals(AudioManager.MODE_NORMAL, audio.mode)
    }
}
