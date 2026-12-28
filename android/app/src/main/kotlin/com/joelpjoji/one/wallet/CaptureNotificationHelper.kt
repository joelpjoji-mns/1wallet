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

    /**
     * Mirrors Dart's `_findMatchingWord` in `lib/src/capture/message_parser.dart`
     * exactly so native pre-filtering and in-app parsing never disagree on
     * trigger or ignore words.
     */
    fun findMatchingWord(lowerText: String, words: List<String>): String? {
        for (raw in words) {
            val word = raw.trim().lowercase()
            if (word.isEmpty()) continue
            val matched = when {
                word.contains(" ") -> lowerText.contains(word)
                word.length <= 3 -> Regex("(^|\\W)${Regex.escape(word)}($|\\W)")
                    .containsMatchIn(lowerText)
                else -> lowerText.contains(word)
            }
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

            val notificationId = CaptureNotificationTracker.getNotificationId(amount, last4)
            val ts = System.currentTimeMillis()
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

            // Body tap opens the review queue.
            val reviewIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                putExtra("flutter_route", "/review")
                putExtra(EXTRA_CANCEL_NOTIFICATION_ID, notificationId)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = Uri.parse("onewallet://review?ts=$ts")
            }
            val reviewPendingIntent = reviewIntent?.let {
                PendingIntent.getActivity(
                    context,
                    (notificationId * 3) and 0x7FFFFFFF,
                    it,
                    flags,
                )
            }

            // Confirm action opens Add Record directly for this capture candidate
            // (no BroadcastReceiver trampoline, compliant with Android 12+).
            val confirmRoute = "/add?captureCandidateId=$candidateId"
            val confirmIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                putExtra("flutter_route", confirmRoute)
                putExtra(EXTRA_CANCEL_NOTIFICATION_ID, notificationId)
                addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = Uri.parse("onewallet://app/add?captureCandidateId=${Uri.encode(candidateId)}&ts=$ts")
            }
            val confirmPendingIntent = confirmIntent?.let {
                PendingIntent.getActivity(
                    context,
                    (notificationId * 3 + 1) and 0x7FFFFFFF,
                    it,
                    flags,
                )
            }

            // Dismiss action silently removes the notification and marks it dismissed
            // in both the native queue and the app's review queue.
            val dismissIntent = Intent(context, CaptureNotificationActionReceiver::class.java).apply {
                action = ACTION_DISMISS_CAPTURE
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

            if (reviewPendingIntent != null) {
                builder.setContentIntent(reviewPendingIntent)
            }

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
