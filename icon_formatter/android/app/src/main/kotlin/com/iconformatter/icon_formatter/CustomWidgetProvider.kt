package com.iconformatter.icon_formatter

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle

/**
 * Home-screen host of the custom widgets (CustomWidget.kt). One provider for
 * every size: the drawn bitmap follows the size the user gives the widget.
 *
 * Actions: ACTION_BIND is the pin success callback (the launcher adds the
 * new appWidgetId as an extra); ACTION_TICK is the minute alarm for the clock
 * and the battery. A widget placed from the launcher's own picker has no
 * binding and shows a placeholder until it is set up in N-Studio.
 */
class CustomWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) CustomWidget.updateOne(context, manager, id)
        CustomWidget.scheduleTick(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        CustomWidget.updateOne(context, manager, appWidgetId)
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        for (id in appWidgetIds) CustomWidget.unbind(context, id)
    }

    override fun onDisabled(context: Context) {
        CustomWidget.cancelTick(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        when (intent.action) {
            ACTION_BIND -> {
                val appWidgetId = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
                val id = intent.getStringExtra(EXTRA_WIDGET_ID)
                if (appWidgetId != AppWidgetManager.INVALID_APPWIDGET_ID && !id.isNullOrEmpty()) {
                    CustomWidget.onBound(app, appWidgetId, id)
                }
            }
            ACTION_TICK -> CustomWidget.updateAll(app)
            else -> super.onReceive(context, intent)
        }
    }

    companion object {
        const val ACTION_BIND = "com.iconformatter.icon_formatter.cw.BIND"
        const val ACTION_TICK = "com.iconformatter.icon_formatter.cw.TICK"
        const val EXTRA_WIDGET_ID = "cw_widget_id"
    }
}
