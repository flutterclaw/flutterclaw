package ai.flutterclaw.fc_native.surfaces

import android.graphics.Canvas
import androidx.core.graphics.createBitmap
import androidx.core.graphics.drawable.IconCompat

/** Pictures of agents for the system. Main thread only. */
internal object Icons {
    /** Launchers and conversations cut a shape of their own out of the inner two thirds. */
    private const val SIDE = 288
    private const val SEEN = SIDE * 2 / 3
    private const val MOST_KEPT = 6

    /** By colors. A busy agent notifies often, and always looks the same. */
    private val drawn = object : LinkedHashMap<List<Long>, IconCompat>(MOST_KEPT, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<List<Long>, IconCompat>) = size > MOST_KEPT
    }

    /**
     * The orb with [colors], which fills a round shape. In any other the corners have the color
     * of its shadow. Null without colors.
     */
    fun agent(colors: List<Long>?): IconCompat? {
        if (colors?.size != 3) return null
        return drawn.getOrPut(colors) {
            val picture = createBitmap(SIDE, SIDE)
            val canvas = Canvas(picture)
            canvas.drawColor(colors.last().toInt())
            val edge = (SIDE - SEEN) / 2f
            canvas.drawBitmap(Orb.draw(SEEN, colors.map { it.toInt() }, ring = null), edge, edge, null)
            IconCompat.createWithAdaptiveBitmap(picture)
        }
    }
}
