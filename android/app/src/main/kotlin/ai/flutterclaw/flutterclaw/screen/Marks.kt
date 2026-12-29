package ai.flutterclaw.flutterclaw.screen

import ai.flutterclaw.fc_native.ScreenMark
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface

/**
 * Draws the numbers of a list on a picture of the screen, so that both speak of the same things and
 * a control without a name can be told by its look.
 */
internal object Marks {
    /** All dark enough for white numbers. */
    private val COLORS = intArrayOf(
        0xFFB3261E.toInt(), 0xFF0B57D0.toInt(), 0xFF146C2E.toInt(), 0xFF7B1FA2.toInt(), 0xFF8A4B00.toInt(),
    )
    private const val TEXT_SIZE = 17f
    private const val PADDING = 3f

    /** [factor] is the size of the picture compared with the screen. */
    fun draw(canvas: Canvas, marks: List<ScreenMark>, factor: Float) {
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = TEXT_SIZE
            typeface = Typeface.DEFAULT_BOLD
        }
        val fill = Paint()
        val line = Paint().apply {
            style = Paint.Style.STROKE
            strokeWidth = 2f
        }
        val boxes = marks.map {
            RectF(it.left * factor, it.top * factor, it.right * factor, it.bottom * factor)
        }
        val height = TEXT_SIZE + PADDING
        val widths = marks.map { text.measureText("${it.number}") + 2 * PADDING }
        val labels = place(boxes, widths, height, RectF(0f, 0f, canvas.width.toFloat(), canvas.height.toFloat()))
        for ((index, mark) in marks.withIndex()) {
            val color = COLORS[mark.number.mod(COLORS.size)]
            line.color = color
            fill.color = color
            canvas.drawRect(boxes[index], line)
            val label = labels[index]
            canvas.drawRect(label, fill)
            canvas.drawText("${mark.number}", label.left + PADDING, label.bottom - PADDING, text)
        }
    }

    /** Where each number goes: at a corner of its box, and not on another number while there is room. */
    fun place(boxes: List<RectF>, widths: List<Float>, height: Float, picture: RectF): List<RectF> {
        val placed = ArrayList<RectF>()
        for ((box, width) in boxes.zip(widths)) {
            fun at(x: Float, y: Float) = RectF(x, y, x + width, y + height)
            val corners = listOf(
                at(box.left, box.top - height),
                at(box.right - width, box.top - height),
                at(box.left, box.bottom),
                at(box.right - width, box.bottom),
                at(box.left, box.top),
                at(box.right - width, box.top),
                at(box.left, box.bottom - height),
                at(box.right - width, box.bottom - height),
            )
            placed += corners.firstOrNull { corner ->
                picture.contains(corner) && placed.none { RectF.intersects(it, corner) }
            } ?: at(box.left, box.top)
        }
        return placed
    }
}
