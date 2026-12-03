package com.iconformatter.icon_formatter

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Home-screen widgets of N-Studio (Widget Studio). The app saves the Quick apps
 * selection with its icons; the providers read it and are refreshed from here.
 * See docs/WIDGETS.md.
 */
object WidgetStudio {
    private const val PREFS = "widget_studio"
    const val MAX_APPS = 6
    private const val ICON_PX = 128

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun iconFile(c: Context, slot: Int) = File(File(c.filesDir, "widget"), "slot$slot.png")

    /** Quick apps as saved: package, activity (may be empty) and label. */
    fun apps(c: Context): List<Map<String, String>> {
        val arr = JSONArray(prefs(c).getString("apps", "[]"))
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            mapOf("pkg" to o.getString("pkg"), "act" to o.optString("act"), "label" to o.optString("label"))
        }
    }

    fun matched(c: Context) = prefs(c).getInt("matched", 0)

    fun total(c: Context) = prefs(c).getInt("total", 0)

    /**
     * Saves the Quick apps with their PNG icons (scaled down here, so the
     * RemoteViews bitmap stays small) and the pack snapshot counts, then refreshes the widgets.
     */
    fun saveConfig(c: Context, apps: List<Map<String, String>>, icons: List<ByteArray?>, matched: Int, total: Int) {
        val list = JSONArray()
        for (i in 0 until MAX_APPS) {
            val app = apps.getOrNull(i)
            if (app != null) list.put(JSONObject().put("pkg", app["pkg"]).put("act", app["act"].orEmpty()).put("label", app["label"].orEmpty()))
            val file = iconFile(c, i)
            file.parentFile?.mkdirs()
            val bitmap = icons.getOrNull(i)?.let { decodeScaled(it) }
            if (app != null && bitmap != null) file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) } else file.delete()
            bitmap?.recycle()
        }
        prefs(c).edit()
            .putString("apps", list.toString())
            .putInt("matched", matched)
            .putInt("total", total)
            .putLong("savedAt", System.currentTimeMillis())
            .apply()
        updateAll(c)
    }

    private fun decodeScaled(png: ByteArray): Bitmap? {
        val src = BitmapFactory.decodeByteArray(png, 0, png.size) ?: return null
        val side = maxOf(src.width, src.height)
        if (side <= ICON_PX) return src
        val w = (src.width * ICON_PX / side).coerceAtLeast(1)
        val h = (src.height * ICON_PX / side).coerceAtLeast(1)
        val out = Bitmap.createScaledBitmap(src, w, h, true)
        src.recycle()
        return out
    }

    /** What the Widget Studio page reads back: the saved selection and the pack status. */
    fun state(c: Context): Map<String, Any?> = mapOf(
        "apps" to apps(c),
        "matched" to matched(c),
        "total" to total(c),
        "pending" to AutoSync.pendingCount(c),
        "lastCheck" to AutoSync.status(c)["lastCheck"],
    )

    fun updateAll(c: Context) {
        val mgr = AppWidgetManager.getInstance(c)
        StatusWidgetProvider.updateAll(c, mgr)
        QuickAppsWidgetProvider.updateAll(c, mgr)
    }

    /** The launcher can place a widget from the app (Android 8.0 and later, and the launcher must allow it). */
    fun supported(c: Context): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        return AppWidgetManager.getInstance(c).isRequestPinAppWidgetSupported
    }

    /** Asks the launcher to add a widget of [kind] ("status" or "quick"). False when it refuses. */
    fun pin(c: Context, kind: String): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val cls = if (kind == "quick") QuickAppsWidgetProvider::class.java else StatusWidgetProvider::class.java
        return AppWidgetManager.getInstance(c).requestPinAppWidget(ComponentName(c, cls), null, null)
    }
}
