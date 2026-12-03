package com.iconformatter.icon_formatter

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.util.Calendar
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Custom home-screen widgets (docs/WIDGETS.md, "Custom widgets"). Dart saves each
 * widget as JSON plus its asset files; this object stores them, binds a launcher
 * widget id to one of them, and draws it to a bitmap. The renderer reads the same
 * JSON as the Flutter preview (lib/custom_widget/cw_preview.dart).
 */
object CustomWidget {
    private const val PREFS = "cw_bindings"
    private const val DIR = "cw"
    private const val MAX_PIXELS = 150_000
    private var doto: Typeface? = null

    private fun prefs(c: Context): SharedPreferences = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun folder(c: Context, id: String): File = File(File(c.filesDir, DIR), id)

    private fun widgetFile(c: Context, id: String): File = File(folder(c, id), "widget.json")

    /** Stores a widget and its assets, then redraws every bound widget. */
    fun save(c: Context, json: String, assets: Map<String, ByteArray>) {
        val id = JSONObject(json).getString("id")
        require(id.isNotEmpty() && !id.contains('/') && !id.contains("..")) { "bad widget id" }
        val dir = folder(c, id)
        dir.mkdirs()
        val used = HashSet<String>()
        for ((name, bytes) in assets) {
            require(!name.contains('/') && !name.contains("..")) { "bad asset name" }
            File(dir, name).writeBytes(bytes)
            used.add(name)
        }
        dir.listFiles()?.forEach { f ->
            if (f.name != "widget.json" && f.name !in used) f.delete()
        }
        widgetFile(c, id).writeText(json)
        updateAll(c)
    }

    /** Removes a widget and its bindings. Bound launcher widgets show the placeholder again. */
    fun delete(c: Context, id: String) {
        folder(c, id).deleteRecursively()
        val p = prefs(c).edit()
        for ((key, value) in prefs(c).all) {
            if (value == id) p.remove(key)
        }
        p.apply()
        updateAll(c)
    }

    private fun bind(c: Context, appWidgetId: Int, id: String) {
        prefs(c).edit().putString("w$appWidgetId", id).apply()
    }

    fun unbind(c: Context, appWidgetId: Int) {
        prefs(c).edit().remove("w$appWidgetId").apply()
    }

    private fun boundTo(c: Context, appWidgetId: Int): String? = prefs(c).getString("w$appWidgetId", null)

    /** The launcher's widget ids that show a custom widget with a clock or battery field. */
    fun needsTick(c: Context): Boolean {
        for ((key, value) in prefs(c).all) {
            if (!key.startsWith("w") || value !is String) continue
            val f = widgetFile(c, value)
            if (!f.exists()) continue
            val layers = try {
                JSONObject(f.readText()).optJSONArray("layers")
            } catch (e: Exception) {
                null
            } ?: continue
            for (i in 0 until layers.length()) {
                val text = layers.getJSONObject(i).optString("text")
                if (CwFormat.hasTime(text) || CwFormat.hasBattery(text)) return true
            }
        }
        return false
    }

