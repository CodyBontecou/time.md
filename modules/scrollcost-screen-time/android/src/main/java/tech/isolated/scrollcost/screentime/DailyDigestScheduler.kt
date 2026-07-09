package tech.isolated.scrollcost.screentime

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

object DailyDigestScheduler {
  const val ACTION_DAILY_DIGEST = "tech.isolated.scrollcost.screentime.DAILY_DIGEST"
  private const val REQUEST_CODE = 43091
  private const val PREFS_NAME = "scrollcost_daily_digest"
  private const val KEY_HOUR = "hour"
  private const val KEY_MINUTE = "minute"
  private const val KEY_HOURLY_VALUE = "hourlyValue"
  private const val KEY_CURRENCY_SYMBOL = "currencySymbol"
  private const val KEY_TARGETS = "targets"

  fun saveConfig(
    context: Context,
    hour: Int,
    minute: Int,
    hourlyValue: Double,
    currencySymbol: String,
    targets: List<Map<String, Any>>
  ) {
    val serializedTargets = JSONArray()
    targets.forEach { target ->
      val json = JSONObject()
      json.put("id", target["id"] as? String ?: return@forEach)
      json.put("name", target["name"] as? String ?: "Tracked scrolling")
      json.put("enabled", target["enabled"] as? Boolean ?: true)
      json.put("historyMinutes", numberValue(target["historyMinutes"]).toInt())
      json.put("remoteMinutes", numberValue(target["remoteMinutes"]).toInt())
      json.put("androidPackageNames", JSONArray(stringList(target["androidPackageNames"])))
      serializedTargets.put(json)
    }

    context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
      .edit()
      .putInt(KEY_HOUR, hour.coerceIn(0, 23))
      .putInt(KEY_MINUTE, minute.coerceIn(0, 59))
      .putFloat(KEY_HOURLY_VALUE, hourlyValue.toFloat())
      .putString(KEY_CURRENCY_SYMBOL, currencySymbol)
      .putString(KEY_TARGETS, serializedTargets.toString())
      .apply()
  }

  fun hasConfig(context: Context): Boolean {
    return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).contains(KEY_TARGETS)
  }

  fun schedule(context: Context) {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    val hour = prefs.getInt(KEY_HOUR, 21)
    val minute = prefs.getInt(KEY_MINUTE, 30)
    val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    val pendingIntent = pendingIntent(context)
    val firstTrigger = nextTriggerMillis(hour, minute)

    alarmManager.setInexactRepeating(
      AlarmManager.RTC_WAKEUP,
      firstTrigger,
      AlarmManager.INTERVAL_DAY,
      pendingIntent
    )
  }

  fun cancel(context: Context) {
    val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    alarmManager.cancel(pendingIntent(context))
  }

  fun loadDigestConfig(context: Context): DigestConfig {
    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    return DigestConfig(
      hourlyValue = prefs.getFloat(KEY_HOURLY_VALUE, 0f).toDouble(),
      currencySymbol = prefs.getString(KEY_CURRENCY_SYMBOL, "$")?.trim().orEmpty().ifBlank { "$" },
      targets = parseTargets(prefs.getString(KEY_TARGETS, "[]") ?: "[]")
    )
  }

  private fun pendingIntent(context: Context): PendingIntent {
    val intent = Intent(context, DailyDigestReceiver::class.java).apply {
      action = ACTION_DAILY_DIGEST
    }
    val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
  }

  private fun nextTriggerMillis(hour: Int, minute: Int): Long {
    val calendar = Calendar.getInstance().apply {
      set(Calendar.HOUR_OF_DAY, hour)
      set(Calendar.MINUTE, minute)
      set(Calendar.SECOND, 0)
      set(Calendar.MILLISECOND, 0)
    }

    if (calendar.timeInMillis <= System.currentTimeMillis()) {
      calendar.add(Calendar.DAY_OF_YEAR, 1)
    }

    return calendar.timeInMillis
  }

  private fun parseTargets(serializedTargets: String): List<DigestTarget> {
    val json = JSONArray(serializedTargets)
    return buildList {
      for (index in 0 until json.length()) {
        val item = json.optJSONObject(index) ?: continue
        add(
          DigestTarget(
            id = item.optString("id"),
            name = item.optString("name", "Tracked scrolling"),
            enabled = item.optBoolean("enabled", true),
            historyMinutes = item.optInt("historyMinutes", 0),
            remoteMinutes = item.optInt("remoteMinutes", 0),
            androidPackageNames = jsonStringList(item.optJSONArray("androidPackageNames"))
          )
        )
      }
    }
  }

  private fun stringList(value: Any?): List<String> {
    return (value as? List<*>)?.mapNotNull { it as? String } ?: emptyList()
  }

  private fun numberValue(value: Any?): Double {
    return when (value) {
      is Number -> value.toDouble()
      is String -> value.toDoubleOrNull() ?: 0.0
      else -> 0.0
    }
  }

  private fun jsonStringList(value: JSONArray?): List<String> {
    if (value == null) return emptyList()
    return buildList {
      for (index in 0 until value.length()) {
        val item = value.optString(index)
        if (item.isNotBlank()) add(item)
      }
    }
  }
}

data class DigestConfig(
  val hourlyValue: Double,
  val currencySymbol: String,
  val targets: List<DigestTarget>
)

data class DigestTarget(
  val id: String,
  val name: String,
  val enabled: Boolean,
  val historyMinutes: Int,
  val remoteMinutes: Int,
  val androidPackageNames: List<String>
)
