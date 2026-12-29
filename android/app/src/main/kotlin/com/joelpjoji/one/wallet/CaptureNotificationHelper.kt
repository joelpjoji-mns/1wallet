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

object CaptureNotificationHelper {
    const val CHANNEL_ID = "one_wallet_capture"
    const val ACTION_DISMISS_CAPTURE = "com.joelpjoji.one.wallet.ACTION_DISMISS_CAPTURE"
    const val EXTRA_ENTRY_ID = "entry_id"
    const val EXTRA_CANDIDATE_ID = "candidate_id"
    const val EXTRA_OWNER = "owner"
    const val EXTRA_NOTIFICATION_ID = "notification_id"
    const val EXTRA_CANCEL_NOTIFICATION_ID = "cancel_notification_id"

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

    private val BALANCE_AND_LIMIT_CLAUSE_REGEX = Regex(
        "(?:avl\\.?\\s*bal(?:ance)?|available\\s+bal(?:ance)?|new\\s+bal(?:ance)?|curr(?:ent)?\\s+bal(?:ance)?|closing\\s+bal(?:ance)?|total\\s+bal(?:ance)?|bal(?:ance)?|available\\s+limit|credit\\s+limit|limit\\s+left)\\s*(?:is|:)?\\s*(?:INR|\\bRs\\.?|₹|USD|\\\$|GBP|£|AED|EUR|€|AUD|A\\\$|CAD|C\\\$|SGD|S\\\$|JPY|¥|CHF|₣|CNY)?\\s*[0-9]+(?:[.,][0-9]+|\\s[0-9]{3})*",
        RegexOption.IGNORE_CASE,
    )

    private val AMOUNT_PATTERNS = listOf(
        Regex(
            "(?:Amt|Amount|Sum|Value|INR|\\bRs\\.?|₹|USD|\\\$|GBP|£|AED|EUR|€|AUD|A\\\$|CAD|C\\\$|SGD|S\\\$|JPY|¥|CHF|₣|CNY)[:\\s]*([0-9]{1,3}(?:\\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+(?:[.,][0-9]+)*)",
            RegexOption.IGNORE_CASE,
        ),
        Regex(
            "([0-9]{1,3}(?:\\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+(?:[.,][0-9]+)*)\\s*(?:INR|\\bRs\\.?|₹|USD|\\\$|GBP|£|AED|EUR|€|AUD|A\\\$|CAD|C\\\$|SGD|S\\\$|JPY|¥|CHF|₣|CNY)",
            RegexOption.IGNORE_CASE,
        ),
        Regex(
            "(?:debited|credited|spent|paid|received|withdrawn|purchase(?:d)?|sent|charge of|Refund of|fee of|deducted|remitted|txn of|transfer of)\\D+([0-9]{1,3}(?:\\s[0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+(?:[.,][0-9]+)*)",
            RegexOption.IGNORE_CASE,
        ),
    )

    private val LAST4_PATTERNS = listOf(
        Regex("(?:card|acct|account|a/c|ac|ending|ending in|ending with)[^\\d]*(\\d{3,6})\\b", RegexOption.IGNORE_CASE),
        Regex("[xX*•]{2,12}(\\d{3,6})\\b"),
        Regex("[.…]{2,6}(\\d{3,6})\\b"),
        Regex("\\b(\\d{3,4})\\s*(?:debited|credited)", RegexOption.IGNORE_CASE),
    )

    fun extractAmount(rawText: String): String? {
        val sanitized = BALANCE_AND_LIMIT_CLAUSE_REGEX.replace(rawText, " ")
        for (pattern in AMOUNT_PATTERNS) {
            val match = pattern.find(sanitized) ?: continue
            val value = match.value.trim()
            val normalized = CaptureNotificationTracker.normalizeAmount(value) ?: continue
            val minorDigits = CaptureNotificationTracker.minorUnitsForRaw(value)
            val scale = if (minorDigits == 0) 100L else Math.pow(10.0, minorDigits.toDouble()).toLong()
            if (normalized > 0L && normalized < 10_000_000L * scale) {
                return value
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

    /**
     * Mirrors Dart's `smsBlockPatterns` check in `ledger_providers.dart`
     * (case-insensitive regex, skipping invalid regex patterns).
     */
    fun findMatchingBlockPattern(rawText: String, patterns: List<String>): String? {
        for (raw in patterns) {
            val pattern = raw.trim()
            if (pattern.isEmpty()) continue
            try {
                if (Regex(pattern, RegexOption.IGNORE_CASE).containsMatchIn(rawText)) {
                    return raw
                }
            } catch (_: Exception) {
                // Match Dart: ignore invalid regex patterns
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
     * Shows a capture notification with:
     * - Body tap -> `/review`
     * - `Confirm` action -> directly opens `/add?captureCandidateId=<candidateId>`
     * - `Dismiss` action -> silently cancels & marks dismissed in app + queue
     */
    fun showCaptureNotification(
        context: Context,
        title: String,
        text: String,
        amount: String?,
        last4: String?,
        owner: String,
        entryId: String,
        candidateId: String,
    ): Boolean {
        return try {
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

            val notificationId = CaptureNotificationTracker.notificationIdForEntry(entryId)
            val ts = System.currentTimeMillis()
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

            // Body tap opens the review queue.
            val reviewIntent = Intent(context, MainActivity::class.java).apply {
                putExtra("flutter_route", "/review")
                putExtra(EXTRA_CANCEL_NOTIFICATION_ID, notificationId)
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
}
