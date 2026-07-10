package tech.isolated.scrollcost.screentime

import android.content.Context
import android.content.Intent
import android.provider.Settings
import expo.modules.kotlin.exception.Exceptions
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import kotlin.math.roundToInt

class ScrollCostScreenTimeModule : Module() {
  private val context: Context
    get() = appContext.reactContext ?: throw Exceptions.ReactContextLost()

  override fun definition() = ModuleDefinition {
    Name("ScrollCostScreenTime")

    AsyncFunction("getAuthorizationStatus") {
      authorizationStatus()
    }

    AsyncFunction("requestAuthorization") {
      if (!UsageStatsReader.hasUsageStatsPermission(context)) {
        openUsageAccessSettings()
      }
      authorizationStatus()
    }

    AsyncFunction("openSettings") {
      openUsageAccessSettings()
    }

    AsyncFunction("getDailyUsage") { startMs: Double, endMs: Double ->
      if (!UsageStatsReader.hasUsageStatsPermission(context)) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      val start = startMs.toLong()
      val end = endMs.toLong()
      if (end <= start) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      UsageStatsReader.foregroundUsageByPackage(context, start, end)
        .filter { (packageName, durationMs) -> packageName != context.packageName && durationMs > 0L }
        .toList()
        .sortedByDescending { (_, durationMs) -> durationMs }
        .map { (packageName, durationMs) ->
          val displayName = appLabel(packageName)
          mapOf(
            "targetId" to "app:android:$packageName",
            "identifier" to packageName,
            "type" to "app",
            "name" to displayName,
            "displayName" to displayName,
            "minutes" to (durationMs / 60000.0).roundToInt(),
            "source" to "device",
            "rawMilliseconds" to durationMs.toDouble(),
            "sourceMinutes" to mapOf("mobile" to (durationMs / 60000.0))
          )
        }
    }

    AsyncFunction("getDetailedUsage") { startMs: Double, endMs: Double ->
      if (!UsageStatsReader.hasUsageStatsPermission(context)) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      val start = startMs.toLong()
      val end = endMs.toLong()
      if (end <= start) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      UsageStatsReader.foregroundSessions(context, start, end)
        .filter { session -> session.packageName != context.packageName && session.durationMs > 0L }
        .map { session ->
          mapOf(
            "kind" to "application",
            "identifier" to session.packageName,
            "displayName" to appLabel(session.packageName),
            "deviceModel" to "Android",
            "startMs" to session.startMs.toDouble(),
            "endMs" to session.endMs.toDouble(),
            "durationMs" to session.durationMs.toDouble(),
            "minutes" to (session.durationMs / 60000.0).roundToInt()
          )
        }
    }

    AsyncFunction("scheduleDailyDigest") { hour: Double, minute: Double, hourlyValue: Double, currencySymbol: String, targets: List<Map<String, Any>> ->
      DailyDigestScheduler.saveConfig(
        context = context,
        hour = hour.toInt(),
        minute = minute.toInt(),
        hourlyValue = hourlyValue,
        currencySymbol = currencySymbol,
        targets = targets
      )
      DailyDigestScheduler.schedule(context)
      true
    }

    AsyncFunction("cancelDailyDigest") {
      DailyDigestScheduler.cancel(context)
    }
  }

  private fun authorizationStatus(): String = if (UsageStatsReader.hasUsageStatsPermission(context)) "authorized" else "denied"

  private fun openUsageAccessSettings() {
    val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
      addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    context.startActivity(intent)
  }

  private fun appLabel(packageName: String): String {
    return try {
      val packageManager = context.packageManager
      val applicationInfo = packageManager.getApplicationInfo(packageName, 0)
      packageManager.getApplicationLabel(applicationInfo).toString()
    } catch (error: Exception) {
      packageName
    }
  }
}
