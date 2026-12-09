package com.clienttracker.client_tracker

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * "My day" on the home screen: your tasks due today and overdue (then the
 * next ones), with New task and New to-do. It shows what the app last saw
 * (saved by [save] over the "sahub/widget" channel) and says when that
 * was; "today" and "overdue" are worked out here, so they move with the
 * clock. Signed out, it shows no tasks.
 */
class TodayWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context))
    }

    companion object {
        private const val PREFS = "sahub_widget"
        private const val KEY = "today"
        private val ROWS = listOf(
            Row(R.id.row0, R.id.dot0, R.id.title0, R.id.due0),
            Row(R.id.row1, R.id.dot1, R.id.title1, R.id.due1),
            Row(R.id.row2, R.id.dot2, R.id.title2, R.id.due2),
            Row(R.id.row3, R.id.dot3, R.id.title3, R.id.due3),
        )

        private data class Row(val row: Int, val dot: Int, val title: Int, val due: Int)

        private data class Task(
            val id: Long,
            val title: String,
            val due: Date?,
            val time: String?,
            val minute: Int,
        )

        /** Keeps [json] (from the app) and redraws every widget. */
        fun save(context: Context, json: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY, json).apply()
            redraw(context)
        }

        fun redraw(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
            if (ids.isEmpty()) return
            val views = views(context)
            for (id in ids) manager.updateAppWidget(id, views)
        }

        private fun link(context: Context, uri: String, code: Int): PendingIntent {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri), context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return PendingIntent.getActivity(
                context, code, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun startOfToday(): Calendar = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        private fun daysFromToday(day: Date): Long {
            val today = startOfToday().timeInMillis
            val c = Calendar.getInstance().apply {
                time = day
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            // Rounded, so a clock change doesn't make it a day off.
            return Math.round((c.timeInMillis - today) / TimeUnit.DAYS.toMillis(1).toDouble())
        }

        private fun read(context: Context): Pair<JSONObject?, List<Task>> {
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY, null) ?: return null to emptyList()
            return try {
                val j = JSONObject(raw)
                val day = SimpleDateFormat("yyyy-MM-dd", Locale.US)
                val list = j.optJSONArray("tasks")
                val tasks = (0 until (list?.length() ?: 0)).mapNotNull { i ->
                    val t = list!!.optJSONObject(i) ?: return@mapNotNull null
                    Task(
                        id = t.optLong("id"),
                        title = t.optString("title"),
                        due = t.optString("due").takeIf { it.isNotEmpty() }
                            ?.let { runCatching { day.parse(it) }.getOrNull() },
                        time = t.optString("time").takeIf { it.isNotEmpty() },
                        // Minutes after midnight; no time sorts last.
                        minute = t.optInt("minute", 24 * 60),
                    )
                }
                j to tasks
            } catch (_: Exception) {
                null to emptyList()
            }
        }

        private fun views(context: Context): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_today)
            val (data, all) = read(context)
            val signedIn = data?.optBoolean("signedIn") == true

            v.setOnClickPendingIntent(R.id.header, link(context, "sahub://page/dailyReports", 1))
            v.setOnClickPendingIntent(R.id.new_task, link(context, "sahub://new/task", 2))
            v.setOnClickPendingIntent(R.id.new_todo, link(context, "sahub://new/todo", 3))

            // Overdue and today first, then the next ones with a day.
            val dated = all.filter { it.due != null }
                .sortedWith(compareBy({ it.due }, { it.minute }))
            val late = dated.count { daysFromToday(it.due!!) < 0 }
            val today = dated.count { daysFromToday(it.due!!) == 0L }
            val shown = if (signedIn) dated.take(ROWS.size) else emptyList()

            v.setTextViewText(
                R.id.summary,
                when {
                    !signedIn -> ""
                    late > 0 && today > 0 -> "$late overdue · $today today"
                    late > 0 -> "$late overdue"
                    today > 0 -> "$today due today"
                    else -> "Nothing due today"
                },
            )

            val weekday = SimpleDateFormat("EEE d", Locale.getDefault())
            for ((i, row) in ROWS.withIndex()) {
                val t = shown.getOrNull(i)
                if (t == null) {
                    v.setViewVisibility(row.row, View.GONE)
                    continue
                }
                val days = daysFromToday(t.due!!)
                val (label, colour) = when {
                    days < -1 -> "${-days} days late" to R.color.widget_overdue
                    days == -1L -> "Yesterday" to R.color.widget_overdue
                    days == 0L -> (t.time?.let { "by $it" } ?: "Today") to R.color.widget_today
                    days == 1L -> "Tomorrow" to R.color.widget_later
                    else -> weekday.format(t.due) to R.color.widget_later
                }
                v.setViewVisibility(row.row, View.VISIBLE)
                v.setTextViewText(row.title, t.title)
                v.setTextViewText(row.due, label)
                v.setInt(row.dot, "setColorFilter", context.getColor(colour))
                v.setOnClickPendingIntent(row.row, link(context, "sahub://task/${t.id}", 100 + i))
            }

            val empty = when {
                !signedIn -> "Open S&A Hub and sign in to see your tasks here."
                shown.isEmpty() -> "Nothing due. Enjoy the clear day."
                else -> null
            }
            v.setViewVisibility(R.id.empty, if (empty == null) View.GONE else View.VISIBLE)
            v.setTextViewText(R.id.empty, empty ?: "")
            if (empty != null) {
                v.setOnClickPendingIntent(R.id.empty, link(context, "sahub://page/dailyReports", 4))
            }

            val at = data?.optLong("updated") ?: 0L
            v.setTextViewText(
                R.id.updated,
                if (!signedIn || at == 0L) "" else {
                    val then = Date(at)
                    val sameDay = daysFromToday(then) == 0L
                    "Updated " + SimpleDateFormat(
                        if (sameDay) "HH:mm" else "d MMM, HH:mm",
                        Locale.getDefault(),
                    ).format(then)
                },
            )
            return v
        }
    }
}
