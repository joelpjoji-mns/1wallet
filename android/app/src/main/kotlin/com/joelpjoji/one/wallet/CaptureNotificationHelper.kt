package com.joelpjoji.one.wallet

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationManagerCompat

object CaptureNotificationHelper {
    const val CHANNEL_ID = "one_wallet_capture"
    const val ACTION_DISMISS_CAPTURE = "com.joelpjoji.one.wallet.ACTION_DISMISS_CAPTURE"
    const val EXTRA_ENTRY_ID = "entry_id"
    const val EXTRA_CANDIDATE_ID = "candidate_id"
    const val EXTRA_OWNER = "owner"
    const val EXTRA_NOTIFICATION_ID = "notification_id"
    const val EXTRA_CANCEL_NOTIFICATION_ID = "cancel_notification_id"
    const val NATIVE_CANDIDATE_PREFIX = "cap_"
    const val DEVICE_APP_LOCK_PREF = "flutter.one_wallet.device.app_lock.enabled.v1"
    const val DEVICE_PRIVACY_PREF = "flutter.one_wallet.device.privacy_mode.v1"

    enum class CaptureAlertKind { TRANSACTION, BILL_STATEMENT }

    val DEFAULT_TRIGGER_WORDS = listOf(
        "debited", "credited", "spent", "paid", "received", "withdrawn",
        "deposited", "purchase", "purchased", "txn", "transaction", "payment",
        "transferred", "sent", "charge", "charged", "refunded", "refund",
        "deducted", "remitted", "emi", "autopay", "imps", "neft", "rtgs",
        "upi", "pos", "atm", "authorized", "authorised", "paiement", "salary",
        "cashback", "reversal", "reversed", "withdrawal", "fee",
    )

    val DEFAULT_IGNORE_WORDS = listOf(
        "otp", "one time password", "one-time password", "verification code",
        "login code", "do not share", "e-statement", "e-bill",
        "statement is ready", "bill ready", "statement ready", "bill is ready",
        "bill generated", "statement generated", "bill is generated",
        "statement is generated", "bill has been generated",
        "statement has been generated", "bill has generated",
        "statement has generated", "total amount due", "minimum amount due",
        "total due", "min due", "payment due", "bill due", "amount due",
        "will be debited", "will be deducted", "requested", "payment request",
        "collect request", "reminder", "due on", "is due", "overdue", "failed",
        "declined", "unsuccessful", "offer", "sale", "discount",
        "congratulations", "cashback offer", "reward points", "update kyc",
        "promo", "coupon", "voucher", "prize", "loan offer", "pre-approved",
        "apply now", "unsubscribe",
    )

    // Keep these token lists and patterns identical to `_amountCurrencyPrefix`,
    // `_amountCurrencySuffix` and `_amountPatterns` in
    // lib/src/capture/message_parser.dart. CaptureParityCorpusTest and
    // test/capture_parity_corpus_test.dart assert the same corpus on both sides.
    private const val AMOUNT_CURRENCY_PREFIX =
        "INR|\\bRs\\.?|₹|USD|\\$|GBP|£|AED|EUR|€|AUD|A\\$|CAD|C\\$|SGD|S\\$|CNY|JPY|¥|CHF|₣|KWD|BHD|OMR|TND|IQD|JOD|LYD|KRW|VND|CLP|ISK|SAR|QAR|TRY|SEK|NOK|DKK|PLN|HKD|NZD|₩|₺|zł|₱|฿|₦|৳|\\b(?:MYR|RM|IDR|Rp\\.?|ZAR|PHP|THB|NGN|KES|KSh\\.?|BDT|PKR|LKR|NPR|kr\\.?)"
    private const val AMOUNT_CURRENCY_SUFFIX =
        "INR|\\bRs\\.?|₹|USD|\\$|GBP|£|AED|EUR|€|AUD|A\\$|CAD|C\\$|SGD|S\\$|CNY|JPY|¥|CHF|₣|KWD|BHD|OMR|TND|IQD|JOD|LYD|KRW|VND|CLP|ISK|SAR|QAR|TRY|SEK|NOK|DKK|PLN|HKD|NZD|₩|₺|zł|₱|฿|₦|৳|(?:MYR|RM|IDR|Rp|ZAR|PHP|THB|NGN|KES|KSh|BDT|PKR|LKR|NPR|kr)\\b"
    private const val AMOUNT_NUMBER =
        "([0-9]{1,3}(?:\\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+(?:[.,][0-9]+)*)"
    private const val RAND_AMOUNT_PATTERN =
        "(?<![A-Za-z0-9])R\\s?([0-9]{1,3}(?:[ ,][0-9]{3})*\\.[0-9]{2})(?![0-9])"

