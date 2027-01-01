package com.joelpjoji.one.wallet

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.abs

object CaptureNotificationTracker {
    private const val PREFS_NAME = "capture_notification_tracker"
    private const val KEY_RECENT_NOTIFICATIONS = "recent_notifications"
    private const val DEDUPE_WINDOW_MS = 120_000L // 2 minutes
    // Same amount on the same card/account: the bank SMS and the app push for
    // one payment can land minutes apart. Mirrors the 15-minute window of the
    // in-app review-queue dedupe (Dart `isDuplicateCandidate`).
    internal const val SAME_ACCOUNT_DEDUPE_WINDOW_MS = 900_000L // 15 minutes
    private const val CLEANUP_WINDOW_MS = SAME_ACCOUNT_DEDUPE_WINDOW_MS
    private const val SBN_DEDUPE_WINDOW_MS = 60_000L // 1 minute
    private val NUMERIC_TOKEN_REGEX = Regex(
        "[0-9]{1,3}(?:\\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9][0-9.,]*",
    )
    private val ZERO_DECIMAL_CURRENCY_REGEX = Regex(
        "\\b(?:JPY|KRW|VND|CLP|ISK|PYG|UGX|RWF|XAF|XOF|XPF|DJF|GNF|KMF|BIF|VUV)\\b",
        RegexOption.IGNORE_CASE,
    )
    private val THREE_DECIMAL_CURRENCY_REGEX = Regex(
        "\\b(?:BHD|KWD|OMR|TND|IQD|JOD|LYD)\\b",
        RegexOption.IGNORE_CASE,
    )
    private val CNY_REGEX = Regex("\\bCNY\\b", RegexOption.IGNORE_CASE)
    // Vietnamese dong symbols: ₫, or đ written next to the number.
    private val VND_SYMBOL_REGEX = Regex("₫|(?<=[0-9] ?)đ(?![A-Za-z\\u00C0-\\u1EF9])|đ(?= ?[0-9])")
    // Mirrors the high-denomination list of Dart `_maxCaptureMajor`.
    private val HIGH_DENOMINATION_REGEX = Regex(
        "(?i:\\b(?:IDR|VND|KRW|IRR|LAK|UZS|PYG|GNF|LBP|COP|UGX|MGA|KHR|MMK|TZS|SLL|CLP|HUF|ISK)\\b)|\\bRp\\.?(?=\\s?[0-9])|₩|₫|(?<=[0-9] ?)đ(?![A-Za-z\\u00C0-\\u1EF9])|đ(?= ?[0-9])",
    )

    data class NotificationRecord(
        val normalizedAmount: Long,
        val direction: String,
        val last4: String?,
        val timestamp: Long
    )

    private val recentNotifications = CopyOnWriteArrayList<NotificationRecord>()
    private val recentSbnEvents = java.util.concurrent.ConcurrentHashMap<String, Long>()

    internal var clock: () -> Long = System::currentTimeMillis

    internal fun resetForTesting(context: Context) {
        recentNotifications.clear()
        recentSbnEvents.clear()
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit().clear().commit()
    }

    /** Simulates process death: in-memory records go, persisted ones stay. */
    internal fun dropMemoryForTesting() {
        recentNotifications.clear()
    }

