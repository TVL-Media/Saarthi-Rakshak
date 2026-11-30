package com.sarthirakshak.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Home-screen SOS button: opens the app at the SOS countdown. */
class SosWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_ACTION, "sos")
            putExtra(MainActivity.EXTRA_TRIGGER, "widget")
        }
        val pi = com.sarthirakshak.app.engine.Alerts.activityIntent(context, 10, intent)
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.widget_sos)
            views.setOnClickPendingIntent(R.id.sos_button, pi)
            manager.updateAppWidget(id, views)
        }
    }
}
