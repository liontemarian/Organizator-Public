package ro.marian.organizator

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

            val title = SimpleDateFormat("EEEE, d MMMM", Locale("ro", "RO")).format(Date())
                .replaceFirstChar { it.uppercase() }
            val todayText = when {
                today == null -> "Deschide aplicația o dată ca să se încarce programul."
                today.isBlank() -> "Nimic programat azi."
                else -> today
            }
            val tomorrowText = if (tomorrow.isNullOrBlank()) "Mâine: nimic programat" else "Mâine\n$tomorrow"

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