    /** Pins a custom widget. The success callback binds the id the launcher gives. False when refused. */
    fun pin(c: Context, id: String): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val mgr = AppWidgetManager.getInstance(c)
        if (!mgr.isRequestPinAppWidgetSupported) return false
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        val callback = PendingIntent.getBroadcast(
            c,
            id.hashCode(),
            Intent(c, CustomWidgetProvider::class.java)
                .setAction(CustomWidgetProvider.ACTION_BIND)
                .putExtra(CustomWidgetProvider.EXTRA_WIDGET_ID, id),
            flags,
        )
        return mgr.requestPinAppWidget(ComponentName(c, CustomWidgetProvider::class.java), null, callback)
    }

    /** Called by the provider when the launcher confirms the pin. */
    fun onBound(c: Context, appWidgetId: Int, id: String) {
        bind(c, appWidgetId, id)
        updateAll(c)
    }

    fun updateAll(c: Context) {
        val mgr = AppWidgetManager.getInstance(c)
        val ids = mgr.getAppWidgetIds(ComponentName(c, CustomWidgetProvider::class.java))
        for (id in ids) updateOne(c, mgr, id)
        scheduleTick(c)
    }

    fun updateOne(c: Context, mgr: AppWidgetManager, appWidgetId: Int) {
        val id = boundTo(c, appWidgetId)
        val opts = mgr.getAppWidgetOptions(appWidgetId)
        val landscape = c.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
        val dpW = opts.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 110)
        val dpH = opts.getInt(if (landscape) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
        val density = c.resources.displayMetrics.density
        var w = max(1, (dpW * density).roundToInt())
        var h = max(1, (dpH * density).roundToInt())
        // the RemoteViews bitmap travels in a binder transaction: keep its area small
        if (w.toLong() * h > MAX_PIXELS) {
            val s = Math.sqrt(MAX_PIXELS.toDouble() / (w.toDouble() * h))
            w = max(1, (w * s).toInt())
            h = max(1, (h * s).toInt())
        }
        val bitmap = if (id == null) null else render(c, id, w, h)
        val views = android.widget.RemoteViews(c.packageName, R.layout.widget_cw)
        if (bitmap != null) {
            views.setImageViewBitmap(R.id.cw_image, bitmap)
            views.setViewVisibility(R.id.cw_image, android.view.View.VISIBLE)
            views.setViewVisibility(R.id.cw_hint, android.view.View.GONE)
        } else {
            views.setViewVisibility(R.id.cw_image, android.view.View.GONE)
            views.setViewVisibility(R.id.cw_hint, android.view.View.VISIBLE)
        }
        val open = Intent(c, MainActivity::class.java)
        views.setOnClickPendingIntent(
            R.id.cw_root,
            PendingIntent.getActivity(c, appWidgetId * 10 + 5, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE),
        )
        mgr.updateAppWidget(appWidgetId, views)
    }

    /** Draws widget [id] into a [w] by [h] bitmap, or null when it is not stored or unreadable. */
    fun render(c: Context, id: String, w: Int, h: Int): Bitmap? {
        val dir = folder(c, id)
        val f = widgetFile(c, id)
        if (!f.exists()) return null
        return try {
            val j = JSONObject(f.readText())
            // a newer schema may hold fields this renderer does not know: show the placeholder
            if (j.optInt("v", 1) > 1) return null
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val side = min(w, h).toFloat()
            val radius = j.optDouble("radius", 0.2).toFloat() * side
            val whole = RectF(0f, 0f, w.toFloat(), h.toFloat())
            val bg = j.optLong("bg", 0L).toInt()
            val clip = Path().apply { addRoundRect(whole, radius, radius, Path.Direction.CW) }
            canvas.clipPath(clip)
            if (Color.alpha(bg) > 0) canvas.drawColor(bg)
            val layers = j.optJSONArray("layers")
            if (layers != null) {
                val now = Calendar.getInstance()
                val battery = batteryPercent(c)
                for (i in 0 until layers.length()) {
                    drawLayer(c, canvas, layers.getJSONObject(i), w.toFloat(), h.toFloat(), dir, now, battery)
                }
            }
            bmp
        } catch (e: Exception) {
            null
        }
    }

    /** Charge in percent from the sticky battery broadcast, 0 when unknown. */
    fun batteryPercent(c: Context): Int {
        val intent = c.registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return 0
        val level = intent.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return 0
        return (level * 100 / scale).coerceIn(0, 100)
    }

    private fun drawLayer(
        c: Context,
        canvas: Canvas,
        l: JSONObject,
        W: Float,
        H: Float,
        dir: File,
        now: Calendar,
        battery: Int,
    ) {
        val left = l.optDouble("x", 0.1).toFloat() * W
        val top = l.optDouble("y", 0.1).toFloat() * H
        val rect = RectF(left, top, left + l.optDouble("w", 0.8).toFloat() * W, top + l.optDouble("h", 0.8).toFloat() * H)
        val op = l.optDouble("op", 1.0).coerceIn(0.0, 1.0)
        val rot = l.optDouble("rot", 0.0).toFloat()
        // the group is not clipped to the box: a rotated layer may leave it, as in Flutter
        val bounds = RectF(-W, -H, 2f * W, 2f * H)
        val save = canvas.saveLayerAlpha(bounds, (op * 255).roundToInt())
        canvas.save()
        canvas.rotate(rot, rect.centerX(), rect.centerY())
        when (l.optString("kind")) {
            "text" -> drawText(c, canvas, l, rect, H, now, battery)
            "shape" -> drawShape(canvas, l, rect, H)
            "image", "icon" -> drawImage(canvas, l, rect, dir)
            "progress" -> drawProgress(canvas, l, rect, H, battery)
        }
        canvas.restore()
        canvas.restoreToCount(save)
    }

    private fun typefaceOf(c: Context, font: String): Typeface = when (font) {
        "sans" -> Typeface.SANS_SERIF
        "serif" -> Typeface.SERIF
        "mono" -> Typeface.MONOSPACE
        else -> dotoTypeface(c)
    }

    private fun dotoTypeface(c: Context): Typeface {
        doto?.let { return it }
        val t = try {
            Typeface.createFromAsset(c.assets, "flutter_assets/assets/fonts/Doto-Variable.ttf")
        } catch (e: Exception) {
            Typeface.DEFAULT
        }
        doto = t
        return t
    }

    private fun drawText(c: Context, canvas: Canvas, l: JSONObject, rect: RectF, H: Float, now: Calendar, battery: Int) {
        val text = CwFormat.format(l.optString("text"), now, battery)
        if (text.isEmpty()) return
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = l.optLong("color", -1L).toInt()
        paint.typeface = typefaceOf(c, l.optString("font", "doto"))
        var size = l.optDouble("size", 0.3).toFloat() * H
        paint.textSize = size
        // shrink the text to fit the box, as FittedBox(scaleDown) does in Flutter
        val widest = paint.measureText(text)
        val fm = paint.fontMetrics
        val lineH = fm.descent - fm.ascent
        val fit = min(1f, min(if (widest > 0f) rect.width() / widest else 1f, if (lineH > 0f) rect.height() / lineH else 1f))
        if (fit < 1f) {
            size *= fit
            paint.textSize = size
        }
        val fm2 = paint.fontMetrics
        val baseline = rect.centerY() - (fm2.ascent + fm2.descent) / 2f
        when (l.optString("align", "center")) {
            "start" -> {
                paint.textAlign = Paint.Align.LEFT
                canvas.drawText(text, rect.left, baseline, paint)
            }
            "end" -> {
                paint.textAlign = Paint.Align.RIGHT
                canvas.drawText(text, rect.right, baseline, paint)
            }
            else -> {
                paint.textAlign = Paint.Align.CENTER
                canvas.drawText(text, rect.centerX(), baseline, paint)
            }
        }
    }

    private fun drawShape(canvas: Canvas, l: JSONObject, rect: RectF, H: Float) {
        val fill = l.optLong("fill", 0L).toInt()
        val stroke = l.optLong("stroke", 0L).toInt()
        val sw = l.optDouble("sw", 0.02).toFloat() * H
        val shape = l.optString("shape", "rect")
        val corner = l.optDouble("corner", 0.25).toFloat() * min(rect.width(), rect.height())
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (Color.alpha(fill) > 0) {
            paint.style = Paint.Style.FILL
            paint.color = fill
            drawShapeIn(canvas, shape, rect, corner, paint)
        }
        if (Color.alpha(stroke) > 0 && sw > 0f) {
            // Flutter draws the border inside the box: inset the path by half the width
            val inset = RectF(rect)
            inset.inset(sw / 2f, sw / 2f)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = sw
            paint.color = stroke
            drawShapeIn(canvas, shape, inset, max(0f, corner - sw / 2f), paint)
        }
    }

    private fun drawShapeIn(canvas: Canvas, shape: String, r: RectF, corner: Float, paint: Paint) {
        when (shape) {
            "circle" -> canvas.drawOval(r, paint)
            "rounded" -> canvas.drawRoundRect(r, corner, corner, paint)
            else -> canvas.drawRect(r, paint)
        }
    }

    private fun drawImage(canvas: Canvas, l: JSONObject, rect: RectF, dir: File) {
        val name = l.optString("asset")
        if (name.isEmpty()) return
        val f = File(dir, name)
        if (!f.exists()) return
        val maxSide = max(rect.width(), rect.height()).toInt().coerceAtLeast(1) * 2
        val bmp = decodeSampled(f, maxSide) ?: return
        // fit inside the box, keeping the aspect ratio (BoxFit.contain)
        val scale = min(rect.width() / bmp.width, rect.height() / bmp.height)
        val dw = bmp.width * scale
        val dh = bmp.height * scale
        val dst = RectF(
            rect.centerX() - dw / 2f,
            rect.centerY() - dh / 2f,
            rect.centerX() + dw / 2f,
            rect.centerY() + dh / 2f,
        )
        canvas.drawBitmap(bmp, null, dst, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        bmp.recycle()
    }

    private fun decodeSampled(f: File, maxSide: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / sample > maxSide) sample *= 2
        return BitmapFactory.decodeFile(f.path, BitmapFactory.Options().apply { inSampleSize = sample })
    }

    private fun drawProgress(canvas: Canvas, l: JSONObject, rect: RectF, H: Float, battery: Int) {
        val v = battery.coerceIn(0, 100) / 100f
        val color = l.optLong("color", -1L).toInt()
        val track = l.optLong("fill", 0L).toInt()
        val sw = max(1f, l.optDouble("sw", 0.02).toFloat() * H)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (l.optString("prog", "arc") == "bar") {
            val bh = max(2f, sw)
            val y = rect.centerY() - bh / 2f
            val r = bh / 2f
            paint.style = Paint.Style.FILL
            paint.color = track
            canvas.drawRoundRect(RectF(rect.left, y, rect.right, y + bh), r, r, paint)
            paint.color = color
            canvas.drawRoundRect(RectF(rect.left, y, rect.left + rect.width() * v, y + bh), r, r, paint)
        } else {
            val side = min(rect.width(), rect.height()) - sw
            val oval = RectF(
                rect.centerX() - side / 2f,
                rect.centerY() - side / 2f,
                rect.centerX() + side / 2f,
                rect.centerY() + side / 2f,
            )
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = sw
            paint.strokeCap = Paint.Cap.ROUND
            paint.color = track
            canvas.drawArc(oval, 0f, 360f, false, paint)
            paint.color = color
            canvas.drawArc(oval, -90f, 360f * v, false, paint)
        }
    }

    // ---- minute tick: keeps the clock and the battery of bound widgets current ----

    private fun tickIntent(c: Context): PendingIntent = PendingIntent.getBroadcast(
        c,
        4101,
        Intent(c, CustomWidgetProvider::class.java).setAction(CustomWidgetProvider.ACTION_TICK),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /**
     * Schedules the next minute when a bound widget shows the time or battery,
     * and cancels it otherwise. Inexact on purpose (no exact-alarm permission):
     * under Doze the clock may lag by a few minutes.
     */
    fun scheduleTick(c: Context) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        if (!needsTick(c)) {
            am.cancel(tickIntent(c))
            return
        }
        val next = (System.currentTimeMillis() / 60_000L + 1L) * 60_000L
        am.set(AlarmManager.RTC, next, tickIntent(c))
    }

    fun cancelTick(c: Context) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(tickIntent(c))
    }
}

