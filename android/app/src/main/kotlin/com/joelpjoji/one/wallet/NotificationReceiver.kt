package com.joelpjoji.one.wallet

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.content.Context
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.os.Build

class NotificationReceiver : NotificationListenerService() {
    companion object {
        @Volatile
        var instance: NotificationReceiver? = null

        private val DEFAULT_PACKAGES = listOf(
            "com.chase.sig.android",
            "com.revolut.revolut",
            "com.google.android.apps.nbu.paisa.user",
            "com.google.android.apps.walletnfcrel",
            "com.venmo",
            "com.paypal.android.p2pmobile",
            "co.uk.getmondo",
            "com.monzo.android",
            "com.starlingbank.android",
            "com.transferwise.android",
            "com.capitalone.mobile",
            "com.amex.android.amexmobile",
            "org.westpac.bank",
            "com.commbank.netbank",
            "net.bnz.boost",
            "com.phonepe.app",
            "net.one97.paytm",
            "com.google.android.gm",
            "com.microsoft.office.outlook",
            "com.samsung.android.email.provider",
            "com.yahoo.mobile.client.android.mail"
        )

        // (Dead stale DEFAULT_TRIGGERS / DEFAULT_IGNORES removed; see CaptureNotificationHelper.)

        fun getSmallNotificationIcon(context: Context): Int {
            return context.resources.getIdentifier("ic_notification", "drawable", context.packageName)
                .takeIf { it != 0 }
                ?: context.resources.getIdentifier("ic_launcher_foreground", "drawable", context.packageName)
                .takeIf { it != 0 }
                ?: context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName)
                .takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
        }

        @Volatile
        private var cachedLargeIcon: android.graphics.Bitmap? = null

