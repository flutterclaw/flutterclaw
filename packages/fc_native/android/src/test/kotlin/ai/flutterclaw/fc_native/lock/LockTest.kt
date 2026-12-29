package ai.flutterclaw.fc_native.lock

import ai.flutterclaw.fc_native.NativeCover
import ai.flutterclaw.fc_native.NativeError
import ai.flutterclaw.fc_native.NativeLockKind
import ai.flutterclaw.fc_native.NativeUnlock
import ai.flutterclaw.fc_native.PhoneTest
import ai.flutterclaw.fc_native.TestActivity
import ai.flutterclaw.fc_native.engine.ActivityCalls
import ai.flutterclaw.fc_native.engine.WindowFlags
import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.view.ViewGroup
import android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
import android.view.WindowManager.LayoutParams.FLAG_SECURE
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Before
import org.junit.Test
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowBiometricManager

/** The door of the app. */
class LockTest : PhoneTest() {
    private val owner by lazy { Owner(application, native.ui, ActivityCalls(native.ui)) }
    private val keyguard = shadowOf(application.getSystemService(KeyguardManager::class.java))
    private val biometrics by lazy {
        Shadow.extract<ShadowBiometricManager>(application.getSystemService(BiometricManager::class.java))
    }

    /** The phone of Robolectric begins with a sensor that is ready. */
    @Before
    fun forgetSensor() {
        if (Build.VERSION.SDK_INT >= 29) biometrics.setCanAuthenticate(false)
    }

    @Test
    fun `a phone without a screen lock opens for everybody`() = runBlocking {
        keyguard.setIsDeviceSecure(false)
        assertEquals(NativeLockKind.NONE, owner.kind())
        open()
        assertEquals(NativeUnlock.NO_LOCK, owner.unlock("FlutterClaw", ""))
        keyguard.setIsDeviceSecure(true)
        assertEquals(NativeLockKind.CODE, owner.kind())
    }

    @Test
    fun `the sensor is named when there is only one, and used`() {
        keyguard.setIsDeviceSecure(true)
        val features = shadowOf(application.packageManager)
        features.setSystemFeature(PackageManager.FEATURE_FINGERPRINT, true)
        assertEquals(NativeLockKind.CODE, owner.kind())
        biometrics.setCanAuthenticate(true)
        assertEquals(NativeLockKind.TOUCH, owner.kind())
        features.setSystemFeature(PackageManager.FEATURE_FACE, true)
        assertEquals(NativeLockKind.OTHER, owner.kind())
    }

    @Test
    fun `nobody is asked behind another app`() = runBlocking {
        keyguard.setIsDeviceSecure(true)
        val error = assertFailsWith<NativeError> { owner.unlock("FlutterClaw", "") }
        assertEquals("background", error.code)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    @Config(sdk = [28])
    fun `the page of the system asks before Android 10`() {
        keyguard.setIsDeviceSecure(true)
        val activity = open().get()
        val scope = CoroutineScope(Dispatchers.Main.immediate)
        for ((result, answer) in listOf(
            Activity.RESULT_CANCELED to NativeUnlock.CANCELLED,
            Activity.RESULT_OK to NativeUnlock.YES,
        )) {
            val asked = scope.async { owner.unlock("FlutterClaw", "It is you") }
            settle()
            val page = assertNotNull(shadowOf(activity).nextStartedActivityForResult)
            assertFalse(asked.isCompleted)
            shadowOf(activity).receiveResult(page.intent, result, null)
            settle()
            assertEquals(answer, asked.getCompleted())
        }
    }

    @Test
    fun `an error says who is there`() {
        assertEquals(NativeUnlock.CANCELLED, Owner.meaning(BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED))
        assertEquals(NativeUnlock.NO_LOCK, Owner.meaning(BiometricPrompt.BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL))
        assertEquals(NativeUnlock.REFUSED, Owner.meaning(BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT))
        assertNull(Owner.meaning(BiometricPrompt.BIOMETRIC_ERROR_HW_UNAVAILABLE))
    }

    @Test
    fun `an absence is known, and whether the app sent the user away itself`() {
        val absences = native.absences
        val activity = open()
        assertNull(absences.last)
        activity.pause().stop()
        pass(Duration.ofMinutes(20))
        val away = assertNotNull(absences.last)
        assertTrue(away.millis >= Duration.ofMinutes(20).toMillis())
        assertFalse(away.isErrand)

        activity.restart().resume()
        activity.get().startActivityForResult(Intent(application, TestActivity::class.java), 1)
        activity.pause().stop()
        assertTrue(assertNotNull(absences.last).isErrand)

        // A link leads to another app, and nothing comes back from there.
        activity.restart().resume()
        activity.get().startActivity(Intent(application, TestActivity::class.java))
        activity.pause().stop()
        assertFalse(assertNotNull(absences.last).isErrand)

        // Something that did not cover the app is no excuse for what comes later.
        activity.restart().resume()
        activity.get().startActivityForResult(Intent(application, TestActivity::class.java), 1)
        pass(Duration.ofSeconds(10))
        activity.pause().stop()
        assertFalse(assertNotNull(absences.last).isErrand)
    }

    @Test
    fun `the window is covered from leaving until Dart has decided`() {
        val cover = WindowCover(native.ui, WindowFlags(native.ui)).also(native.ui::listen)
        val activity = open()
        val decor = activity.get().window.decorView as ViewGroup
        val bare = decor.childCount
        activity.pause().stop()
        assertEquals(bare, decor.childCount)
        activity.restart().resume()

        cover.set(NativeCover(0xff000000, 0xffffffff))
        assertEquals(bare, decor.childCount)
        activity.pause().stop()
        cover.reveal()
        assertEquals(bare + 1, decor.childCount)
        activity.restart().resume()
        assertEquals(bare + 1, decor.childCount)
        cover.reveal()
        assertEquals(bare, decor.childCount)

        activity.pause().stop().destroy()
        val next = open()
        val other = next.get().window.decorView as ViewGroup
        assertEquals(bare + 1, other.childCount)
        cover.set(null)
        assertEquals(bare, other.childCount)
    }

    @Test
    @Config(sdk = [31])
    fun `before Android 13 only a private window stays out of the list of recent apps`() {
        val flags = WindowFlags(native.ui)
        val window = open().get().window
        flags.isOutOfRecents = true
        assertTrue(window.attributes.flags and FLAG_SECURE != 0)
        flags.isPrivate = true
        flags.isOutOfRecents = false
        assertTrue(window.attributes.flags and FLAG_SECURE != 0)
        flags.isPrivate = false
        assertFalse(window.attributes.flags and FLAG_SECURE != 0)
    }

    @Test
    fun `since Android 13 screenshots stay possible`() {
        val flags = WindowFlags(native.ui)
        val window = open().get().window
        flags.isOutOfRecents = true
        assertFalse(window.attributes.flags and FLAG_SECURE != 0)
    }

    @Test
    fun `a dimmed screen stays dim in a new window and gets its light back`() {
        val flags = WindowFlags(native.ui).also(native.ui::listen)
        val first = open()
        assertEquals(BRIGHTNESS_OVERRIDE_NONE, first.get().window.attributes.screenBrightness)
        flags.isDimmed = true
        assertEquals(0.05f, first.get().window.attributes.screenBrightness)
        first.pause().stop().destroy()

        val next = open()
        assertEquals(0.05f, next.get().window.attributes.screenBrightness)
        flags.isDimmed = false
        assertEquals(BRIGHTNESS_OVERRIDE_NONE, next.get().window.attributes.screenBrightness)
    }
}
