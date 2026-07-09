package tech.isolated.scrollcost.screentime

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.text.NumberFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.roundToInt

class DailyDigestReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent?) {
    if (intent?.action != DailyDigestScheduler.ACTION_DAILY_DIGEST) {
      return
    }

    val config = DailyDigestScheduler.loadDigestConfig(context)
    if (config.targets.isEmpty()) {
      return
    }

    val now = System.currentTimeMillis()
    val startOfDay = Calendar.getInstance().apply {
      timeInMillis = now
      set(Calendar.HOUR_OF_DAY, 0)
      set(Calendar.MINUTE, 0)
      set(Calendar.SECOND, 0)
      set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    if (!UsageStatsReader.hasUsageStatsPermission(context)) {
      postNotification(
        context,
        "ScrollCost needs Usage Access",
        "Turn on Usage Access so your daily scroll cost can be calculated."
      )
      return
    }

    val usageByPackage = UsageStatsReader.foregroundUsageByPackage(context, startOfDay, now)
    val rawMilliseconds = config.targets
      .filter { it.enabled }
      .sumOf { target ->
        val appMilliseconds = target.androidPackageNames.sumOf { packageName -> usageByPackage[packageName] ?: 0L }
        val importedHistoryMilliseconds = target.historyMinutes.coerceAtLeast(0) * 60_000L
        val cloudMilliseconds = target.remoteMinutes.coerceAtLeast(0) * 60_000L
        appMilliseconds + importedHistoryMilliseconds + cloudMilliseconds
      }
    val minutes = (rawMilliseconds / 60000.0).roundToInt()
    val cost = (minutes / 60.0) * config.hourlyValue
    val formattedCost = formatCurrency(config.currencySymbol, cost)
    val formattedDuration = formatDuration(minutes)

    postNotification(
      context,
      "Today’s scroll cost is ready",
      "$formattedDuration of tracked scrolling cost $formattedCost today"
    )
  }

  private fun postNotification(context: Context, title: String, body: String) {
    val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    val channelId = "daily-digest"

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      val channel = NotificationChannel(
        channelId,
        "Daily ScrollCost Digest",
        NotificationManager.IMPORTANCE_DEFAULT
      )
      notificationManager.createNotificationChannel(channel)
    }

    val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      Notification.Builder(context, channelId)
    } else {
      @Suppress("DEPRECATION")
      Notification.Builder(context)
    }

    val notification = builder
      .setSmallIcon(android.R.drawable.ic_dialog_info)
      .setContentTitle(title)
      .setContentText(body)
      .setStyle(Notification.BigTextStyle().bigText(body))
      .setAutoCancel(true)
      .build()

    notificationManager.notify(43091, notification)
  }

  private fun formatCurrency(symbol: String, value: Double): String {
    val rounded = value.roundToInt()
    val number = NumberFormat.getIntegerInstance(Locale.getDefault()).format(rounded)
    return "$symbol$number"
  }

  private fun formatDuration(totalMinutes: Int): String {
    val hours = totalMinutes / 60
    val minutes = totalMinutes % 60

    return when {
      hours <= 0 -> "${minutes}m"
      minutes == 0 -> "${hours}h"
      else -> "${hours}h ${minutes}m"
    }
  }
}
