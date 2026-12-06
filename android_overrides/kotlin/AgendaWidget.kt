package com.liontemarian.organizator

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/** Widget cu programul de azi și de mâine. Datele vin din aplicație (preferințe). */
class AgendaWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) update(context, manager, id)
    }

    companion object {
        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, AgendaWidget::class.java))
            for (id in ids) update(context, manager, id)
        }

        fun update(context: Context, manager: AppWidgetManager, id: Int) {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val keyFmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
            val cal = Calendar.getInstance()
            val today = prefs.getString("flutter.widget_d_" + keyFmt.format(cal.time), null)
            cal.add(Calendar.DAY_OF_YEAR, 1)
            val tomorrow = prefs.getString("flutter.widget_d_" + keyFmt.format(cal.time), null)

            val en = prefs.getString("flutter.app_lang_resolved", "ro") == "en"
            val ai = prefs.getString("flutter.widget_ai_" + keyFmt.format(Date()), null)
            val locale = if (en) Locale.ENGLISH else Locale("ro", "RO")
            val title = SimpleDateFormat("EEEE, d MMMM", locale).format(Date())
                .replaceFirstChar { it.uppercase() }
            val list = when {
                today == null -> if (en) "Open the app once to load your schedule." else "Deschide aplicația o dată ca să se încarce programul."
                today.isBlank() -> if (en) "Nothing scheduled today." else "Nimic programat azi."
                else -> today
            }
            val todayText = if (ai.isNullOrBlank()) list else "✨ $ai\n\n$list"
            val tomorrowText = if (tomorrow.isNullOrBlank()) {
                if (en) "Tomorrow: nothing scheduled" else "Mâine: nimic programat"
            } else {
                (if (en) "Tomorrow\n" else "Mâine\n") + tomorrow
            }

            val views = RemoteViews(context.packageName, R.layout.agenda_widget)
            views.setTextViewText(R.id.w_title, title)
            views.setTextViewText(R.id.w_today, todayText)
            views.setTextViewText(R.id.w_tomorrow, tomorrowText)
            val intent = Intent(context, MainActivity::class.java)
            val pi = PendingIntent.getActivity(
                context, 0, intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            )
            views.setOnClickPendingIntent(R.id.w_root, pi)
            manager.updateAppWidget(id, views)
        }
    }
}
