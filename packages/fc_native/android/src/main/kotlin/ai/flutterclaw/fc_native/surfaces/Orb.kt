package ai.flutterclaw.fc_native.surfaces

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import androidx.core.graphics.createBitmap

/**
 * The orb of an agent: three colors that blend behind glass, lit from the top left. The same
 * sphere as in the app, at rest, for places that only take pictures.
 */
internal object Orb {
    private class Stop(val color: Int, val opacity: Float, val at: Float)

    /** [colors] are the light side, the middle and the shadow side. [ring] asks for an answer. */
    fun draw(size: Int, colors: List<Int>, ring: Int?): Bitmap {
        val bitmap = createBitmap(size, size)
        val canvas = Canvas(bitmap)
        val center = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val ringWidth = (size * 0.055f).coerceIn(1.5f, 21f)
        if (ring != null) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = ringWidth
            paint.color = ring
            canvas.drawCircle(center, center, center - ringWidth / 2, paint)
            paint.style = Paint.Style.FILL
        }
        val radius = center - if (ring == null) 0f else ringWidth * 1.9f
        val (light, middle, shade) = colors

        // One layer of light. Positions and lengths are in units of the radius.
        fun wash(x: Float, y: Float, reach: Float, vararg stops: Stop) {
            paint.shader = RadialGradient(
                center + x * radius,
                center + y * radius,
                reach * radius,
                IntArray(stops.size) { fade(stops[it].color, stops[it].opacity) },
                FloatArray(stops.size) { stops[it].at },
                Shader.TileMode.CLAMP,
            )
            canvas.drawCircle(center, center, radius, paint)
        }
        wash(-0.55f, -0.60f, 2.1f, Stop(light, 1f, 0f), Stop(middle, 1f, 0.52f), Stop(shade, 1f, 0.96f))
        wash(0.66f, 0.56f, 1.30f, Stop(shade, 1f, 0f), Stop(shade, 0.6f, 0.42f), Stop(shade, 0f, 1f))
        wash(-0.86f, 0.52f, 1.10f, Stop(light, 0.85f, 0f), Stop(light, 0f, 1f))
        // A ribbon of light: a ring so large that only a part of it crosses the sphere.
        wash(
            1.25f, -1.05f, 1.95f,
            Stop(Color.WHITE, 0f, 0.62f), Stop(Color.WHITE, 0.34f, 0.80f),
            Stop(Color.WHITE, 0.06f, 0.90f), Stop(Color.WHITE, 0f, 1f),
        )
        // The edge falls off into the shadow, which turns the disc into a ball.
        wash(-0.16f, -0.20f, 1.24f, Stop(Color.BLACK, 0f, 0.66f), Stop(Color.BLACK, 0.22f, 1f))
        wash(
            -0.44f, -0.56f, 0.78f,
            Stop(Color.WHITE, 0.62f, 0f), Stop(Color.WHITE, 0.22f, 0.42f), Stop(Color.WHITE, 0f, 1f),
        )
        return bitmap
    }

    private fun fade(color: Int, opacity: Float) =
        Color.argb((opacity * 255).toInt(), Color.red(color), Color.green(color), Color.blue(color))
}
