package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.core.Failures
import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/** One short vibration, to be noticed. */
internal object Vibration {
    private const val MILLIS = 500L

    fun start(context: Context) {
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            context.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Vibrator::class.java)
        }
        if (!vibrator.hasVibrator()) throw Failures.unsupported("This device cannot vibrate")
        val effect = VibrationEffect.createOneShot(MILLIS, VibrationEffect.DEFAULT_AMPLITUDE)
        // From the background only what is meant as a notification can be felt, and it keeps to
        // what the user has set for those.
        if (Build.VERSION.SDK_INT >= 33) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_NOTIFICATION))
        } else {
            val usage = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build()
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, usage)
        }
    }
}
