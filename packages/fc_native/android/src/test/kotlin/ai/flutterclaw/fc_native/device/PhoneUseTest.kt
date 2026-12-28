package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.Clipboard
import ai.flutterclaw.fc_native.DevicePermission
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeSettingsPage
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.SettingsPages
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.engine.ActivityCalls
import ai.flutterclaw.fc_native.status.PhoneInfo
import android.Manifest.permission.READ_MEDIA_IMAGES
import android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED
import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.media.AudioManager
import android.net.Uri
import android.os.PowerManager
import android.os.VibratorManager
import android.provider.Settings as SystemSettings
import java.io.File
import java.nio.file.Files
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.runBlocking
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** What agents do with the phone itself. */
class PhoneUseTest : PhoneTest() {
    private val permissions = Permissions(application, Settings(application))
    private val steps = Steps(application, Settings(application), permissions, MainScope())
    private val device get() = DeviceApi(application, native.ui, ActivityCalls(native.ui), permissions, steps)
    private val audio = application.getSystemService(AudioManager::class.java)

    @Test
    fun `the volume is a part of the most there is`() = runBlocking {
        val most = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        assertEquals(1.0, device.volume(7.0))
        assertEquals(most, audio.getStreamVolume(AudioManager.STREAM_MUSIC))
        assertEquals(0.0, device.volume(0.0))
        assertEquals(0.0, device.volume(null))
    }

    @Test
    @Config(sdk = [31, 36])
    fun `it vibrates without a window`() = runBlocking {
        val vibrator = shadowOf(application.getSystemService(VibratorManager::class.java).defaultVibrator)
        vibrator.setHasVibrator(true)
        device.vibrate()
        assertTrue(vibrator.isVibrating)
        vibrator.setHasVibrator(false)
        assertEquals("unsupported", assertFailsWith<NativeError> { device.vibrate() }.code)
    }

    @Test
    fun `some photos are not all photos`() = runBlocking {
        shadowOf(application.packageManager).getInternalMutablePackageInfo(application.packageName)
            .requestedPermissions = arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VISUAL_USER_SELECTED)
        assertEquals(DevicePermission.NOT_DETERMINED, device.photosPermission())
        shadow.grantPermissions(READ_MEDIA_VISUAL_USER_SELECTED)
        assertEquals(DevicePermission.LIMITED, device.photosPermission())
        shadow.grantPermissions(READ_MEDIA_IMAGES)
        assertEquals(DevicePermission.GRANTED, device.photosPermission())
    }

    @Test
    fun `a secret is marked for previews and keyboards, and other text is not`() {
        val clipboard = Clipboard(application, native.ui, Dispatchers.Unconfined)
        val manager = application.getSystemService(ClipboardManager::class.java)
        fun isSensitive() = manager.primaryClip!!.description.extras
            ?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE) ?: false
        clipboard.copy("fc_1", isSecret = true)
        assertEquals("fc_1", manager.primaryClip!!.getItemAt(0).text)
        assertTrue(isSensitive())
        clipboard.copy("Hello", isSecret = false)
        assertFalse(isSensitive())
    }

    @Test
    fun `what was copied becomes files of ours, and text does not`() = runBlocking {
        val directory = Files.createTempDirectory("pasted").toFile()
        val clipboard = Clipboard(application, native.ui, Dispatchers.Unconfined)
        val manager = application.getSystemService(ClipboardManager::class.java)
        val picture = Uri.parse("content://org.other/1")
        shadowOf(application.contentResolver).registerInputStream(picture, "PNG".byteInputStream())
        val clip = ClipData("", arrayOf("image/png"), ClipData.Item(picture))
        // Only another app may be read, or it could make us hand over what is ours.
        clip.addItem(ClipData.Item(Uri.fromFile(File(application.filesDir, "secret"))))
        clip.addItem(ClipData.Item("text"))
        manager.setPrimaryClip(clip)
        assertEquals("background", assertFailsWith<NativeError> { clipboard.files(directory.path) }.code)
        open()
        val file = clipboard.files(directory.path).single()
        assertEquals("image/png" to 3L, file.mimeType to file.size)
        assertTrue(File(file.path).startsWith(directory))
        assertEquals("PNG", File(file.path).readText())
        directory.deleteRecursively()
        Unit
    }

    @Test
    fun `pages of the settings`() {
        val pages = SettingsPages(application)
        val actions = mapOf(
            NativeSettingsPage.WIFI to SystemSettings.ACTION_WIFI_SETTINGS,
            NativeSettingsPage.BLUETOOTH to SystemSettings.ACTION_BLUETOOTH_SETTINGS,
            NativeSettingsPage.LOCATION to SystemSettings.ACTION_LOCATION_SOURCE_SETTINGS,
            NativeSettingsPage.DISPLAY to SystemSettings.ACTION_DISPLAY_SETTINGS,
            NativeSettingsPage.SOUND to SystemSettings.ACTION_SOUND_SETTINGS,
            NativeSettingsPage.BATTERY to SystemSettings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
        )
        for ((page, action) in actions) {
            pages.open(page)
            assertEquals(action, shadow.nextStartedActivity.action)
        }
    }

    @Test
    fun `it says when memory is short and when the phone sleeps`() {
        val info = PhoneInfo(application, hasSandbox = false, hasScreenControl = false)
        assertFalse(info.resources().isDozing)
        shadowOf(application.getSystemService(Context.POWER_SERVICE) as PowerManager).setIsDeviceIdleMode(true)
        shadowOf(application.getSystemService(ActivityManager::class.java)).setMemoryInfo(
            ActivityManager.MemoryInfo().apply {
                lowMemory = true
                threshold = 500
            },
        )
        val now = info.resources()
        assertTrue(now.isDozing && now.isMemoryLow)
        assertEquals(500, now.lowMemoryLimit)
    }
}
