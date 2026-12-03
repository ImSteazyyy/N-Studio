package com.iconformatter.icon_formatter

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.view.View
import android.widget.RemoteViews
import java.text.DateFormat
import java.util.Date

private const val ACTION_REFRESH = "com.iconformatter.icon_formatter.widget.REFRESH"
private val PI_FLAGS =PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

private fun openAppIntent(c: Context) = Intent(c, MainActivity::class.java)

/**
 * Pack status: matched apps, changes to review, last check. The widget opens
 * N-Studio; the refresh line runs the same check as the background job.
 */
class StatusWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) manager.updateAppWidget(id, views(context, id))
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_REFRESH) {
            super.onReceive(context, intent)
            return
        }
        val app = context.applicationContext
        val pending = goAsync()
        Thread {
            try {
                if (AutoSync.isEnabled(app)) AutoSync.check(app)
            } finally {
                updateAll(app, AppWidgetManager.getInstance(app))
                pending.finish()
            }
        }.start()
    }

    private fun views(c: Context, id: Int): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_status)
        v.setTextViewText(R.id.status_count, c.getString(R.string.widget_status_count, WidgetStudio.matched(c), WidgetStudio.total(c)))
        val pending = AutoSync.pendingCount(c)
        v.setTextViewText(
            R.id.status_pending,
            if (pending == 0) c.getString(R.string.widget_status_no_changes) else c.getString(R.string.widget_status_pending, pending),
        )
        val last = AutoSync.status(c)["lastCheck"] as? Long ?: 0L
        val lastText = if (last == 0L) c.getString(R.string.widget_status_never)
        else c.getString(R.string.widget_status_last, DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(last)))
        v.setTextViewText(R.id.status_last, lastText)
        v.setOnClickPendingIntent(R.id.status_root, PendingIntent.getActivity(c, id * 10 + 9, openAppIntent(c), PI_FLAGS))
        val refresh = Intent(c, StatusWidgetProvider::class.java).setAction(ACTION_REFRESH)
        v.setOnClickPendingIntent(R.id.status_refresh, PendingIntent.getBroadcast(c, id * 10 + 8, refresh, PI_FLAGS))
        return v
    }

    companion object {
        fun updateAll(c: Context, manager: AppWidgetManager) {
            val ids = manager.getAppWidgetIds(ComponentName(c, StatusWidgetProvider::class.java))
            if (ids.isEmpty()) return
            val provider = StatusWidgetProvider()
            provider.onUpdate(c, manager, ids)
        }
    }
}

/**
 * Quick apps: up to six user-chosen apps drawn with the icons saved by
 * Widget Studio. Each icon launches its app.
 */
class QuickAppsWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) manager.updateAppWidget(id, views(context, id))
    }

    private fun views(c: Context, id: Int): RemoteViews {
        val v = RemoteViews(c.packageName, R.layout.widget_quick)
        val apps = WidgetStudio.apps(c)
        val empty = apps.isEmpty()
        v.setViewVisibility(R.id.quick_empty, if (empty) View.VISIBLE else View.GONE)
        v.setViewVisibility(R.id.quick_grid, if (empty) View.GONE else View.VISIBLE)
        v.setOnClickPendingIntent(R.id.quick_root, PendingIntent.getActivity(c, id * 10 + 9, openAppIntent(c), PI_FLAGS))
        for (slot in SLOTS.indices) {
            val app = apps.getOrNull(slot)
            val file = WidgetStudio.iconFile(c, slot)
            val bitmap = if (app != null && file.exists()) BitmapFactory.decodeFile(file.path) else null
            if (bitmap != null) v.setImageViewBitmap(SLOTS[slot], bitmap)
            else v.setImageViewResource(SLOTS[slot], R.drawable.widget_slot_empty)
            v.setViewVisibility(SLOTS[slot], if (app == null) View.INVISIBLE else View.VISIBLE)
            val launch = app?.let { launchIntent(c, it["pkg"].orEmpty(), it["act"].orEmpty()) }
            if (launch != null) v.setOnClickPendingIntent(SLOTS[slot], PendingIntent.getActivity(c, id * 10 + slot, launch, PI_FLAGS))
        }
        return v
    }

    /** The app's launcher activity; the saved activity name is used when there is one. */
    private fun launchIntent(c: Context, pkg: String, act: String): Intent? {
        val comp = if (act.isEmpty()) null else ComponentName.unflattenFromString("$pkg/$act")
        if (comp != null) {
            return Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setComponent(comp).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return c.packageManager.getLaunchIntentForPackage(pkg)
    }

    companion object {
        private val SLOTS = intArrayOf(R.id.slot0, R.id.slot1, R.id.slot2, R.id.slot3, R.id.slot4, R.id.slot5)

        fun updateAll(c: Context, manager: AppWidgetManager) {
            val ids = manager.getAppWidgetIds(ComponentName(c, QuickAppsWidgetProvider::class.java))
            if (ids.isEmpty()) return
            QuickAppsWidgetProvider().onUpdate(c, manager, ids)
        }
    }
}
