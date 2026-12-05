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

        @Volatile
        private var isBackgroundWorkerRunning = false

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

        private val DEFAULT_TRIGGERS = listOf(
            "debited", "credited", "spent", "paid", "received", "withdrawn",
            "deposited", "sent", "charged", "transferred", "refund"
        )

        private val DEFAULT_IGNORES = listOf(
            "otp", "code", "requested", "failed", "declined", "pending",
            "due", "statement", "bill", "reminder"
        )

        fun getSmallNotificationIcon(context: Context): Int {
            return context.resources.getIdentifier("ic_notification", "drawable", context.packageName)
                .takeIf { it != 0 }
                ?: context.resources.getIdentifier("ic_launcher_foreground", "drawable", context.packageName)
                .takeIf { it != 0 }
                ?: context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName)
                .takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
        }

        fun applyNotificationIcons(context: Context, builder: Notification.Builder) {
            builder.setSmallIcon(getSmallNotificationIcon(context))
            val largeIconId = context.resources.getIdentifier("ic_launcher", "mipmap", context.packageName)
            if (largeIconId != 0) {
                try {
                    val bitmap = android.graphics.BitmapFactory.decodeResource(context.resources, largeIconId)
                    if (bitmap != null) {
                        builder.setLargeIcon(bitmap)
                    }
                } catch (_: Exception) {}
            }
        }

        fun startBackgroundWorker(context: Context) {
            if (isBackgroundWorkerRunning) return
            synchronized(this) {
                if (isBackgroundWorkerRunning) return
                isBackgroundWorkerRunning = true
                val appContext = context.applicationContext
                val thread = Thread {
                    while (true) {
                        try {
                            checkAppUpdates(appContext)
                        } catch (_: Exception) {
                        }
                        try {
                            // Very light background thread: checks update channel every 15 minutes
                            Thread.sleep(15 * 60 * 1000L)
                        } catch (_: InterruptedException) {
                            break
                        }
                    }
                }
                thread.isDaemon = true
                thread.name = "1wallet-light-bg-thread"
                thread.start()
            }
        }

        private fun checkAppUpdates(context: Context) {
            try {
                val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val projectId = prefs.getString("flutter.firebase_project_id", "wallet-1a5af")?.takeIf { it.isNotBlank() } ?: "wallet-1a5af"
                val apiKey = prefs.getString("flutter.firebase_api_key", "") ?: ""
                val queryParam = if (apiKey.isNotBlank()) "?key=$apiKey" else ""
                val url = java.net.URL("https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents/appUpdates/android/channels/stable$queryParam")
                val conn = (url.openConnection() as java.net.HttpURLConnection).apply {
                    connectTimeout = 8000
                    readTimeout = 8000
                    requestMethod = "GET"
                }
                if (conn.responseCode == 200) {
                    val body = conn.inputStream.bufferedReader().use { it.readText() }
                    val json = org.json.JSONObject(body)
                    val fields = json.optJSONObject("fields") ?: return
                    processAppUpdateFields(context, fields)
                }
            } catch (_: Exception) {
            }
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
                    }
                    notificationManager.createNotificationChannel(channel)
                }

                val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                    putExtra("flutter_route", "/settings")
                    addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    data = android.net.Uri.parse("onewallet://app/settings?ts=${System.currentTimeMillis()}")
                }
                val reqCode = (System.currentTimeMillis() % 100000).toInt() + 5000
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
                    .setAutoCancel(true)

                notificationManager.notify(99999, builder.build())
            } catch (_: Exception) {
            }
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        startBackgroundWorker(this)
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

        // 2. Check if the package is in the target whitelist
        val packageName = sbn.packageName ?: return
        val targetPackages = CaptureQueue.words(captureConfiguration.settings, "notificationTargetPackages", DEFAULT_PACKAGES)
        if (!targetPackages.contains(packageName.lowercase())) {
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

        // Deduplicate text and bigText if they overlap, and preserve full message cleanly
        val contentBody = when {
            bigText.isNotBlank() && text.isNotBlank() && bigText.contains(text) -> bigText
            text.isNotBlank() && bigText.isNotBlank() && text.contains(bigText) -> text
            bigText.isNotBlank() && text.isNotBlank() -> "$text $bigText"
            bigText.isNotBlank() -> bigText
            else -> text
        }.trim()

        val combinedText = if (title.isNotBlank()) {
            if (contentBody.isNotBlank()) "$title: $contentBody" else title
        } else {
            contentBody
        }.trim()

        if (combinedText.isEmpty()) return

        val sbnKey = "${sbn.packageName}:${sbn.id}:${sbn.tag ?: ""}"
        if (CaptureNotificationTracker.isDuplicateStatusBarNotification(sbnKey, combinedText)) {
            return
        }

        val triggers = CaptureQueue.words(captureConfiguration.settings, "notificationTriggerWords", DEFAULT_TRIGGERS)
        val ignores = CaptureQueue.words(captureConfiguration.settings, "notificationIgnoreWords", DEFAULT_IGNORES)
        val lowerText = combinedText.lowercase()

        val builtInBillIgnores = listOf(
            "bill generated", "statement generated", "bill is generated", "statement is generated",
            "bill has been generated", "statement has been generated", "bill has generated",
            "statement has generated", "statement ready", "bill ready", "bill is ready",
            "statement is ready", "total amount due", "minimum amount due", "total due",
            "min due", "payment due", "bill due", "amount due", "e-statement", "e-bill"
        )
        val matchedBillNotice = findMatchingWord(lowerText, builtInBillIgnores)
        if (matchedBillNotice != null) {
            val amount = extractAmount(combinedText)
            val spooled = spoolMessage(
                context,
                title.ifEmpty { "Statement Notice" },
                combinedText,
                amount,
                matchedBillNotice,
                isBillStatement = true,
                expectedOwner = captureOwner,
                expectedRevision = captureConfiguration.revision,
                postTime = sbn.postTime,
                packageName = packageName,
                appName = appName
            )
            val notificationShown = showBillStatementNotification(context, amount, extractLast4(combinedText))
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = "bill-statement-notice",
                reason = "detected card bill/statement notice and spooled for card account update",
                rawText = combinedText,
                amount = amount,
                matchedIgnoreWord = matchedBillNotice,
                notificationShown = notificationShown,
                nativeAccepted = spooled
            )
            return
        }

        val amount = extractAmount(combinedText)
        val matchedTrigger = findMatchingWord(lowerText, triggers)
        val matchedIgnore = findMatchingWord(lowerText, ignores)

        // 4. Accept only real transactions (same rules as SMS)
        val accept = amount != null && matchedTrigger != null && matchedIgnore == null

        if (accept) {
            val last4 = extractLast4(combinedText)
            val shouldNotify = CaptureNotificationTracker.shouldShowNotification(context, amount, combinedText, last4)
            val spooled = spoolMessage(
                context, title.ifEmpty { "Notification" }, combinedText, amount, matchedTrigger,
                expectedOwner = captureOwner, expectedRevision = captureConfiguration.revision,
                notificationShown = shouldNotify,
                postTime = sbn.postTime,
                packageName = packageName,
                appName = appName
            )
            val notificationShown = if (spooled && shouldNotify) showNotification(context, amount, last4) else false
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = if (spooled) "accepted" else "error",
                reason = if (spooled) (if (shouldNotify) "spooled before notification" else "suppressed duplicate notification") else "spool failed",
                rawText = combinedText,
                amount = amount,
                matchedTriggerWord = matchedTrigger,
                notificationShown = notificationShown,
                nativeAccepted = spooled
            )
        } else if (amount != null || matchedTrigger != null || matchedIgnore != null) {
            appendDiagnostic(
                context,
                source = "notification",
                stage = "native-notification",
                decision = "ignored",
                reason = nativeIgnoreReason(amount, matchedTrigger, matchedIgnore),
                rawText = combinedText,
                amount = amount,
                matchedTriggerWord = matchedTrigger,
                matchedIgnoreWord = matchedIgnore
            )
        }
    }

    private fun findMatchingWord(lowerText: String, words: List<String>): String? {
        for (raw in words) {
            val word = raw.trim()
            if (word.isEmpty()) continue
            val matched = when {
                word.contains(" ") -> lowerText.contains(word)
                word.length <= 3 -> "(^|\\W)${Regex.escape(word)}($|\\W)".toRegex().containsMatchIn(lowerText)
                else -> lowerText.contains(word)
            }
            if (matched) return raw
        }
        return null
    }

    private fun extractAmount(text: String): String? {
        val patterns = listOf(
            Regex("(?:INR|Rs\\.?|₹|USD|\\$|GBP|£|EUR|€|AED|AUD|CAD|SGD|JPY|¥|CHF|CNY)\\s?[0-9][0-9,]*(?:\\.[0-9]{1,2})?", RegexOption.IGNORE_CASE),
            Regex("[0-9][0-9,]*(?:\\.[0-9]{1,2})?\\s?(?:INR|Rs\\.?|₹|USD|\\$|GBP|£|EUR|€|AED)", RegexOption.IGNORE_CASE),
            Regex("(?:debited|credited|spent|received|paid|withdrawn|deposited|transferred|charged|refund)\\s+(?:INR|Rs\\.?|₹|USD|\\$|GBP|£|EUR|€)?\\s?[0-9][0-9,]*(?:\\.[0-9]{1,2})?", RegexOption.IGNORE_CASE)
        )
        for (p in patterns) {
            val m = p.find(text)
            if (m != null) return m.value.trim()
        }
        return null
    }

    private fun extractLast4(text: String): String? {
        val patterns = listOf(
            Regex("(?:card|acct|account|a/c|ending)\\D{0,4}(\\d{3,4})", RegexOption.IGNORE_CASE),
            Regex("[xX*]{2,}(\\d{3,4})")
        )
        for (p in patterns) {
            val m = p.find(text)
            if (m != null) return m.groupValues[1]
        }
        return null
    }

    private fun spoolMessage(
        context: Context, sender: String, body: String, amount: String?,
        matchedTrigger: String?, isBillStatement: Boolean = false, expectedOwner: String, expectedRevision: Long,
        notificationShown: Boolean = true, postTime: Long = 0,
        packageName: String = "", appName: String = ""
    ): Boolean {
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
        return CaptureQueue.append(context, "notification", payload, expectedOwner, expectedRevision)
    }

    private fun showBillStatementNotification(context: Context, amount: String?, last4: String?): Boolean {
        return try {
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channelId = "one_wallet_capture"

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    channelId,
                    "Transaction Capture",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Notifications for detected bank transactions and statements"
                }
                notificationManager.createNotificationChannel(channel)
            }

            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                putExtra("flutter_route", "/sync")
                addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = android.net.Uri.parse("onewallet://sync?ts=${System.currentTimeMillis()}")
            }
            val reqCode = (System.currentTimeMillis() % 100000).toInt() + 2000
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

            val title = if (amount != null) "Statement notice: $amount" else "Bill statement detected"
            val text = if (last4 != null) {
                "Card ••$last4 · Tap to view upcoming statement."
            } else {
                "Tap to review detected statement notice."
            }

            applyNotificationIcons(context, builder)
            builder.setContentTitle(title)
                .setContentText(text)
                .setContentIntent(pendingIntent)
                .setAutoCancel(true)

            val notificationId = CaptureNotificationTracker.getNotificationId(amount, last4)
            notificationManager.notify(notificationId, builder.build())
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun showNotification(context: Context, amount: String?, last4: String?): Boolean {
        return try {
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channelId = "one_wallet_capture"

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    channelId,
                    "Transaction Capture",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Notifications for detected bank transactions and statements"
                }
                notificationManager.createNotificationChannel(channel)
            }

            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                putExtra("flutter_route", "/review")
                addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
                data = android.net.Uri.parse("onewallet://review?ts=${System.currentTimeMillis()}")
            }
            val reqCode = (System.currentTimeMillis() % 100000).toInt() + 3000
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

            val title = if (amount != null) "Transaction detected: $amount" else "Transaction detected"
            val text = if (last4 != null) {
                "Account ••$last4 · Tap to review and save."
            } else {
                "Tap to review and save."
            }

            applyNotificationIcons(context, builder)
            builder.setContentTitle(title)
                .setContentText(text)
                .setContentIntent(pendingIntent)
                .setAutoCancel(true)

            val notificationId = CaptureNotificationTracker.getNotificationId(amount, last4)
            notificationManager.notify(notificationId, builder.build())
            true
        } catch (_: Exception) {
            false
        }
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
            payload.put("id", "native-${System.currentTimeMillis()}")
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