/**
 * Token formatter. The token list and the output must match
 * lib/custom_widget/cw_format.dart (checked by test/custom_widget_parity_test.dart).
 * Day and month names are English in both.
 */
object CwFormat {
    private val tokenRe = Regex("\\{([A-Za-z]+)\\}")
    private val weekdayShort = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
    private val weekdayLong = listOf("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
    private val monthShort = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
    private val monthLong = listOf(
        "January", "February", "March", "April", "May", "June", "July", "August",
        "September", "October", "November", "December",
    )
    private val timeTokens = setOf("HH", "H", "hh", "h", "mm", "ss", "a")

    private fun two(v: Int): String = v.toString().padStart(2, '0')

    fun format(template: String, now: Calendar, battery: Int): String =
        tokenRe.replace(template) { m -> value(m.groupValues[1], now, battery) ?: m.value }

    private fun value(token: String, now: Calendar, battery: Int): String? {
        val hour = now.get(Calendar.HOUR_OF_DAY)
        val h12 = if (hour % 12 == 0) 12 else hour % 12
        val wd = (now.get(Calendar.DAY_OF_WEEK) + 5) % 7 // Monday = 0
        val mo = now.get(Calendar.MONTH)
        val day = now.get(Calendar.DAY_OF_MONTH)
        val year = now.get(Calendar.YEAR)
        return when (token) {
            "HH" -> two(hour)
            "H" -> hour.toString()
            "hh" -> two(h12)
            "h" -> h12.toString()
            "mm" -> two(now.get(Calendar.MINUTE))
            "ss" -> two(now.get(Calendar.SECOND))
            "a" -> if (hour < 12) "AM" else "PM"
            "ddd" -> weekdayShort[wd]
            "dddd" -> weekdayLong[wd]
            "d" -> day.toString()
            "dd" -> two(day)
            "MMM" -> monthShort[mo]
            "MMMM" -> monthLong[mo]
            "M" -> (mo + 1).toString()
            "MM" -> two(mo + 1)
            "yyyy" -> year.toString()
            "yy" -> two(year % 100)
            "bat" -> battery.coerceIn(0, 100).toString()
            else -> null
        }
    }

    fun hasTime(template: String): Boolean = tokenRe.findAll(template).any { it.groupValues[1] in timeTokens }

    fun hasBattery(template: String): Boolean = tokenRe.findAll(template).any { it.groupValues[1] == "bat" }
}
