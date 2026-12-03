package com.iconformatter.icon_formatter

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import kotlin.math.abs
import kotlin.math.cbrt
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Estrazione Layer 1 (`MasterSymbol` trasparente) e composizione 1:1 sopra Layer 0.
 * - Scala bloccata a 1.00f, offset (0f, 0f), zero zoom e zero crop sui pack.
 * - Outer-to-Inner Peel (Rim Removal 4 px) per distruggere il bordo speculare/luce del vecchio plate.
 * - Flood-Fill CIELAB (ΔE < 24) dal nuovo bordo interno + pulizia isole chiuse.
 * - Alpha Floor = 0 su residui semi-trasparenti esterni (< 140) per non schiarire il plate.
 */
object MasterSymbolCutout {

    private const val RIM_PEEL_PX = 4
    private const val PLATE_DELTA_E = 22.0
    private const val MAX_NEUTRAL_CHROMA = 16.0
    private const val MAX_L_STEP = 24.0
    private const val ALPHA_FLOOR = 160

    fun extractMasterSymbol(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        val pixels = IntArray(w * h)
        src.getPixels(pixels, 0, w, 0, 0, w, h)
        extractMasterSymbolPixels(pixels, w, h)
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        out.setPixels(pixels, 0, w, 0, 0, w, h)
        return out
    }

