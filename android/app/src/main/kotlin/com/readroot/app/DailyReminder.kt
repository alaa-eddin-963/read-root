package com.readroot.app

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * The daily reminder. The app is usually closed when it is due, so the Dart
 * side writes the messages of the coming days in advance ("plan"); a day that
 * needs no reminder has no entry, and after the last entry reminders stop.
 *
 * Only the next entry has alarms, and they are inexact, which needs no "exact
 * alarm" permission. There are two: one within [WINDOW] of the chosen time,
 * which a sleeping (Doze) device holds back, and one that Doze lets through but
 * may come up to an hour late. Whichever is first moves both to the next entry.
 */
object DailyReminder {
    private const val PREFS = "daily_reminder"
    private const val PLAN = "plan"
    private const val MINUTES = "minutes"
    private const val CHANNEL = "reminders"
    private const val NOTIFICATION = 7001
    const val ACTION_DUE = "com.readroot.app.REMINDER_DUE"
    private const val EXTRA_DAY = "day"
    private const val PROMPT = 0
    private const val IDLE = 1

    /** The shortest window Android 12 and later grant. */
    private const val WINDOW = 10 * 60 * 1000L

    /** Set while the app is on screen: then there is nothing to remind of. */
    @Volatile
    var appVisible = false

    fun save(context: Context, minutes: Int, days: List<Map<String, String>>) {
        val plan = JSONArray()
        for (d in days) plan.put(JSONObject(d as Map<*, *>))
        prefs(context).edit().putInt(MINUTES, minutes).putString(PLAN, plan.toString()).apply()
        scheduleNext(context)
    }

    fun cancel(context: Context) {
        prefs(context).edit().clear().apply()
        cancelAlarms(context)
        dismiss(context)
    }

    fun dismiss(context: Context) = notifications(context).cancel(NOTIFICATION)

    /** Sets the alarm for the first planned day whose time is still ahead. */
    fun scheduleNext(context: Context) {
        val minutes = prefs(context).getInt(MINUTES, -1)
        val now = System.currentTimeMillis()
        val next = if (minutes < 0) null else plan(context)
            .mapNotNull { d -> timeOf(d.optString("day"), minutes)?.let { d.optString("day") to it } }
            .filter { it.second > now }
            .minByOrNull { it.second }
        if (next == null) {
            cancelAlarms(context)
            return
        }
        val (day, time) = next
        alarms(context).setWindow(
            AlarmManager.RTC_WAKEUP, time, WINDOW, alarm(context, PROMPT, day),
        )
        alarms(context).setAndAllowWhileIdle(
            AlarmManager.RTC_WAKEUP, time, alarm(context, IDLE, day),
        )
    }

    private fun cancelAlarms(context: Context) {
        for (which in listOf(PROMPT, IDLE)) alarms(context).cancel(alarm(context, which, null))
    }

    /** The alarm for [day] went off. */
    fun due(context: Context, day: String?) {
        // Held back past midnight (a sleeping device): the text is outdated.
        val today = dayFormat().format(Date())
        val entry = plan(context).firstOrNull { it.optString("day") == day }
        if (entry != null && day == today && !appVisible) {
            show(context, entry.optString("title"), entry.optString("body"))
        }
        scheduleNext(context)
    }

    fun allowed(context: Context): Boolean {
        val nm = notifications(context)
        if (!nm.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        createChannel(context)
        return nm.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun show(context: Context, title: String, body: String) {
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        val tap = PendingIntent.getActivity(
            context, 0, open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        createChannel(context)
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL)
        } else {
            Notification.Builder(context)
        }
        notifications(context).notify(
            NOTIFICATION,
            builder
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setCategory(Notification.CATEGORY_REMINDER)
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        notifications(context).createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                context.getString(R.string.reminder_channel_name),
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply { description = context.getString(R.string.reminder_channel_description) },
        )
    }

    private fun plan(context: Context): List<JSONObject> = try {
        val a = JSONArray(prefs(context).getString(PLAN, null) ?: "[]")
        (0 until a.length()).map(a::getJSONObject)
    } catch (_: JSONException) {
        emptyList()
    }

    private fun timeOf(day: String, minutes: Int): Long? {
        val date = try {
            dayFormat().parse(day)
        } catch (_: java.text.ParseException) {
            null
        } ?: return null
        return Calendar.getInstance().apply {
            time = date
            set(Calendar.HOUR_OF_DAY, minutes / 60)
            set(Calendar.MINUTE, minutes % 60)
        }.timeInMillis
    }

    // Locale.US: day keys use Latin digits whatever the device's language.
    private fun dayFormat() = SimpleDateFormat("yyyy-MM-dd", Locale.US)

    private fun alarm(context: Context, which: Int, day: String?) = PendingIntent.getBroadcast(
        context, which,
        Intent(context, ReminderReceiver::class.java).setAction(ACTION_DUE).putExtra(EXTRA_DAY, day),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun dayOf(intent: Intent): String? = intent.getStringExtra(EXTRA_DAY)

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun alarms(context: Context) = context.getSystemService(AlarmManager::class.java)
    private fun notifications(context: Context) =
        context.getSystemService(NotificationManager::class.java)
}

/** The alarm itself, and the events after which Android has dropped it. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            DailyReminder.ACTION_DUE -> DailyReminder.due(context, DailyReminder.dayOf(intent))
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED -> DailyReminder.scheduleNext(context)
        }
    }
}

/** The `readroot/reminder` channel: the plan, and the permission to notify. */
class ReminderChannel(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var asking: MethodChannel.Result? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "readroot/reminder").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedule" -> {
                        DailyReminder.save(
                            activity,
                            call.argument<Int>("minutes")!!,
                            call.argument<List<Map<String, String>>>("days")!!,
                        )
                        result.success(null)
                    }
                    "cancel" -> {
                        DailyReminder.cancel(activity)
                        result.success(null)
                    }
                    "allowed" -> result.success(DailyReminder.allowed(activity))
                    "ask" -> ask(result)
                    "openSettings" -> {
                        openSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun ask(result: MethodChannel.Result) {
        val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (granted || asking != null) {
            result.success(DailyReminder.allowed(activity))
            return
        }
        asking = result
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST)
    }

    /** Returns whether the answer was for this channel. */
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQUEST) return false
        asking?.success(DailyReminder.allowed(activity))
        asking = null
        return true
    }

    private fun openSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
        }
        try {
            activity.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // Nothing to open on this device.
        }
    }

    fun close() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    companion object {
        private const val REQUEST = 9402
    }
}