    private fun hydrateFromPrefsIfEmpty(context: Context, now: Long) {
        if (recentNotifications.isNotEmpty()) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val savedJson = prefs.getString(KEY_RECENT_NOTIFICATIONS, null) ?: return
        try {
            val array = JSONArray(savedJson)
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val ts = obj.optLong("ts", 0L)
                if (now - ts <= CLEANUP_WINDOW_MS) {
                    val amt = obj.optLong("amt", -1L)
                    if (amt < 0L) continue
                    val dir = obj.optString("dir", "unknown")
                    val l4 = if (obj.has("l4") && !obj.isNull("l4")) obj.getString("l4") else null
                    recentNotifications.add(NotificationRecord(amt, dir, l4, ts))
                }
            }
        } catch (error: Exception) {
            android.util.Log.w("1WalletCapture", "Failed to hydrate notification tracker: ${error.javaClass.simpleName}")
        }
    }

    @Synchronized
    fun canShowNotification(
        context: Context,
        rawAmount: String?,
        text: String,
        last4: String?,
    ): Boolean {
        val now = clock()
        hydrateFromPrefsIfEmpty(context, now)
        cleanOldRecords(context, now)

        val normalized = normalizeAmount(rawAmount) ?: return true
        val direction = detectDirection(text)

        for (record in recentNotifications) {
            if (record.normalizedAmount != normalized) continue
            val directionsCompatible = record.direction == "unknown" ||
                direction == "unknown" ||
                record.direction == direction
            if (!directionsCompatible) continue
            val age = now - record.timestamp
            val sameAccount = record.last4 != null && record.last4 == last4
            val accountsCompatible = record.last4 == null ||
                last4 == null ||
                record.last4 == last4
            if (sameAccount && age <= SAME_ACCOUNT_DEDUPE_WINDOW_MS) return false
            if (accountsCompatible && age <= DEDUPE_WINDOW_MS) return false
        }
        return true
    }

    @Synchronized
    fun recordNotification(
        context: Context,
        rawAmount: String?,
        text: String,
        last4: String?,
    ) {
        val now = clock()
        hydrateFromPrefsIfEmpty(context, now)
        cleanOldRecords(context, now)
        val normalized = normalizeAmount(rawAmount) ?: return
        val direction = detectDirection(text)
        recentNotifications.add(NotificationRecord(normalized, direction, last4, now))
        persistRecords(context)
    }

    @Synchronized
    fun shouldShowNotification(
        context: Context,
        rawAmount: String?,
        text: String,
        last4: String?
    ): Boolean {
        if (!canShowNotification(context, rawAmount, text, last4)) return false
        recordNotification(context, rawAmount, text, last4)
        return true
    }

    /**
     * True when the same status-bar notification (key + text) was already
     * captured within the last minute. Only checks: call
     * [markStatusBarNotificationSeen] once the notification has been handled
     * (spooled or ignored), so a repost after a failed save is still captured.
     */
    @Synchronized
    fun isRecentStatusBarNotification(sbnKey: String, text: String): Boolean {
        val now = System.currentTimeMillis()
        val it = recentSbnEvents.entries.iterator()
        while (it.hasNext()) {
            val entry = it.next()
            if (now - entry.value > SBN_DEDUPE_WINDOW_MS) {
                it.remove()
            }
        }
        val lastSeen = recentSbnEvents[statusBarEventKey(sbnKey, text)]
        return lastSeen != null && (now - lastSeen) <= SBN_DEDUPE_WINDOW_MS
    }

    @Synchronized
    fun markStatusBarNotificationSeen(sbnKey: String, text: String) {
        recentSbnEvents[statusBarEventKey(sbnKey, text)] = System.currentTimeMillis()
    }

    private fun statusBarEventKey(sbnKey: String, text: String): String = "$sbnKey:${text.hashCode()}"

    /** Pre-v4 hashed id; only used to cancel alerts posted before ids came from [CaptureQueue]. */
    fun legacyNotificationIdForEntry(entryId: String): Int =
        4000 + ((entryId.hashCode() and 0x7FFFFFFF) % 100_000)

    fun getNotificationId(rawAmount: String?, last4: String?): Int {
        val normalized = normalizeAmount(rawAmount)
        return if (normalized != null) {
            val key = "$normalized:${last4 ?: ""}"
            4000 + ((key.hashCode() and 0x7FFFFFFF) % 100_000)
        } else {
            (System.currentTimeMillis() % 100000).toInt() + 4000
        }
    }

    /**
     * Mirrors Dart `_maxCaptureMajor`: amounts at or above this many minor units
     * (phone or reference numbers) are not amounts. [highDenominationSource] is the
     * text whose currency decides the limit.
     */
    internal fun maxCaptureMinor(candidate: String, highDenominationSource: String): Long {
        val maxMajor = if (HIGH_DENOMINATION_REGEX.containsMatchIn(highDenominationSource)) {
            1_000_000_000_000L
        } else {
            1_000_000_000L
        }
        var limit = maxMajor
        repeat(detectMinorUnits(candidate)) { limit *= 10L }
        return limit
    }

    internal fun currencyHint(raw: String): String? {
        val three = THREE_DECIMAL_CURRENCY_REGEX.find(raw)
        if (three != null) return three.value.uppercase(java.util.Locale.ROOT)
        if (CNY_REGEX.containsMatchIn(raw)) return "CNY"
        val zero = ZERO_DECIMAL_CURRENCY_REGEX.find(raw)
        if (zero != null) return zero.value.uppercase(java.util.Locale.ROOT)
        if (raw.contains("₩")) return "KRW"
        if (VND_SYMBOL_REGEX.containsMatchIn(raw)) return "VND"
        if (raw.contains("¥")) return "JPY"
        return null
    }

    private fun detectMinorUnits(raw: String): Int = when {
        THREE_DECIMAL_CURRENCY_REGEX.containsMatchIn(raw) -> 3
        CNY_REGEX.containsMatchIn(raw) -> 2
        ZERO_DECIMAL_CURRENCY_REGEX.containsMatchIn(raw) || raw.contains("¥") || raw.contains("₩") ||
            VND_SYMBOL_REGEX.containsMatchIn(raw) -> 0
        else -> 2
    }

    fun normalizeAmount(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        val text = CaptureNotificationHelper.normalizeCaptureSpaces(raw)
        val token = NUMERIC_TOKEN_REGEX.find(text)?.value?.replace(" ", "")?.trimEnd('.', ',') ?: return null
        if (token.isEmpty()) return null

        val minorDigits = detectMinorUnits(text)
        val hasDot = token.contains('.')
        val hasComma = token.contains(',')
        val normalized = when {
            hasDot && hasComma -> {
                if (token.lastIndexOf(',') > token.lastIndexOf('.')) {
                    token.replace(".", "").replace(',', '.')
                } else {
                    token.replace(",", "")
                }
            }
            hasComma -> {
                val parts = token.split(',')
                if (parts.size == 2 && parts[1].length in 1..minorDigits && minorDigits > 0) {
                    "${parts[0]}.${parts[1]}"
                } else {
                    token.replace(",", "")
                }
            }
            hasDot -> {
                val parts = token.split('.')
                when {
                    // "Rp 125.000", "EUR 1.234": a lone dot before three digits groups
                    // thousands unless the currency has three decimals ("KWD 1.234").
                    parts.size == 2 && parts[1].length == 3 && minorDigits != 3 ->
                        token.replace(".", "")
                    parts.size > 2 -> {
                        if (parts.drop(1).all { it.length == 3 }) token.replace(".", "")
                        else return null
                    }
                    else -> token
                }
            }
            else -> token
        }

        return try {
            BigDecimal(normalized)
                .setScale(minorDigits, RoundingMode.HALF_UP)
                .movePointRight(minorDigits)
                .longValueExact()
        } catch (_: Exception) {
            null
        }
    }

    private val EXPLICIT_CREDIT_REGEX = Regex(
        "\\b(?:refund(?:ed)?|reversal|reversed|cashback|salary|credited|credit\\s+of|received|deposited|inward\\s+clearing|added\\s+to|sent\\s+you|paid\\s+you|transferred\\s+you|transferred\\s+to\\s+your\\s+(?:a/c|ac|acct|account|bank\\s+account|wallet))\\b",
        RegexOption.IGNORE_CASE,
    )
    private val EXPLICIT_DEBIT_REGEX = Regex(
        "\\b(?:debited|spent|paid|withdrawn|cash\\s+withdrawal|charged|charge\\s+of|deducted|remitted|remittance|direct\\s+debit|standing\\s+order|payment\\s+of|paiement|transfer\\s+to|sent|purchase(?:d)?|fee|thank\\s+you\\s+for\\s+using\\s+your\\s+(?:[A-Za-z]+\\s+){0,4}?card|has\\s+been\\s+used|was\\s+used)\\b",
        RegexOption.IGNORE_CASE,
    )

    fun detectDirection(text: String): String {
        val creditMatch = EXPLICIT_CREDIT_REGEX.find(text)
        val debitMatch = EXPLICIT_DEBIT_REGEX.find(text)
        if (creditMatch != null && debitMatch == null) return "credit"
        if (debitMatch != null && creditMatch == null) return "debit"
        if (creditMatch != null && debitMatch != null) {
            val creditText = creditMatch.value.lowercase(java.util.Locale.ROOT)
            if (creditText.contains("refund") || creditText.contains("revers") || creditText.contains("you")) {
                return "credit"
            }
            return if (creditMatch.range.first <= debitMatch.range.first) "credit" else "debit"
        }
        return "unknown"
    }

    private fun cleanOldRecords(context: Context, now: Long) {
        recentNotifications.removeIf { now - it.timestamp > CLEANUP_WINDOW_MS }
    }

    private fun persistRecords(context: Context) {
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val array = JSONArray()
            for (record in recentNotifications) {
                val obj = JSONObject()
                obj.put("amt", record.normalizedAmount)
                obj.put("dir", record.direction)
                if (record.last4 != null) obj.put("l4", record.last4)
                obj.put("ts", record.timestamp)
                array.put(obj)
            }
            prefs.edit().putString(KEY_RECENT_NOTIFICATIONS, array.toString()).apply()
        } catch (error: Exception) {
            android.util.Log.w("1WalletCapture", "Failed to persist notification tracker: ${error.javaClass.simpleName}")
        }
    }
}