    fun composeLayer0AndLayer1(plateLayer0: Bitmap, masterSymbolLayer1: Bitmap): Bitmap {
        val w = plateLayer0.width
        val h = plateLayer0.height
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

        // Layer 0: nuovo plate di N-Studio
        canvas.drawBitmap(plateLayer0, 0f, 0f, paint)

        // Maschera universale clipPath sul perimetro del plate per tagliare icone full-bleed
        val platePath = Path().apply {
            val radius = w * 0.22f
            addRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), radius, radius, Path.Direction.CW)
        }
        canvas.save()
        canvas.clipPath(platePath)

        // Layer 1: scala bloccata a 1.00f esatta e offset (0f, 0f) senza crop/zoom
        val scale = 1.0f
        val offsetX = 0f
        val offsetY = 0f
        val matrix = Matrix().apply {
            setScale(scale, scale)
            postTranslate(
                (w - masterSymbolLayer1.width * scale) * 0.5f + offsetX,
                (h - masterSymbolLayer1.height * scale) * 0.5f + offsetY
            )
        }
        canvas.drawBitmap(masterSymbolLayer1, matrix, paint)
        canvas.restore()
        return out
    }

    internal fun extractMasterSymbolPixels(pixels: IntArray, w: Int, h: Int) {
        if (w < 10 || h < 10) return
        val total = w * h
        val outerTransparent = BooleanArray(total)
        val removed = BooleanArray(total)
        val visited = BooleanArray(total)

        val cornerAlpha = (pixels[0] ushr 24) and 0xFF
        val hasOuterTransparent = cornerAlpha == 0

        val floodSeeds = ArrayList<Int>()
        val colorSamples = ArrayList<Int>()

        if (hasOuterTransparent) {
            val extQueue = java.util.ArrayDeque<Int>()
            for (x in 0 until w) {
                val top = x
                if (((pixels[top] ushr 24) and 0xFF) <= 20 && !outerTransparent[top]) {
                    outerTransparent[top] = true
                    extQueue.addLast(top)
                }
                val bot = (h - 1) * w + x
                if (((pixels[bot] ushr 24) and 0xFF) <= 20 && !outerTransparent[bot]) {
                    outerTransparent[bot] = true
                    extQueue.addLast(bot)
                }
            }
            for (y in 0 until h) {
                val left = y * w
                if (((pixels[left] ushr 24) and 0xFF) <= 20 && !outerTransparent[left]) {
                    outerTransparent[left] = true
                    extQueue.addLast(left)
                }
                val right = y * w + (w - 1)
                if (((pixels[right] ushr 24) and 0xFF) <= 20 && !outerTransparent[right]) {
                    outerTransparent[right] = true
                    extQueue.addLast(right)
                }
            }
            while (!extQueue.isEmpty()) {
                val idx = extQueue.removeFirst()
                val x = idx % w
                val y = idx / w
                if (x > 0) enqueueOuter(idx - 1, pixels, outerTransparent, extQueue)
                if (x + 1 < w) enqueueOuter(idx + 1, pixels, outerTransparent, extQueue)
                if (y > 0) enqueueOuter(idx - w, pixels, outerTransparent, extQueue)
                if (y + 1 < h) enqueueOuter(idx + w, pixels, outerTransparent, extQueue)
            }

            // 2. Rim Removal selettivo: rimuove solo 1-2px di bordo neutro/chiaro esterno,
            // MAI artwork colorato (YouTube, HP, Traduttore, Excel, Maps, Galleria).
            val dist = IntArray(total) { -1 }
            val peelQueue = java.util.ArrayDeque<Int>()
            for (idx in 0 until total) {
                if (outerTransparent[idx]) {
                    dist[idx] = 0
                    pixels[idx] = Color.TRANSPARENT // 0x00000000
                    peelQueue.addLast(idx)
                }
            }
            while (!peelQueue.isEmpty()) {
                val idx = peelQueue.removeFirst()
                val d = dist[idx]
                if (d >= 2) continue
                val x = idx % w
                val y = idx / w
                val neighbors = intArrayOf(
                    if (x > 0) idx - 1 else -1,
                    if (x + 1 < w) idx + 1 else -1,
                    if (y > 0) idx - w else -1,
                    if (y + 1 < h) idx + w else -1
                )
                for (nIdx in neighbors) {
                    if (nIdx >= 0 && dist[nIdx] == -1) {
                        dist[nIdx] = d + 1
                        val lab = rgbToLab(pixels[nIdx])
                        val chroma = sqrt(lab[1] * lab[1] + lab[2] * lab[2])
                        if (d + 1 <= 2 && chroma <= MAX_NEUTRAL_CHROMA) {
                            pixels[nIdx] = Color.TRANSPARENT
                            removed[nIdx] = true
                            visited[nIdx] = true
                            peelQueue.addLast(nIdx)
                        }
                    }
                }
            }

            for (idx in 0 until total) {
                if (!removed[idx] && ((pixels[idx] ushr 24) and 0xFF) > 20) {
                    val x = idx % w
                    val y = idx / w
                    val nearPeeled =
                        (x > 0 && removed[idx - 1]) ||
                        (x + 1 < w && removed[idx + 1]) ||
                        (y > 0 && removed[idx - w]) ||
                        (y + 1 < h && removed[idx + w])
                    if (nearPeeled) {
                        floodSeeds.add(idx)
                        colorSamples.add(idx)
                    }
                }
            }
        } else {
            for (x in 0 until w) {
                floodSeeds.add(x)
                floodSeeds.add((h - 1) * w + x)
            }
            for (y in 0 until h) {
                floodSeeds.add(y * w)
                floodSeeds.add(y * w + (w - 1))
            }
            colorSamples.add(2 * w + 2)
            colorSamples.add(2 * w + (w - 3))
            colorSamples.add((h - 3) * w + 2)
            colorSamples.add((h - 3) * w + (w - 3))
            // Campionamento multi-punto lungo tutti e 4 i lati (8 punti per lato)
            for (k in 1..8) {
                val sx = (w * k) / 9
                val sy = (h * k) / 9
                colorSamples.add(3 * w + sx)
                colorSamples.add((h - 4) * w + sx)
                colorSamples.add(sy * w + 3)
                colorSamples.add(sy * w + (w - 4))
            }
        }

        if (colorSamples.isNotEmpty()) {
            val targetLab = dominantLab(pixels, colorSamples)
            val targetChroma = sqrt(targetLab[1] * targetLab[1] + targetLab[2] * targetLab[2])
            val plateAlpha = dominantAlpha(pixels, colorSamples)
            val isSemiPlate = plateAlpha < 220

            // 3. Strict Perimeter BFS Flood-Fill (ΔE < 22): parte solo dai 4 bordi esterni
            // e si ferma istantaneamente su pixel saturi (C* > 16) o salti di luminanza netti.
            // Vietato bucare aree interne (es. "X" bianca di Excel o obiettivo di Fotocamera).
            val queue = java.util.ArrayDeque<Int>()
            for (seed in floodSeeds) {
                val a = (pixels[seed] ushr 24) and 0xFF
                if (!visited[seed] && a > 20 && (!isSemiPlate || abs(a - plateAlpha) <= 70)) {
                    val sLab = rgbToLab(pixels[seed])
                    val sChroma = sqrt(sLab[1] * sLab[1] + sLab[2] * sLab[2])
                    if ((targetChroma >= 12.0 || sChroma <= MAX_NEUTRAL_CHROMA) &&
                        deltaE(sLab, targetLab) < PLATE_DELTA_E
                    ) {
                        visited[seed] = true
                        queue.addLast(seed)
                    }
                }
            }

            while (!queue.isEmpty()) {
                val idx = queue.removeFirst()
                val prevLab = rgbToLab(pixels[idx])
                pixels[idx] = Color.TRANSPARENT // 0x00000000
                removed[idx] = true

                val x = idx % w
                val y = idx / w
                if (x > 0) tryEnqueue(idx - 1, pixels, visited, targetLab, targetChroma, prevLab, plateAlpha, isSemiPlate, PLATE_DELTA_E, queue)
                if (x + 1 < w) tryEnqueue(idx + 1, pixels, visited, targetLab, targetChroma, prevLab, plateAlpha, isSemiPlate, PLATE_DELTA_E, queue)
                if (y > 0) tryEnqueue(idx - w, pixels, visited, targetLab, targetChroma, prevLab, plateAlpha, isSemiPlate, PLATE_DELTA_E, queue)
                if (y + 1 < h) tryEnqueue(idx + w, pixels, visited, targetLab, targetChroma, prevLab, plateAlpha, isSemiPlate, PLATE_DELTA_E, queue)
            }
        }

        // 4b. Chiusura morfologica sullo sfondo rimosso: tappa micro-granelli 1px isolati
        val closedSnap = removed.copyOf()
        for (y in 1 until h - 1) {
            for (x in 1 until w - 1) {
                val idx = y * w + x
                if (!closedSnap[idx]) {
                    var remCount = 0
                    if (closedSnap[idx - 1]) remCount++
                    if (closedSnap[idx + 1]) remCount++
                    if (closedSnap[idx - w]) remCount++
                    if (closedSnap[idx + w]) remCount++
                    if (remCount >= 3) {
                        pixels[idx] = Color.TRANSPARENT
                        removed[idx] = true
                    }
                }
            }
        }

        // 5. Alpha Floor = 0: forza a 0x00000000 qualsiasi residuo semi-trasparente (< 160)
        // esterno al nucleo solido del glifo (alpha >= 180) per mantenere il plate uniforme.
        val snap = pixels.copyOf()
        for (y in 0 until h) {
            for (x in 0 until w) {
                val idx = y * w + x
                val a = (snap[idx] ushr 24) and 0xFF
                if (a in 1 until ALPHA_FLOOR) {
                    var nearCore = false
                    for (dy in -1..1) {
                        val ny = y + dy
                        if (ny < 0 || ny >= h) continue
                        for (dx in -1..1) {
                            val nx = x + dx
                            if (nx < 0 || nx >= w || (dx == 0 && dy == 0)) continue
                            if (((snap[ny * w + nx] ushr 24) and 0xFF) >= 180) {
                                nearCore = true
                                break
                            }
                        }
                        if (nearCore) break
                    }
                    if (!nearCore) {
                        pixels[idx] = Color.TRANSPARENT // 0x00000000
                    }
                }
            }
        }
    }

    private fun enqueueOuter(
        nIdx: Int,
        pixels: IntArray,
        outerTransparent: BooleanArray,
        extQueue: java.util.ArrayDeque<Int>
    ) {
        if (!outerTransparent[nIdx] && ((pixels[nIdx] ushr 24) and 0xFF) <= 20) {
            outerTransparent[nIdx] = true
            extQueue.addLast(nIdx)
        }
    }

    private fun tryEnqueue(
        nIdx: Int,
        pixels: IntArray,
        visited: BooleanArray,
        targetLab: DoubleArray,
        targetChroma: Double,
        prevLab: DoubleArray,
        plateAlpha: Int,
        isSemiPlate: Boolean,
        threshold: Double,
        queue: java.util.ArrayDeque<Int>
    ) {
        if (visited[nIdx]) return
        val a = (pixels[nIdx] ushr 24) and 0xFF
        if (a <= 20) return
        if (isSemiPlate && abs(a - plateAlpha) > 70) return
        val lab = rgbToLab(pixels[nIdx])
        val chroma = sqrt(lab[1] * lab[1] + lab[2] * lab[2])
        if (targetChroma < 12.0 && chroma > MAX_NEUTRAL_CHROMA) return
        if (abs(lab[0] - prevLab[0]) > MAX_L_STEP) return
        if (deltaE(lab, targetLab) < threshold) {
            visited[nIdx] = true
            queue.addLast(nIdx)
        }
    }

    private fun dominantAlpha(pixels: IntArray, indices: List<Int>): Int {
        val sorted = indices.map { (pixels[it] ushr 24) and 0xFF }.sorted()
        return sorted[sorted.size / 2]
    }

    private fun dominantLab(pixels: IntArray, indices: List<Int>): DoubleArray {
        val labs = indices.map { rgbToLab(pixels[it]) }
        var bestIdx = 0
        var bestScore = -1
        for (i in labs.indices) {
            var count = 0
            for (j in labs.indices) {
                if (deltaE(labs[i], labs[j]) < 15.0) count++
            }
            if (count > bestScore) {
                bestScore = count
                bestIdx = i
            }
        }
        return labs[bestIdx]
    }

    private fun rgbToLab(argb: Int): DoubleArray {
        val r = srgbToLinear(((argb ushr 16) and 0xFF) / 255.0)
        val g = srgbToLinear(((argb ushr 8) and 0xFF) / 255.0)
        val b = srgbToLinear((argb and 0xFF) / 255.0)

        val x = (r * 0.4124564 + g * 0.3575761 + b * 0.1804375) / 0.95047
        val y = (r * 0.2126729 + g * 0.7151522 + b * 0.0721750) / 1.00000
        val z = (r * 0.0193339 + g * 0.1191920 + b * 0.9503041) / 1.08883

        val fx = labF(x)
        val fy = labF(y)
        val fz = labF(z)

        return doubleArrayOf(
            116.0 * fy - 16.0,
            500.0 * (fx - fy),
            200.0 * (fy - fz)
        )
    }

    private fun srgbToLinear(c: Double): Double =
        if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)

    private fun labF(t: Double): Double =
        if (t > 0.008856) cbrt(t) else 7.787 * t + 16.0 / 116.0

    private fun deltaE(a: DoubleArray, b: DoubleArray): Double {
        val dl = a[0] - b[0]
        val da = a[1] - b[1]
        val db = a[2] - b[2]
        return sqrt(dl * dl + da * da + db * db)
    }
}