        fun applyNotificationIcons(context: Context, builder: Notification.Builder) {
            builder.setSmallIcon(getSmallNotificationIcon(context))
            try {
                var bitmap = cachedLargeIcon
                if (bitmap == null || bitmap.isRecycled) {
                    val largeIconId = context.resources.getIdentifier("ic_notification_large", "drawable", context.packageName)
                        .takeIf { it != 0 }
                        ?: context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName)
                    if (largeIconId != 0) {
                        var decoded = android.graphics.BitmapFactory.decodeResource(context.resources, largeIconId)
                        if (decoded == null) {
                            val drawable = androidx.core.content.ContextCompat.getDrawable(context, largeIconId)
                            if (drawable != null) {
                                val bmp = android.graphics.Bitmap.createBitmap(192, 192, android.graphics.Bitmap.Config.ARGB_8888)
                                val canvas = android.graphics.Canvas(bmp)
                                drawable.setBounds(0, 0, canvas.width, canvas.height)
                                drawable.draw(canvas)
                                decoded = bmp
                            }
                        }
                        if (decoded != null) {
                            bitmap = if (decoded.width > 192 || decoded.height > 192) {
                                val scaled = android.graphics.Bitmap.createScaledBitmap(decoded, 192, 192, true)
                                if (scaled !== decoded) decoded.recycle()
                                scaled
                            } else {
                                decoded
                            }
                            cachedLargeIcon = bitmap
                        }
                    }
                }
                if (bitmap != null && !bitmap.isRecycled) {
                    builder.setLargeIcon(bitmap)
                }
            } catch (_: Throwable) {}
        }

        // Legacy native update polling has been retired: Play Store builds use
        // Google Play In-App Updates (`PlayStoreUpdateService`), and polling the
        // old `appUpdates/android/channels/stable` channel (versionCode 210xxxx)
        // triggered bogus "Update Available" top notifications on Play installs.
        fun startBackgroundWorker(context: Context) {
            // Intentional no-op.
        }

        // Keep the shipped raw-code/shared-preference contract covered: older
        // installed clients rely on this native path before their Dart check.
        internal fun processAppUpdateFields(context: Context, fields: org.json.JSONObject) {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val latestCode = fields.optJSONObject("latestVersionCode")?.optString("integerValue")?.toIntOrNull()
                ?: fields.optJSONObject("latestVersionCode")?.optInt("integerValue") ?: 0
            val latestName = fields.optJSONObject("latestVersionName")?.optString("stringValue") ?: "New version"
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            val currentCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode.toInt()
            } else {
                @Suppress("DEPRECATION")
                info.versionCode
            }
            val lastNotified = try {
                prefs.getLong("flutter.lastNotifiedVersionCode.stable", 0L).toInt()
            } catch (_: ClassCastException) {
                prefs.getInt("flutter.lastNotifiedVersionCode.stable", 0)
            }
            if (latestCode > currentCode && latestCode > lastNotified) {
                showAppUpdateNotification(context, latestName)
                val updateJson = org.json.JSONObject().apply {
                    put("id", "stable-$latestCode")
                    put("platform", "android")
                    put("channel", "stable")
                    put("status", "published")
                    put("versionName", latestName)
                    put("versionCode", latestCode)
                    put("runtimeVersion", "2.1.0")
                    put("releaseType", "full")
                    put("requirement", "optional")
                    put("mandatory", false)
                    put("minimumSupportedVersionCode", 200000)
                    put("publishedAt", java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.US).apply {
                        timeZone = java.util.TimeZone.getTimeZone("UTC")
                    }.format(java.util.Date()))
                    put("changelog", org.json.JSONObject().apply {
                        put("newFeatures", org.json.JSONArray().put("New update $latestName is ready to install."))
                        put("bugFixes", org.json.JSONArray())
                        put("notes", org.json.JSONArray())
                    })
                }
                prefs.edit()
                    .putLong("flutter.lastNotifiedVersionCode.stable", latestCode.toLong())
                    .putString("flutter.cached_latest_release_json", updateJson.toString())
                    .apply()
            }
        }

        fun showAppUpdateNotification(context: Context, versionName: String) {
            try {
                val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val channelId = "app_updates"
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val channel = NotificationChannel(
                        channelId,
                        "App Updates",
                        NotificationManager.IMPORTANCE_HIGH
                    ).apply {
                        description = "Notifications for new app versions"
                        lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    }
                    notificationManager.createNotificationChannel(channel)
                }

                val launchIntent = android.content.Intent(context, MainActivity::class.java).apply {
                    putExtra("flutter_route", "/settings")
                    addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    data = android.net.Uri.parse("onewallet://app/settings?ts=${System.currentTimeMillis()}")
                }
                val reqCode = 99999
                val pendingIntent = PendingIntent.getActivity(
                    context,
                    reqCode,
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )

                val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Notification.Builder(context, channelId)
                } else {
                    Notification.Builder(context)
                }

                applyNotificationIcons(context, builder)
                builder.setContentTitle("Update Available")
                    .setContentText("Version $versionName is ready to install")
                    .setContentIntent(pendingIntent)
                    .setVisibility(Notification.VISIBILITY_PRIVATE)
                    .setAutoCancel(true)

                notificationManager.notify(99999, builder.build())
            } catch (_: Exception) {
            }
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        if (instance == this) {
            instance = null
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        if (instance == this) {
            instance = null
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if (CaptureNotificationHelper.shouldSkipStatusBarNotification(sbn, applicationContext.packageName)) {
            return
        }
        CaptureQueue.executor.execute {
            try { captureNotification(sbn) }
            catch (error: Exception) { android.util.Log.e("1WalletCapture", "Notification capture failed", error) }
        }
    }

    private fun captureNotification(sbn: StatusBarNotification?) {
        if (sbn == null) return

        val context = applicationContext
        val captureConfiguration = CaptureQueue.configuration(context) ?: return
        val captureOwner = captureConfiguration.owner

        // 1. Check if notification capture is enabled (defaults to true)
        val captureEnabled = captureConfiguration.settings.optBoolean("notificationCaptureEnabled", false)
        if (!captureEnabled) return

        // 2. Check if the package is in the target whitelist and skip group
        //    summaries / ongoing / self-posted notifications.
        val packageName = sbn.packageName ?: return
        if (CaptureNotificationHelper.shouldSkipStatusBarNotification(sbn, context.packageName)) {
            return
        }
        val targetPackages = CaptureQueue.words(captureConfiguration.settings, "notificationTargetPackages", DEFAULT_PACKAGES)
        if (!targetPackages.contains(packageName.lowercase(java.util.Locale.ROOT))) {
            return
        }

        // 3. Extract title, body/text, and app display name
        val appName = try {
            val appInfo = context.packageManager.getApplicationInfo(packageName, 0)
            context.packageManager.getApplicationLabel(appInfo).toString().trim()
        } catch (_: Exception) {
            ""
        }
        val extras = sbn.notification.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim() ?: ""
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim() ?: ""
        val textLines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            ?.mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
            ?.joinToString(" ")
            ?: ""

        // Deduplicate text and bigText if they overlap, and include InboxStyle lines when present
        val primaryBody = when {
            bigText.isNotBlank() && text.isNotBlank() && bigText.contains(text) -> bigText
            text.isNotBlank() && bigText.isNotBlank() && text.contains(bigText) -> text
            bigText.isNotBlank() && text.isNotBlank() -> "$text $bigText"
            bigText.isNotBlank() -> bigText
            else -> text
        }.trim()
        val contentBody = when {
            textLines.isNotBlank() && primaryBody.isNotBlank() && !primaryBody.contains(textLines) -> "$primaryBody $textLines"
            textLines.isNotBlank() && primaryBody.isBlank() -> textLines
            else -> primaryBody
        }.trim()

        val combinedText = if (title.isNotBlank()) {
            if (contentBody.isNotBlank()) "$title: $contentBody" else title
        } else {
            contentBody
        }.trim()

        if (combinedText.isEmpty()) return

        val sbnKey = "${sbn.packageName}:${sbn.user?.hashCode() ?: 0}:${sbn.id}:${sbn.tag ?: ""}"
        if (CaptureNotificationTracker.isDuplicateStatusBarNotification(sbnKey, combinedText)) {
            return
        }

        val triggers = CaptureQueue.words(captureConfiguration.settings, "notificationTriggerWords", CaptureNotificationHelper.DEFAULT_TRIGGER_WORDS)
        val ignores = CaptureQueue.words(captureConfiguration.settings, "notificationIgnoreWords", CaptureNotificationHelper.DEFAULT_IGNORE_WORDS)
        val lowerText = combinedText.lowercase(java.util.Locale.ROOT)

        val privacyMode = captureConfiguration.settings.optBoolean("privacyModeEnabled", false)
        val blockPatterns = CaptureQueue.words(captureConfiguration.settings, "smsBlockPatterns", emptyList(), lowercase = false)
        val matchedBlockPattern = CaptureNotificationHelper.findMatchingBlockPattern(combinedText, blockPatterns)
        if (matchedBlockPattern != null) {
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = "ignored",
                reason = "matched block pattern",
                rawText = null,
                matchedIgnoreWord = matchedBlockPattern
            )
            return
        }

        val builtInBillIgnores = listOf(
            "bill generated", "statement generated", "bill is generated", "statement is generated",
            "bill has been generated", "statement has been generated", "bill has generated",
            "statement has generated", "statement ready", "bill ready", "bill is ready",
            "statement is ready", "total amount due", "minimum amount due", "total due",
            "min due", "payment due", "bill due", "amount due", "e-statement", "e-bill"
        )
        val matchedBillNotice = CaptureNotificationHelper.findMatchingWord(lowerText, builtInBillIgnores)
        if (matchedBillNotice != null) {
            val amount = CaptureNotificationHelper.extractAmount(combinedText)
            val last4 = CaptureNotificationHelper.extractLast4(combinedText)
            val shouldNotify = amount != null &&
                CaptureNotificationTracker.canShowNotification(context, amount, combinedText, last4)
            val entryId = spoolMessage(
                context,
                title.ifEmpty { "Statement Notice" },
                combinedText,
                amount,
                matchedBillNotice,
                isBillStatement = true,
                expectedOwner = captureOwner,
                expectedRevision = captureConfiguration.revision,
                notificationShown = shouldNotify,
                postTime = sbn.postTime,
                packageName = packageName,
                appName = appName
            )
            val notificationShown = if (entryId != null && shouldNotify) {
                val shown = showBillStatementNotification(
                    context, amount, last4, privacyMode,
                    owner = captureOwner, entryId = entryId, candidateId = "cap_$entryId",
                )
                if (shown) CaptureNotificationTracker.recordNotification(context, amount, combinedText, last4)
                shown
            } else false
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = "bill-statement-notice",
                reason = "detected card bill/statement notice and spooled for card account update",
                rawText = null,
                amount = amount,
                matchedIgnoreWord = matchedBillNotice,
                notificationShown = notificationShown,
                nativeAccepted = entryId != null
            )
            return
        }

        val amount = CaptureNotificationHelper.extractAmount(combinedText)
        val matchedTrigger = CaptureNotificationHelper.findMatchingWord(lowerText, triggers)
        val matchedIgnore = CaptureNotificationHelper.findMatchingWord(lowerText, ignores)

        // 4. Accept only real transactions (same rules as SMS)
        val accept = amount != null && matchedTrigger != null && matchedIgnore == null

        if (accept) {
            val last4 = CaptureNotificationHelper.extractLast4(combinedText)
            val shouldNotify = CaptureNotificationTracker.canShowNotification(context, amount, combinedText, last4)
            val entryId = spoolMessage(
                context, title.ifEmpty { "Notification" }, combinedText, amount, matchedTrigger,
                expectedOwner = captureOwner, expectedRevision = captureConfiguration.revision,
                notificationShown = shouldNotify,
                postTime = sbn.postTime,
                packageName = packageName,
                appName = appName
            )
            val notificationShown = if (entryId != null && shouldNotify) {
                val shown = showNotification(
                    context, amount, last4, privacyMode,
                    owner = captureOwner, entryId = entryId, candidateId = "cap_$entryId",
                )
                if (shown) CaptureNotificationTracker.recordNotification(context, amount, combinedText, last4)
                shown
            } else false
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = if (entryId != null) "accepted" else "error",
                reason = if (entryId != null) (if (shouldNotify) "spooled before notification" else "suppressed duplicate notification") else "spool failed",
                rawText = if (privacyMode) null else combinedText,
                amount = amount,
                matchedTriggerWord = matchedTrigger,
                notificationShown = notificationShown,
                nativeAccepted = entryId != null
            )
        } else if (amount != null || matchedTrigger != null || matchedIgnore != null) {
            // Never persist rawText for ignored notifications so OTPs and private messages
            // are not written to plaintext SharedPreferences diagnostics.
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = "ignored",
                reason = nativeIgnoreReason(amount, matchedTrigger, matchedIgnore),
                rawText = null,
                amount = if (matchedIgnore != null) null else amount,
                matchedTriggerWord = matchedTrigger,
                matchedIgnoreWord = matchedIgnore
            )
        }
    }

    private fun spoolMessage(
        context: Context, sender: String, body: String, amount: String?,
        matchedTrigger: String?, isBillStatement: Boolean = false, expectedOwner: String, expectedRevision: Long,
        notificationShown: Boolean = true, postTime: Long = 0,
        packageName: String = "", appName: String = ""
    ): String? {
        val payload = org.json.JSONObject()
        payload.put("sender", sender)
        payload.put("body", body)
        payload.put("nativeSource", "notification")
        payload.put("nativeAccepted", true)
        payload.put("notificationShown", notificationShown)
        if (packageName.isNotBlank()) payload.put("packageName", packageName)
        if (appName.isNotBlank()) payload.put("appName", appName)
        val isoTimestamp = if (postTime > 0) {
            java.time.Instant.ofEpochMilli(postTime).toString()
        } else {
            java.time.Instant.now().toString()
        }
        payload.put("timestamp", isoTimestamp)
        if (isBillStatement) payload.put("isBillStatement", true)
        if (amount != null) payload.put("nativeMatchedAmount", amount)
        if (matchedTrigger != null) payload.put("nativeMatchedTriggerWord", matchedTrigger)
        return CaptureQueue.appendReturningId(context, "notification", payload, expectedOwner, expectedRevision)
    }

    private fun showBillStatementNotification(
        context: Context,
        amount: String?,
        last4: String?,
        privacyMode: Boolean = false,
        owner: String,
        entryId: String,
        candidateId: String,
    ): Boolean {
        val title = if (privacyMode || amount == null) "Bill statement detected" else "Statement notice: $amount"
        val text = if (!privacyMode && last4 != null) {
            "Card ••$last4 · Tap to view upcoming statement."
        } else {
            "Tap to review detected statement notice."
        }
        return CaptureNotificationHelper.showCaptureNotification(
            context = context,
            title = title,
            text = text,
            amount = amount,
            last4 = last4,
            owner = owner,
            entryId = entryId,
            candidateId = candidateId,
        )
    }

    private fun showNotification(
        context: Context,
        amount: String?,
        last4: String?,
        privacyMode: Boolean = false,
        owner: String,
        entryId: String,
        candidateId: String,
    ): Boolean {
        val title = if (privacyMode || amount == null) "Transaction detected" else "Transaction detected: $amount"
        val text = if (!privacyMode && last4 != null) {
            "Account ••$last4 · Tap to review and save."
        } else {
            "Tap to review and save."
        }
        return CaptureNotificationHelper.showCaptureNotification(
            context = context,
            title = title,
            text = text,
            amount = amount,
            last4 = last4,
            owner = owner,
            entryId = entryId,
            candidateId = candidateId,
        )
    }

    private fun nativeIgnoreReason(amount: String?, matchedTrigger: String?, matchedIgnore: String?): String {
        if (matchedIgnore != null) return "matched ignore word"
        if (amount == null) return "missing amount"
        if (matchedTrigger == null) return "missing trigger word"
        return "ignored"
    }

    private fun appendDiagnostic(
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
        nativeAccepted: Boolean = false
    ) {
        try {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val owner = CaptureQueue.owner(context) ?: "unassigned"
            val key = "flutter.one_wallet_flutter.capture_diagnostics.$owner"
            val existingRaw = try { prefs.getString(key, "") ?: "" } catch (e: Exception) { "" }
            val existing = if (existingRaw.isNotEmpty()) {
                try { org.json.JSONArray(existingRaw) } catch (e: Exception) { org.json.JSONArray() }
            } else {
                org.json.JSONArray()
            }
            val payload = org.json.JSONObject()
            payload.put("id", "native-${java.util.UUID.randomUUID()}")
            payload.put("timestamp", java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.US).apply {
                timeZone = java.util.TimeZone.getTimeZone("UTC")
            }.format(java.util.Date()))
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
            prefs.edit().putString(key, next.toString()).apply()
        } catch (_: Exception) {
        }
    }
}
