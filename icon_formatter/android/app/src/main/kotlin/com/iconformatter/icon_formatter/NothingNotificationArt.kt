package com.iconformatter.icon_formatter

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import java.util.concurrent.ConcurrentHashMap

/**
 * Generates flat Nothing OS monochrome AMOLED notification large icons (96x96 px)
 * with subtle dot-matrix accents and single red accent (#D71921) where needed.
 */
object NothingNotificationArt {
    const val ACCENT_RED: Int = 0xFFD71921.toInt()
    private const val BG_AMOLED: Int = 0xFF000000.toInt()
    private const val SURFACE: Int = 0xFF141414.toInt()
    private const val BORDER: Int = 0xFF2C2C2C.toInt()
    private const val DOT_MUTED: Int = 0xFF3A3A3A.toInt()
    private const val FG_WHITE: Int = 0xFFF5F5F5.toInt()

    enum class Kind {
        AUTOSYNC,
        REVIEW,
        CONSISTENCY,
        PACK,
        PROCESSING,
        ERROR,
    }

    private val cache = ConcurrentHashMap<Kind, Bitmap>()

    fun largeIcon(kind: Kind): Bitmap = cache.getOrPut(kind) { render(kind) }

    private fun render(kind: Kind): Bitmap {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        c.drawColor(BG_AMOLED)

        val card = RectF(4f, 4f, s - 4f, s - 4f)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = SURFACE
            style = Paint.Style.FILL
        }
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (kind == Kind.ERROR) ACCENT_RED else BORDER
            style = Paint.Style.STROKE
            strokeWidth = if (kind == Kind.ERROR) 2.5f else 2f
        }
        c.drawRoundRect(card, 22f, 22f, fill)
        c.drawRoundRect(card, 22f, 22f, stroke)

        // Subtle 2x2 Nothing dot-matrix watermark in top-left corner
        val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = DOT_MUTED
            style = Paint.Style.FILL
        }
        for (row in 0..1) {
            for (col in 0..1) {
                c.drawCircle(18f + col * 6f, 18f + row * 6f, 1.5f, dot)
            }
        }

        val fg = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = FG_WHITE
            style = Paint.Style.STROKE
            strokeWidth = 5f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val fgFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = FG_WHITE
            style = Paint.Style.FILL
        }
        val redFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = ACCENT_RED
            style = Paint.Style.FILL
        }

        when (kind) {
            Kind.AUTOSYNC -> {
                val arc = RectF(28f, 28f, 68f, 68f)
                c.drawArc(arc, -150f, 130f, false, fg)
                c.drawArc(arc, 30f, 130f, false, fg)
                // Arrowheads
                c.drawLine(64f, 29f, 68f, 38f, fg)
                c.drawLine(32f, 67f, 28f, 58f, fg)
                c.drawCircle(73f, 23f, 5f, redFill)
            }
            Kind.REVIEW -> {
                // Magnifier / inspection lens with single red indicator dot
                c.drawCircle(44f, 44f, 16f, fg)
                c.drawLine(56f, 56f, 69f, 69f, fg)
                c.drawCircle(44f, 44f, 4f, redFill)
            }
            Kind.CONSISTENCY -> {
                // 2x2 icon grid: 3 monochrome squares + 1 red outlier square
                val r = 6f
                c.drawRoundRect(RectF(26f, 26f, 44f, 44f), r, r, fgFill)
                c.drawRoundRect(RectF(52f, 26f, 70f, 44f), r, r, fgFill)
                c.drawRoundRect(RectF(26f, 52f, 44f, 70f), r, r, fgFill)
                c.drawRoundRect(RectF(52f, 52f, 70f, 70f), r, r, redFill)
            }
            Kind.PACK -> {
                // Clean monochrome squircle + crisp checkmark
                c.drawRoundRect(RectF(25f, 25f, 71f, 71f), 14f, 14f, fg)
                val path = Path().apply {
                    moveTo(37f, 49f)
                    lineTo(45f, 57f)
                    lineTo(60f, 40f)
                }
                c.drawPath(path, fg)
            }
            Kind.PROCESSING -> {
                // 3x3 Nothing dot-matrix emblem with active red centre dot
                for (row in 0..2) {
                    for (col in 0..2) {
                        val cx = 32f + col * 16f
                        val cy = 32f + row * 16f
                        val isCenter = row == 1 && col == 1
                        c.drawCircle(cx, cy, if (isCenter) 5f else 4f, if (isCenter) redFill else fgFill)
                    }
                }
            }
            Kind.ERROR -> {
                // Clean geometric exclamation mark in accent red
                val errStroke = Paint(fg).apply {
                    color = ACCENT_RED
                    strokeWidth = 6f
                }
                c.drawLine(48f, 27f, 48f, 53f, errStroke)
                c.drawCircle(48f, 66f, 4.2f, redFill)
            }
        }
        return bmp
    }
}
