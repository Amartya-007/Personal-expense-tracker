package com.MyKhata.mykhata

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony
import android.util.Log
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.security.MessageDigest
import java.security.NoSuchAlgorithmException
import java.util.UUID

class IncomingSmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return

        // Same switch as Settings > Detect bank SMS (Flutter's shared_preferences
        // stores it as "flutter.auto_sms_detection"; on by default). When it is
        // off, nothing is read or stored.
        val flutterPrefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
        if (!flutterPrefs.getBoolean(AUTO_DETECTION_KEY, true)) return

        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (messages.isNullOrEmpty()) {
            Log.d("IncomingSmsReceiver", "Received SMS_RECEIVED intent but messages array was empty")
            return
        }

        Log.d("IncomingSmsReceiver", "SMS_RECEIVED triggered with ${messages.size} raw message parts")

        // Only supported bank sender headers are kept; OTPs and personal messages are dropped.
        val grouped = messages
            .groupBy { it.originatingAddress.orEmpty() }
            .filterKeys { isSupportedSender(it) }
        if (grouped.isEmpty()) return

        val preferences = context.getSharedPreferences(STORAGE_NAME, Context.MODE_PRIVATE)

        // The receiver and MainActivity both read-modify-write the queue.
        synchronized(LOCK) {
            val existing: JSONArray = try {
                JSONArray(preferences.getString(PENDING_KEY, "[]") ?: "[]")
            } catch (_: JSONException) {
                JSONArray().also {
                    preferences.edit().putString(PENDING_KEY, it.toString()).apply()
                }
            }

            val knownIds = mutableSetOf<String>()
            for (index in 0 until existing.length()) {
                existing.optJSONObject(index)?.optString("id")?.let(knownIds::add)
            }

            grouped.forEach { (sender, parts) ->
                val body = parts
                    .joinToString(separator = "") { it.messageBody.orEmpty() }
                    .take(MAX_BODY_LENGTH)
                if (body.isBlank()) return@forEach

                val receivedAt = parts.maxOfOrNull { it.timestampMillis } ?: System.currentTimeMillis()
                val id = stableId(sender, receivedAt, body)
                if (knownIds.contains(id)) {
                    Log.d("IncomingSmsReceiver", "Skipping duplicate SMS ID $id")
                    return@forEach
                }

                Log.d("IncomingSmsReceiver", "Captured new SMS (ID: $id, ${body.length} chars)")

                existing.put(
                    JSONObject()
                        .put("id", id)
                        .put("sender", sender)
                        .put("body", body)
                        .put("receivedAt", receivedAt)
                )
                knownIds.add(id)
            }

            val firstKeptIndex = (existing.length() - MAX_PENDING_MESSAGES).coerceAtLeast(0)
            val trimmed = JSONArray()
            for (index in firstKeptIndex until existing.length()) {
                existing.optJSONObject(index)?.let(trimmed::put)
            }

            preferences.edit().putString(PENDING_KEY, trimmed.toString()).apply()
            Log.d("IncomingSmsReceiver", "Pending SMS queue updated in SharedPreferences. Total queued: ${trimmed.length()}")
        }
    }

    private fun stableId(sender: String, timestamp: Long, body: String): String {
        return try {
            val digest = MessageDigest.getInstance("SHA-256")
                .digest("$sender|$timestamp|$body".toByteArray())
            digest.joinToString(separator = "") { byte -> "%02x".format(byte.toInt() and 0xff) }
        } catch (_: NoSuchAlgorithmException) {
            UUID.randomUUID().toString()
        }
    }

    companion object {
        const val STORAGE_NAME = "sms_capture"
        const val PENDING_KEY = "pending_messages"
        const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
        const val AUTO_DETECTION_KEY = "flutter.auto_sms_detection"
        val LOCK = Any()
        // Keep in sync with SmsSenderFilter in lib/services/sms/sms_sender_filter.dart.
        private val SUPPORTED_BANKS = listOf("HDFC", "SBI", "AXIS", "BOI")
        private val SENDER_HEADER = Regex("^(?:[A-Z]{2}-([A-Z0-9]{3,8})(?:-[STPG])?|[A-Z]{2}([A-Z0-9]{3,8}))$")

        fun isSupportedSender(sender: String): Boolean {
            val match = SENDER_HEADER.matchEntire(sender.trim().uppercase()) ?: return false
            val name = match.groups[1]?.value ?: match.groups[2]?.value ?: return false
            return SUPPORTED_BANKS.any { name.startsWith(it) }
        }
        private const val MAX_BODY_LENGTH = 4_000
        private const val MAX_PENDING_MESSAGES = 100
    }
}
