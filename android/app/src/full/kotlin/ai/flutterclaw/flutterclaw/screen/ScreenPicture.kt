package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.NativeError
import android.accessibilityservice.AccessibilityService
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.view.Display
import androidx.annotation.RequiresApi
import androidx.core.graphics.scale
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay

/** Pictures of the screen. Windows that forbid pictures are black in them. */
internal object ScreenPicture {
    suspend fun take(service: AccessibilityService): Bitmap {
        if (Build.VERSION.SDK_INT < 30) throw NativeError("unsupported", "Pictures of the screen need Android 11")
        capture(service)?.let { return it }
        // The system allows one picture per third of a second, and one per second on Android 11.
        delay(if (Build.VERSION.SDK_INT >= 31) 350 else 1_050)
        return capture(service) ?: throw NativeError("failed", "The phone takes no more pictures now")
    }

    /** Null when the last picture was a moment ago. */
    @RequiresApi(30)
    private suspend fun capture(service: AccessibilityService): Bitmap? {
        val result = CompletableDeferred<Bitmap?>()
        val callback = object : AccessibilityService.TakeScreenshotCallback {
            override fun onSuccess(screenshot: AccessibilityService.ScreenshotResult) {
                val picture = screenshot.hardwareBuffer.use { Bitmap.wrapHardwareBuffer(it, screenshot.colorSpace) }
                if (picture == null) fail("unreadable") else result.complete(picture)
            }

            override fun onFailure(error: Int) {
                if (error == AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT) {
                    result.complete(null)
                } else {
                    fail("error $error")
                }
            }

            private fun fail(reason: String) {
                result.completeExceptionally(NativeError("failed", "The phone took no picture ($reason)"))
            }
        }
        service.takeScreenshot(Display.DEFAULT_DISPLAY, service.mainExecutor, callback)
        return result.await()
    }

    /** A JPEG in which [hidden] is painted over. */
    fun encode(screen: Bitmap, hidden: List<Rect>, maxSide: Int, quality: Int): ByteArray {
        val factor = (maxSide.toFloat() / maxOf(screen.width, screen.height)).coerceAtMost(1f)
        // A picture in the memory of the GPU cannot be painted on.
        val soft = screen.copy(Bitmap.Config.ARGB_8888, true)
            ?: throw NativeError("failed", "There is not enough memory for the picture")
        screen.recycle()
        // Before it gets smaller, so that no edge of a letter is left.
        val canvas = Canvas(soft)
        val black = Paint().apply { color = Color.BLACK }
        hidden.forEach { canvas.drawRect(it, black) }
        val picture = if (factor == 1f) {
            soft
        } else {
            soft.scale((soft.width * factor).toInt().coerceAtLeast(1), (soft.height * factor).toInt().coerceAtLeast(1))
                .also { soft.recycle() }
        }
        val jpeg = ByteArrayOutputStream()
        picture.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(1, 100), jpeg)
        picture.recycle()
        return jpeg.toByteArray()
    }
}
