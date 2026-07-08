package tech.isolated.scrollcost.screentime

import android.Manifest
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Process
import kotlin.math.max
import kotlin.math.min

object UsageStatsReader {
  fun hasUsageStatsPermission(context: Context): Boolean {
    val appOpsManager = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      appOpsManager.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
    } else {
      @Suppress("DEPRECATION")
      appOpsManager.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
    }

    if (mode == AppOpsManager.MODE_DEFAULT) {
      return context.checkCallingOrSelfPermission(Manifest.permission.PACKAGE_USAGE_STATS) == PackageManager.PERMISSION_GRANTED
    }

    return mode == AppOpsManager.MODE_ALLOWED
  }

  fun foregroundUsageByPackage(context: Context, startMs: Long, endMs: Long): Map<String, Long> {
    val usageStatsManager = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
    val events = usageStatsManager.queryEvents(startMs, endMs)
    val event = UsageEvents.Event()
    val activeSince = mutableMapOf<String, Long>()
    val totals = mutableMapOf<String, Long>()

    while (events.hasNextEvent()) {
      events.getNextEvent(event)
      val packageName = event.packageName ?: continue
      val eventTime = event.timeStamp.coerceIn(startMs, endMs)

      when {
        isForegroundEvent(event.eventType) -> activeSince.putIfAbsent(packageName, eventTime)
        isBackgroundEvent(event.eventType) -> {
          val startedAt = activeSince.remove(packageName) ?: continue
          addDuration(totals, packageName, startedAt, eventTime, startMs, endMs)
        }
      }
    }

    activeSince.forEach { (packageName, startedAt) ->
      addDuration(totals, packageName, startedAt, endMs, startMs, endMs)
    }

    return totals
  }

  private fun addDuration(
    totals: MutableMap<String, Long>,
    packageName: String,
    rawStart: Long,
    rawEnd: Long,
    rangeStart: Long,
    rangeEnd: Long
  ) {
    val clippedStart = max(rawStart, rangeStart)
    val clippedEnd = min(rawEnd, rangeEnd)
    val duration = clippedEnd - clippedStart

    if (duration > 0) {
      totals[packageName] = (totals[packageName] ?: 0L) + duration
    }
  }

  private fun isForegroundEvent(eventType: Int): Boolean {
    @Suppress("DEPRECATION")
    val moveToForeground = UsageEvents.Event.MOVE_TO_FOREGROUND
    return eventType == moveToForeground ||
      (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && eventType == UsageEvents.Event.ACTIVITY_RESUMED)
  }

  private fun isBackgroundEvent(eventType: Int): Boolean {
    @Suppress("DEPRECATION")
    val moveToBackground = UsageEvents.Event.MOVE_TO_BACKGROUND
    return eventType == moveToBackground ||
      (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && eventType == UsageEvents.Event.ACTIVITY_PAUSED)
  }
}