    private val BALANCE_AND_LIMIT_CLAUSE_REGEX = Regex(
        "(?:avl\\.?\\s*bal(?:ance)?|available\\s+bal(?:ance)?|new\\s+bal(?:ance)?|curr(?:ent)?\\s+bal(?:ance)?|closing\\s+bal(?:ance)?|total\\s+bal(?:ance)?|bal(?:ance)?|available\\s+limit|credit\\s+limit|limit\\s+left)\\s*(?:is|:)?\\s*(?:$AMOUNT_CURRENCY_PREFIX)?\\s*[0-9]+(?:[.,][0-9]+|\\s[0-9]{3})*",
        RegexOption.IGNORE_CASE,
    )

    private val AMOUNT_PATTERNS = listOf(
        Regex(
            "(?:Amt|Amount|Sum|Value|$AMOUNT_CURRENCY_PREFIX)[:\\s]*$AMOUNT_NUMBER",
            RegexOption.IGNORE_CASE,
        ),
        Regex(
            "$AMOUNT_NUMBER\\s*(?:$AMOUNT_CURRENCY_SUFFIX)",
            RegexOption.IGNORE_CASE,
        ),
        // The gap may not run through an account/card reference or a masked
        // number, so "received in your account XX4455" has no amount.
        Regex(
            "(?:debited|credited|spent|paid|received|withdrawn|purchase(?:d)?|sent|charge of|Refund of|fee of|deducted|remitted|txn of|transfer of)(?:(?!\\b(?:a/c|ac|acct|account|card|ending)\\b)\\D){1,24}?(?<![xX*•.…])$AMOUNT_NUMBER",
            RegexOption.IGNORE_CASE,
        ),
        // South African rand with a bare "R" prefix; case-sensitive.
        Regex(RAND_AMOUNT_PATTERN),
    )

    // Keep these three lists identical to `_billStatementPhrases`,
    // `_billStatementMarkers` and `_billStatementContext` in
    // lib/src/capture/message_parser.dart (asserted by the corpus `billRows`).
    private val BILL_STATEMENT_PHRASES = listOf(
        "bill generated", "statement generated", "bill is generated", "statement is generated",
        "bill has been generated", "statement has been generated", "bill has generated",
        "statement has generated", "statement ready", "bill ready", "bill is ready",
        "statement is ready", "total amount due", "minimum amount due", "total due",
        "total amt due", "min amount due", "payment due date",
        "min due", "payment due", "bill due", "amount due", "e-statement", "e-bill",
        "statement balance",
    )
    private val BILL_STATEMENT_MARKERS = listOf("statement", "estatement", "ebill", "credit card bill")
    private val BILL_STATEMENT_CONTEXT = listOf("due", "ready", "generated")
    private val WHITESPACE_RUN = Regex("\\s+")

    private val DIAGNOSTICS_LOCK = Any()

