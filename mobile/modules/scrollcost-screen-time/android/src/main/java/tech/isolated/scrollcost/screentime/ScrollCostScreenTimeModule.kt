package tech.isolated.scrollcost.screentime

import android.content.Context
import android.content.Intent
import android.provider.Settings
import android.util.Base64
import expo.modules.kotlin.exception.Exceptions
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import java.nio.charset.StandardCharsets
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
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

    AsyncFunction("encryptCrossPlatformSnapshot") { keyBase64Url: String, plaintext: String, aad: String ->
      val key = decodeBase64Url(keyBase64Url)
      require(key.size == 32) { "Cross-platform sync requires a 256-bit key." }

      val nonce = ByteArray(12)
      SecureRandom().nextBytes(nonce)
      val cipher = Cipher.getInstance("AES/GCM/NoPadding")
      cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
      cipher.updateAAD(aad.toByteArray(StandardCharsets.UTF_8))
      val ciphertext = cipher.doFinal(plaintext.toByteArray(StandardCharsets.UTF_8))
      mapOf(
        "nonce" to encodeBase64Url(nonce),
        "ciphertext" to encodeBase64Url(ciphertext)
      )
    }

    AsyncFunction("decryptCrossPlatformSnapshot") { keyBase64Url: String, nonceBase64Url: String, ciphertextBase64Url: String, aad: String ->
      val key = decodeBase64Url(keyBase64Url)
      val nonce = decodeBase64Url(nonceBase64Url)
      val ciphertext = decodeBase64Url(ciphertextBase64Url)
      require(key.size == 32) { "Cross-platform sync requires a 256-bit key." }
      require(nonce.size == 12) { "Cross-platform sync nonce is invalid." }
      require(ciphertext.size > 16) { "Cross-platform sync ciphertext is invalid." }

      val cipher = Cipher.getInstance("AES/GCM/NoPadding")
      cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
      cipher.updateAAD(aad.toByteArray(StandardCharsets.UTF_8))
      val plaintext = cipher.doFinal(ciphertext)
      String(plaintext, StandardCharsets.UTF_8)
    }

    AsyncFunction("scheduleDailyDigest") { hour: Double, minute: Double, targets: List<Map<String, Any>> ->
      DailyDigestScheduler.saveConfig(
        context = context,
        hour = hour.toInt(),
        minute = minute.toInt(),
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

  private fun encodeBase64Url(value: ByteArray): String =
    Base64.encodeToString(value, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)

  private fun decodeBase64Url(value: String): ByteArray =
    Base64.decode(value, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)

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
