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

    AsyncFunction("getDailyUsage") { startMs: Double, endMs: Double, targets: List<Map<String, Any>> ->
      if (!UsageStatsReader.hasUsageStatsPermission(context)) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      val start = startMs.toLong()
      val end = endMs.toLong()
      if (end <= start) {
        return@AsyncFunction emptyList<Map<String, Any>>()
      }

      val usageByPackage = UsageStatsReader.foregroundUsageByPackage(context, start, end)

      targets.mapNotNull { target ->
        val targetId = target["id"] as? String ?: return@mapNotNull null
        val packages = stringList(target["androidPackageNames"])
        val rawMilliseconds = packages.sumOf { packageName -> usageByPackage[packageName] ?: 0L }
        val minutes = (rawMilliseconds / 60000.0).roundToInt()

        mapOf(
          "targetId" to targetId,
          "minutes" to minutes,
          "source" to "device",
          "rawMilliseconds" to rawMilliseconds.toDouble()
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

      UsageStatsReader.foregroundUsageByPackage(context, start, end)
        .filter { (_, durationMs) -> durationMs > 0L }
        .toList()
        .sortedByDescending { (_, durationMs) -> durationMs }
        .map { (packageName, durationMs) ->
          mapOf(
            "kind" to "application",
            "identifier" to packageName,
            "displayName" to appLabel(packageName),
            "deviceModel" to "Android",
            "startMs" to start.toDouble(),
            "endMs" to end.toDouble(),
            "durationMs" to durationMs.toDouble(),
            "minutes" to (durationMs / 60000.0).roundToInt()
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

  private fun stringList(value: Any?): List<String> {
    return (value as? List<*>)?.mapNotNull { it as? String } ?: emptyList()
  }
}