    fun findBillStatementMatch(lowerText: String): String? {
        val text = lowerText.lowercase(java.util.Locale.ROOT).replace(WHITESPACE_RUN, " ")
        findMatchingWord(text, BILL_STATEMENT_PHRASES)?.let { return it }
        val marker = findMatchingWord(text, BILL_STATEMENT_MARKERS) ?: return null
        return if (findMatchingWord(text, BILL_STATEMENT_CONTEXT) != null) marker else null
    }

    fun appendDiagnostic(
        context: Context,
        source: String,
        stage: String,
        decision: String,
        reason: String? = null,
        rawText: String? = null,
        amount: String? = null,
        matchedTriggerWord: String? = null,
        matchedIgnoreWord: String? = null,
        notificationShown: Boolean = false,
        nativeAccepted: Boolean = false,
    ) {
        synchronized(DIAGNOSTICS_LOCK) {
            try {
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val owner = CaptureQueue.owner(context) ?: "unassigned"
                val key = "flutter.one_wallet_flutter.capture_diagnostics.$owner"
                val existingRaw = try { prefs.getString(key, "") ?: "" } catch (_: Exception) { "" }
                val existing = if (existingRaw.isNotEmpty()) {
                    try { org.json.JSONArray(existingRaw) } catch (_: Exception) { org.json.JSONArray() }
                } else {
                    org.json.JSONArray()
                }
                val payload = org.json.JSONObject()
                payload.put("id", "native-${java.util.UUID.randomUUID()}")
                payload.put(
                    "timestamp",
                    java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.US).apply {
                        timeZone = java.util.TimeZone.getTimeZone("UTC")
                    }.format(java.util.Date()),
                )
                payload.put("source", source)
                payload.put("stage", stage)
                payload.put("decision", decision)
                if (reason != null) payload.put("reason", reason)
                if (rawText != null) payload.put("rawText", rawText)
                if (amount != null) payload.put("nativeMatchedAmount", amount)
                if (matchedTriggerWord != null) payload.put("matchedTriggerWord", matchedTriggerWord)
                if (matchedIgnoreWord != null) payload.put("matchedIgnoreWord", matchedIgnoreWord)
                payload.put("notificationShown", notificationShown)
                payload.put("nativeAccepted", nativeAccepted)

                val next = org.json.JSONArray()
                next.put(payload.toString())
                val keep = kotlin.math.min(existing.length(), 149)
                for (i in 0 until keep) next.put(existing.get(i))
                prefs.edit().putString(key, next.toString()).commit()
            } catch (e: Exception) {
                android.util.Log.w("1WalletCapture", "Diagnostic write failed: ${e.javaClass.simpleName}")
            }
        }
    }

    // Same patterns, same order as `_last4Patterns` in message_parser.dart.
    private val LAST4_PATTERNS = listOf(
        Regex("(?:card|acct|account|a/c|ac|ending|ending in|ending with)[^\\d]*(\\d{3,6})\\b", RegexOption.IGNORE_CASE),
        Regex("(?:a/c\\s*no|ac\\s*no|account\\s*no|card\\s*no)[.\\s]*[xX*]*(\\d{3,6})\\b", RegexOption.IGNORE_CASE),
        Regex("(?:card|account|a/c)\\s*(?:no|number|num)?\\s*(?:ending|end)\\s*(?:in|with)?\\s*[^\\d]*(\\d{3,6})\\b", RegexOption.IGNORE_CASE),
        Regex("[xX*•]{2,12}(\\d{3,6})\\b"),
        Regex("[.…]{2,6}(\\d{3,6})\\b"),
        Regex("(?<![.,])\\b(\\d{3,4})\\s*(?:debited|credited)", RegexOption.IGNORE_CASE),
        Regex("(?:from|to|in|on|for)\\s+(?:a/c|ac|acct|account)\\s*[^\\d]*(\\d{3,6})\\b", RegexOption.IGNORE_CASE),
        Regex("(?:your|ur)\\s+[^\\d]*(\\d{3,4})\\s+(?:account|card|a/c)", RegexOption.IGNORE_CASE),
    )

    fun extractAmount(rawText: String): String? {
        val sanitized = BALANCE_AND_LIMIT_CLAUSE_REGEX.replace(rawText, " ")
        val fullHint = CaptureNotificationTracker.currencyHint(sanitized)
        for (pattern in AMOUNT_PATTERNS) {
            val match = pattern.find(sanitized) ?: continue
            val value = match.value.trim()
            val valueHint = CaptureNotificationTracker.currencyHint(value)
            val currencyHint = if (fullHint == "CNY" && valueHint == "JPY") {
                "CNY"
            } else {
                valueHint ?: fullHint
            }
            val candidate = if (currencyHint != null && valueHint != currencyHint) {
                "$currencyHint $value"
            } else {
                value
            }
            val normalized = CaptureNotificationTracker.normalizeAmount(candidate) ?: continue
            val minorDigits = CaptureNotificationTracker.minorUnitsForRaw(currencyHint ?: value)
            val scale = if (minorDigits == 0) 100L else Math.pow(10.0, minorDigits.toDouble()).toLong()
            if (normalized > 0L && normalized < 10_000_000L * scale) {
                return candidate
            }
        }
        return null
    }

    fun extractLast4(rawText: String): String? {
        for (pattern in LAST4_PATTERNS) {
            val match = pattern.find(rawText) ?: continue
            val digits = match.groupValues[1]
            return if (digits.length > 4) digits.takeLast(4) else digits
        }
        return null
    }

    /**
     * Mirrors Dart's `_findMatchingWord` in `lib/src/capture/message_parser.dart`
     * with Unicode word/phrase boundaries so native pre-filtering and in-app
     * parsing never disagree on trigger or ignore words.
     */
    fun findMatchingWord(lowerText: String, words: List<String>): String? {
        for (raw in words) {
            val word = raw.trim().lowercase(java.util.Locale.ROOT)
            if (word.isEmpty()) continue
            val matched = Regex("(^|[^\\p{L}\\p{N}])${Regex.escape(word)}(?=[^\\p{L}\\p{N}]|$)")
                .containsMatchIn(lowerText)
            if (matched) return raw
        }
        return null
    }

    // Keep identical to `_ignoreWordException` in lib/src/capture/message_parser.dart:
    // "point of sale" debits must not be dropped by the promo ignore word "sale".
    private val IGNORE_WORD_EXCEPTION = Regex(
        "(?<![\\p{L}\\p{N}])point[\\s-]+of[\\s-]+sale(?![\\p{L}\\p{N}])",
        RegexOption.IGNORE_CASE,
    )

    /** Mirrors Dart's `findMatchingIgnoreWord`; every receiver must use it. */
    fun findMatchingIgnoreWord(lowerText: String, ignoreWords: List<String>): String? =
        findMatchingWord(IGNORE_WORD_EXCEPTION.replace(lowerText, " "), ignoreWords)

    /** Escapes that only Java understands; Dart reads them as the plain letter. */
    private val JAVA_ONLY_ESCAPES = "QEAzZGhHRXaepP"
    private val ESCAPE = Regex("""\\(.)""")

    private fun dartCompatiblePattern(pattern: String): String =
        ESCAPE.replace(pattern) {
            val next = it.groupValues[1]
            if (next in JAVA_ONLY_ESCAPES) next else it.value
        }

    /**
     * Mirrors Dart's `smsBlockPatterns` check in `ledger_providers.dart`
     * (case-insensitive regex, skipping invalid regex patterns).
     */
    fun findMatchingBlockPattern(rawText: String, patterns: List<String>): String? {
        for (raw in patterns) {
            val pattern = raw.trim()
            if (pattern.isEmpty()) continue
            try {
                if (Regex(dartCompatiblePattern(pattern), RegexOption.IGNORE_CASE).containsMatchIn(rawText)) {
                    return raw
                }
            } catch (error: Exception) {
                // Match Dart: ignore invalid regex patterns
                android.util.Log.w("1Wallet", "Ignoring invalid capture block pattern: ${error.javaClass.simpleName}")
            }
        }
        return null
    }

    /**
     * Skips self-posted alerts, Android group summaries (emitted during message
     * bursts), and ongoing persistent notifications that are not new transactions.
     */
    fun shouldSkipStatusBarNotification(sbn: StatusBarNotification, ownPackage: String): Boolean {
        val pkg = sbn.packageName ?: return true
        if (pkg.equals(ownPackage, ignoreCase = true)) return true
        val flags = sbn.notification?.flags ?: 0
        if ((flags and Notification.FLAG_GROUP_SUMMARY) != 0) return true
        if ((flags and Notification.FLAG_ONGOING_EVENT) != 0) return true
        return false
    }

    /**
     * Capture alerts must not show the amount or card digits when the capture
     * settings ask for privacy, or when the device has app lock or privacy mode
     * on (the same prefs that mask widgets and set FLAG_SECURE).
     */
    fun shouldHideCaptureDetails(context: Context, settingsPrivacyMode: Boolean): Boolean {
        if (settingsPrivacyMode) return true
        return try {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            prefs.getBoolean(DEVICE_APP_LOCK_PREF, false) || prefs.getBoolean(DEVICE_PRIVACY_PREF, false)
        } catch (_: Exception) {
            true
        }
    }

    fun captureAlertContent(
        kind: CaptureAlertKind,
        amount: String?,
        last4: String?,
        hideDetails: Boolean,
    ): Pair<String, String> = when (kind) {
        CaptureAlertKind.BILL_STATEMENT -> Pair(
            if (hideDetails || amount == null) "Bill statement detected" else "Statement notice: $amount",
            if (!hideDetails && last4 != null) {
                "Card ••$last4 · Tap to view upcoming statement."
            } else {
                "Tap to review detected statement notice."
            },
        )
        CaptureAlertKind.TRANSACTION -> Pair(
            if (hideDetails || amount == null) "Transaction detected" else "Transaction detected: $amount",
            if (!hideDetails && last4 != null) {
                "Account ••$last4 · Tap to review and save."
            } else {
                "Tap to review and save."
            },
        )
    }

    /**
     * False when the user denied POST_NOTIFICATIONS, turned off the app's
     * notifications, or blocked the capture channel: 
otify() would then
     * drop the alert silently, so it must not be recorded as shown.
     */
    fun canPostCaptureNotifications(context: Context): Boolean {
        return try {
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val channel = manager.getNotificationChannel(CHANNEL_ID)
                if (channel != null && channel.importance == NotificationManager.IMPORTANCE_NONE) return false
            }
            true
        } catch (error: Exception) {
            android.util.Log.w("1WalletCapture", "Notification permission check failed: ")
            false
        }
    }

    /**
     * Shows a capture notification with:
     * - Body tap -> `/review`
     * - `Confirm` action -> directly opens `/add?captureCandidateId=<candidateId>`
     * - `Dismiss` action -> silently cancels & marks dismissed in app + queue
     */
    fun showCaptureNotification(
        context: Context,
        kind: CaptureAlertKind,
        amount: String?,
        last4: String?,
        privacyMode: Boolean,
        owner: String,
        entryId: String,
        candidateId: String,
    ): Boolean {
        return try {
            val (title, text) = captureAlertContent(
                kind,
                amount,
                last4,
                shouldHideCaptureDetails(context, privacyMode),
            )
            val notificationManager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Transaction Capture",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Notifications for detected bank transactions and statements"
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                }
                notificationManager.createNotificationChannel(channel)
            }

            if (!canPostCaptureNotifications(context)) return false

            val notificationId = CaptureQueue.notificationIdForEntry(context, entryId)
            val ts = System.currentTimeMillis()
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

            // Body tap opens the review queue.
            val reviewIntent = Intent(context, MainActivity::class.java).apply {
                putExtra("flutter_route", "/review")
                putExtra(EXTRA_CANCEL_NOTIFICATION_ID, notificationId)
                InternalRouteToken.attach(context, this)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = Uri.parse("onewallet://review?entry=${Uri.encode(entryId)}&ts=$ts")
            }
            val reviewPendingIntent = PendingIntent.getActivity(
                context,
                (notificationId * 3) and 0x7FFFFFFF,
                reviewIntent,
                flags,
            )

            // Confirm action opens Add Record directly for this capture candidate
            // (no BroadcastReceiver trampoline, compliant with Android 12+).
            val confirmRoute = "/add?captureCandidateId=${Uri.encode(candidateId)}"
            val confirmIntent = Intent(context, MainActivity::class.java).apply {
                putExtra("flutter_route", confirmRoute)
                putExtra(EXTRA_CANCEL_NOTIFICATION_ID, notificationId)
                InternalRouteToken.attach(context, this)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = Uri.parse("onewallet://app/add?captureCandidateId=${Uri.encode(candidateId)}&ts=$ts")
            }
            val confirmPendingIntent = PendingIntent.getActivity(
                context,
                (notificationId * 3 + 1) and 0x7FFFFFFF,
                confirmIntent,
                flags,
            )

            // Dismiss action silently removes the notification and marks it dismissed
            // in both the native queue and the app's review queue.
            val dismissIntent = Intent(context, CaptureNotificationActionReceiver::class.java).apply {
                action = ACTION_DISMISS_CAPTURE
                data = Uri.parse("onewallet://dismiss/${Uri.encode(entryId)}")
                putExtra(EXTRA_ENTRY_ID, entryId)
                putExtra(EXTRA_CANDIDATE_ID, candidateId)
                putExtra(EXTRA_OWNER, owner)
                putExtra(EXTRA_NOTIFICATION_ID, notificationId)
                `package` = context.packageName
            }
            val dismissPendingIntent = PendingIntent.getBroadcast(
                context,
                (notificationId * 3 + 2) and 0x7FFFFFFF,
                dismissIntent,
                flags,
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            NotificationReceiver.applyNotificationIcons(context, builder)
            builder.setContentTitle(title)
                .setContentText(text)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setAutoCancel(true)

            builder.setContentIntent(reviewPendingIntent)

            if (confirmPendingIntent != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    builder.addAction(
                        Notification.Action.Builder(
                            null as Icon?,
                            "Confirm",
                            confirmPendingIntent,
                        ).build()
                    )
                } else {
                    @Suppress("DEPRECATION")
                    builder.addAction(0, "Confirm", confirmPendingIntent)
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                builder.addAction(
                    Notification.Action.Builder(
                        null as Icon?,
                        "Dismiss",
                        dismissPendingIntent,
                    ).build()
                )
            } else {
                @Suppress("DEPRECATION")
                builder.addAction(0, "Dismiss", dismissPendingIntent)
            }

            notificationManager.notify(notificationId, builder.build())
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Cancels the alerts of native capture candidates (`cap_<entryId>`) the app
     * has already handled, so Confirm/Dismiss can't act on a stale capture.
     */
    fun cancelCaptureAlerts(context: Context, candidateIds: List<String>): Int {
        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        var cancelled = 0
        for (candidateId in candidateIds) {
            if (!candidateId.startsWith(NATIVE_CANDIDATE_PREFIX)) continue
            val entryId = candidateId.removePrefix(NATIVE_CANDIDATE_PREFIX)
            if (entryId.isEmpty()) continue
            notificationManager.cancel(
                CaptureQueue.existingNotificationIdForEntry(context, entryId)
                    ?: CaptureNotificationTracker.legacyNotificationIdForEntry(entryId),
            )
            cancelled++
        }
        return cancelled
    }
}
