package com.joelpjoji.one.wallet

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.firebase.firestore.FlutterFirebaseFirestorePlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.InstallStateUpdatedListener
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.content.Intent
import org.json.JSONArray
import org.json.JSONObject
import androidx.activity.enableEdgeToEdge
import androidx.core.app.NotificationManagerCompat
import android.provider.Settings
import android.graphics.drawable.Drawable
import android.graphics.drawable.BitmapDrawable
import android.graphics.Bitmap
import android.graphics.Canvas
import android.app.Notification
import android.content.ComponentName
import android.os.Build
import android.service.notification.NotificationListenerService
import android.view.Display
import android.view.WindowManager
import java.io.ByteArrayOutputStream

class MainActivity : FlutterFragmentActivity() {
    companion object {
        @Volatile
        private var activeInstance: java.lang.ref.WeakReference<MainActivity>? = null

        fun notifyCaptureDismissed(owner: String, candidateId: String) {
            val activity = activeInstance?.get() ?: return
            if (activity.isDestroyed || activity.isFinishing) return
            activity.runOnUiThread {
                if (activity.isDestroyed || activity.isFinishing) return@runOnUiThread
                try {
                    activity.methodChannel?.invokeMethod(
                        "onCaptureDismissed",
                        mapOf("owner" to owner, "candidateId" to candidateId),
                    )
                } catch (error: Exception) {
                    android.util.Log.w("1WalletCapture", "onCaptureDismissed callback failed: ${error.javaClass.simpleName}")
                }
            }
        }

        /** Launchable apps only (matches the manifest LAUNCHER query); no meta-data is loaded. */
        internal fun launchableUserApps(pm: PackageManager, ownPackage: String): JSONArray {
            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val seen = mutableSetOf<String>()
            val jsonArray = JSONArray()
            for (info in pm.queryIntentActivities(launcher, 0)) {
                val app = info.activityInfo?.applicationInfo ?: continue
                if (app.packageName == ownPackage || !seen.add(app.packageName)) continue
                val isSystem = (app.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0
                val updatedSystem = (app.flags and android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
                if (isSystem && !updatedSystem) continue
                jsonArray.put(JSONObject().apply {
                    put("packageName", app.packageName)
                    put("appName", pm.getApplicationLabel(app).toString())
                })
            }
            return jsonArray
        }
    }

    internal data class AppIconSwitch(val success: Boolean, val changed: Boolean, val target: ComponentName?)

	private val CHANNEL = "com.joelpjoji.one.wallet/sms"
    private val APP_ICON_IDS = listOf(
        "107_fusion_flared_1w",
        "01_1w_navy_emerald",
        "04_1w_gradient_aurora",
        "06_w_obsidian_fold",
        "10_w_cobalt_isometric",
        "11_one_sliced_red",
        "16_wallet_navy_one",
        "17_wallet_glass_cards",
        "19_wallet_pastel_mint",
        "26_flow_w_ink_serif",
        "27_flow_w_cobalt_wave",
        "29_flow_w_terracotta_arc",
        "30_flow_w_monochrome_split",
        "31_ligature_1w_slate",
        "32_ligature_1w_emerald",
        "35_ligature_1w_carbon_amber",
        "41_wallet_wave_pocket",
        "42_wallet_pebble_bifold",
        "46_sculpt_flow_horizon",
        "49_sculpt_card_ribbon",
        "50_sculpt_monolith_w1",
        "51_crop_w_diagonal",
        "52_crop_1_corner",
        "57_iso_block_w",
        "59_iso_card_vault",
        "60_iso_trifold_1w",
        "66_opt_split_bw",
        "70_opt_circular_badge_w",
        "72_meta_paperclip_w",
        "73_meta_zipper_wallet",
        "75_meta_horizon_sun_w",
        "76_mix_continuous_sliced_1w",
        "77_mix_cobalt_ribbon_split",
        "78_mix_obsidian_lime_flow",
        "80_mix_terracotta_monolith",
        "84_mix_wallet_pebble_horizon",
        "87_mix_iso_fan_wallet",
        "88_mix_iso_fold_corner",
        "89_mix_diagonal_stack_flow",
        "92_mix_mirror_1w_horizon",
        "94_mix_seal_ribbon_1w",
        "96_flagship_midnight_1w",
        "97_flagship_paper_swiss",
    )

    private fun getActiveAppIconId(): String {
        val pm = packageManager
        for (id in APP_ICON_IDS) {
            val component = ComponentName(this, "$packageName.MainActivityAlias_$id")
            val state = pm.getComponentEnabledSetting(component)
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return id
            }
            if (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && id == "107_fusion_flared_1w") {
                return id
            }
        }
        return "107_fusion_flared_1w"
    }

    private fun setActiveAppIcon(iconId: String): AppIconSwitch {
        if (!APP_ICON_IDS.contains(iconId)) return AppIconSwitch(false, false, null)
        return try {
            val pm = packageManager
            val target = ComponentName(this, "$packageName.MainActivityAlias_$iconId")
            val targetState = pm.getComponentEnabledSetting(target)
            val targetAlreadyActive = targetState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (targetState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && iconId == "107_fusion_flared_1w")
            // Enable the target alias first so there is never a window with zero launchers.
            if (!targetAlreadyActive) {
                pm.setComponentEnabledSetting(
                    target,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
            // Only disable aliases that are currently active to avoid ~41 redundant
            // PACKAGE_CHANGED broadcasts per switch on Samsung/Pixel launchers.
            var disabledAny = false
            for (id in APP_ICON_IDS) {
                if (id == iconId) continue
                val candidate = ComponentName(this, "$packageName.MainActivityAlias_$id")
                val state = pm.getComponentEnabledSetting(candidate)
                val isCurrentlyActive = state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                    (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && id == "107_fusion_flared_1w")
                if (isCurrentlyActive) {
                    pm.setComponentEnabledSetting(
                        candidate,
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        PackageManager.DONT_KILL_APP,
                    )
                    disabledAny = true
                }
            }
            AppIconSwitch(true, !targetAlreadyActive || disabledAny, target)
        } catch (error: Exception) {
            android.util.Log.w("1Wallet", "Launcher icon switch failed: ${error.javaClass.simpleName}")
            AppIconSwitch(false, false, null)
        }
    }

    /** Runs the ~86 PackageManager binder calls off the UI thread and replies on it. */
    internal fun switchAppIcon(iconId: String, restart: Boolean, reply: (Boolean) -> Unit) {
        runOnIo {
            val outcome = setActiveAppIcon(iconId)
            runOnUiThread {
                if (isDestroyed || isFinishing) return@runOnUiThread
                reply(outcome.success)
                val target = outcome.target
                if (restart && outcome.changed && target != null) {
                    try {
                        // Restart onto the newly enabled alias without killProcess/exitProcess
                        // (which can terminate the newly started activity in the same PID).
                        startActivity(Intent.makeRestartActivityTask(target))
                        finishAffinity()
                    } catch (error: Exception) {
                        android.util.Log.w("1Wallet", "Launcher icon restart failed: ${error.javaClass.simpleName}")
                    }
                }
            }
        }
    }

    internal fun readAppIconId(reply: (String) -> Unit) {
        runOnIo {
            val id = getActiveAppIconId()
            runOnUiThread { if (!isDestroyed && !isFinishing) reply(id) }
        }
    }
    private val ioExecutor = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "1wallet-main-io").apply { isDaemon = true }
    }
    private var initialRoute: String? = null
    private var methodChannel: MethodChannel? = null
    private var captureQueueChannel: MethodChannel? = null
    private var playUpdateEventChannel: EventChannel? = null
    private var playUpdateManager: com.google.android.play.core.appupdate.AppUpdateManager? = null
    private var playUpdateListener: InstallStateUpdatedListener? = null

    private fun runOnIo(block: () -> Unit) {
        if (ioExecutor.isShutdown) return
        try {
            ioExecutor.execute(block)
        } catch (error: java.util.concurrent.RejectedExecutionException) {
            // Activity is tearing down.
            android.util.Log.w("1Wallet", "Background task rejected during teardown: ${error.javaClass.simpleName}")
        }
    }

    /** Replies to Flutter, which throws if the engine detached or the call was already answered. */
    private inline fun replyToFlutter(reply: () -> Unit) {
        try {
            reply()
        } catch (error: Exception) {
            android.util.Log.w("1Wallet", "Could not reply to Flutter: ${error.javaClass.simpleName}")
        }
    }

    private fun cancelRequestedNotification(intent: Intent?) {
        if (!InternalRouteToken.isTrusted(this, intent)) return
        val notificationId = intent?.getIntExtra(
            CaptureNotificationHelper.EXTRA_CANCEL_NOTIFICATION_ID,
            -1,
        ) ?: -1
        if (notificationId >= 0) {
            try {
                val nm = getSystemService(android.content.Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                nm.cancel(notificationId)
            } catch (error: Exception) {
                android.util.Log.w("1Wallet", "Could not cancel capture notification: ${error.javaClass.simpleName}")
            }
        }
    }

    private fun sanitizeInternalRoute(candidate: String?): String? {
        val trimmed = candidate?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed.length > 512) return null
        var decoded = trimmed
        repeat(10) {
            if (!decoded.contains('%')) return@repeat
            val next = try {
                java.net.URLDecoder.decode(decoded, Charsets.UTF_8.name())
            } catch (_: Exception) {
                return null
            }
            if (next == decoded) return@repeat
            decoded = next
        }
        if (decoded.contains('%')) {
            val probe = try {
                java.net.URLDecoder.decode(decoded, Charsets.UTF_8.name())
            } catch (_: Exception) {
                return null
            }
            if (probe != decoded) return null
        }
        for (value in listOf(trimmed, decoded)) {
            if (!value.startsWith("/") || value.startsWith("//") ||
                value.contains("://") || value.contains("..") ||
                value.contains('\\') || value.any { it.code < 0x20 || it.code == 0x7f }
            ) {
                return null
            }
        }
        val rawPath = decoded.substringBefore('?').substringBefore('#')
        val collapsed = rawPath.replace(Regex("/+"), "/")
        val normalizedPath = try {
            java.net.URI(collapsed).normalize().path.lowercase(java.util.Locale.ROOT)
        } catch (_: Exception) {
            return null
        }
        if (Regex("^/account/[^/]+/secure(?:/|$)").containsMatchIn(normalizedPath) ||
            normalizedPath == "/account-deletion" || normalizedPath.startsWith("/account-deletion/")
        ) {
            return null
        }
        return trimmed
    }

    /** Routes are honoured only once per launch: not on recreate or a Recents relaunch. */
    internal fun consumeLaunchRoute(intent: Intent?, savedInstanceState: Bundle?): String? {
        if (savedInstanceState != null || intent == null) return null
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return null
        return extractRoute(intent)
    }

    internal fun extractRoute(intent: Intent?): String? {
        // Only our own notification/widget PendingIntents carry the per-install token.
        if (!InternalRouteToken.isTrusted(this, intent)) return null
        val directRoute = sanitizeInternalRoute(intent?.getStringExtra("flutter_route"))
        if (directRoute != null) return directRoute
        val dataUri = intent?.data
        if (dataUri != null && dataUri.scheme == "onewallet") {
            if (dataUri.host == "app") {
                val path = dataUri.path ?: ""
                val query = dataUri.query?.let { "?$it" } ?: ""
                return sanitizeInternalRoute(path + query)
            }
            if (dataUri.host == "review") return "/review"
            if (dataUri.host == "sync") return "/sync"
            if (dataUri.host == "updates") return "/settings"
            val hostPath = dataUri.host ?: ""
            if (hostPath.isNotBlank()) return sanitizeInternalRoute("/$hostPath")
        }
        return null
    }

    private fun applySecureWindowFlag() {
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
            val lockEnabled = prefs.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false)
            val privacyEnabled = prefs.getBoolean("flutter.one_wallet.device.privacy_mode.v1", false)
            if (lockEnabled || privacyEnabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        } catch (error: Exception) {
            android.util.Log.w("1Wallet", "FLAG_SECURE sync failed: ${error.javaClass.simpleName}")
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        applySecureWindowFlag()
        setHighRefreshRate()
        activeInstance = java.lang.ref.WeakReference(this)
        cancelRequestedNotification(intent)
        initialRoute = consumeLaunchRoute(intent, savedInstanceState)
        val widgetContext = applicationContext
        WalletWidgets.background { WalletWidgetProvider.removeLegacyBitmaps(widgetContext) }
    }

    override fun onDestroy() {
        if (activeInstance?.get() === this) {
            activeInstance = null
        }
        playUpdateListener?.let { listener ->
            runCatching { playUpdateManager?.unregisterListener(listener) }
        }
        playUpdateListener = null
        playUpdateManager = null
        playUpdateEventChannel?.setStreamHandler(null)
        playUpdateEventChannel = null
        captureQueueChannel?.setMethodCallHandler(null)
        captureQueueChannel = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        applySecureWindowFlag()
        setHighRefreshRate()
    }

    private fun setHighRefreshRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay
                }
                val currentMode = currentDisplay?.mode
                val modes = currentDisplay?.supportedModes ?: return
                var bestMode: Display.Mode? = null
                var maxRate = 0f
                for (mode in modes) {
                    val sameResolution = currentMode == null ||
                        (mode.physicalWidth == currentMode.physicalWidth &&
                            mode.physicalHeight == currentMode.physicalHeight)
                    if (sameResolution && mode.refreshRate > maxRate) {
                        maxRate = mode.refreshRate
                        bestMode = mode
                    }
                }
                if (bestMode != null && maxRate >= 60f) {
                    val params = window.attributes
                    if (params.preferredDisplayModeId != bestMode.modeId) {
                        params.preferredDisplayModeId = bestMode.modeId
                        window.attributes = params
                    }
                }
            } catch (error: Exception) {
                android.util.Log.w("1Wallet", "Display refresh-rate preference failed: ${error.javaClass.simpleName}")
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        cancelRequestedNotification(intent)
        val route = extractRoute(intent)
        if (route != null) {
            initialRoute = route
            try {
                methodChannel?.invokeMethod("onRoute", route)
            } catch (error: Exception) {
                android.util.Log.w("1Wallet", "Could not deliver route to Flutter: ${error.javaClass.simpleName}")
            }
        }
    }

	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)
        WalletWidgetPublisher.register(applicationContext, flutterEngine)
        captureQueueChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.joelpjoji.one.wallet/capture_queue")
        captureQueueChannel!!.setMethodCallHandler { call, result ->
            CaptureQueue.executor.execute {
                try {
                    val owner = call.argument<String>("owner")
                    val value: Any? = when (call.method) {
                        "configure" -> { CaptureQueue.configure(this, owner, call.argument<String>("settings")); null }
                        "pending" -> CaptureQueue.pending(this, requireNotNull(call.argument<String>("source")), requireNotNull(owner))
                        "acknowledge" -> { CaptureQueue.acknowledge(this, requireNotNull(owner), requireNotNull(call.argument<List<String>>("ids"))); null }
                        "quarantine" -> { CaptureQueue.quarantine(this, requireNotNull(owner), requireNotNull(call.argument<String>("id")), requireNotNull(call.argument<String>("reason"))); null }
                        "unassigned" -> CaptureQueue.unassigned(this)
                        "quarantined" -> CaptureQueue.quarantined(this, requireNotNull(owner))
                        "assignLegacy" -> { CaptureQueue.assignLegacy(this, requireNotNull(owner)); null }
                        "purge" -> { CaptureQueue.purge(this, requireNotNull(owner)); null }
                        "pendingDismissals" -> CaptureQueue.pendingDismissals(this, requireNotNull(owner))
                        "acknowledgeDismissals" -> {
                            CaptureQueue.acknowledgeDismissals(
                                this,
                                requireNotNull(owner),
                                requireNotNull(call.argument<List<String>>("ids")),
                            )
                            null
                        }
                        "append" -> CaptureQueue.append(this, requireNotNull(call.argument<String>("source")),
                            JSONObject(requireNotNull(call.argument<String>("payload"))), requireNotNull(owner))
                        "cancelNotifications" -> {
                            CaptureNotificationHelper.cancelCaptureAlerts(
                                this,
                                requireNotNull(call.argument<List<String>>("ids")),
                            )
                            null
                        }
                        else -> throw IllegalArgumentException("Unknown capture queue operation")
                    }
                    runOnUiThread {
                        if (!isDestroyed && !isFinishing) {
                            replyToFlutter { result.success(value) }
                        }
                    }
                } catch (error: Exception) {
                    android.util.Log.e("1WalletCapture", "Queue operation failed", error)
                    runOnUiThread {
                        if (!isDestroyed && !isFinishing) {
                            replyToFlutter { result.error("CAPTURE_QUEUE", error.message, null) }
                        }
                    }
                }
            }
        }
		playUpdateEventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger,
			"com.joelpjoji.one.wallet/play_update_progress")
		playUpdateEventChannel!!.setStreamHandler(
			object : EventChannel.StreamHandler {
				private fun manager(): com.google.android.play.core.appupdate.AppUpdateManager {
					return playUpdateManager ?: AppUpdateManagerFactory.create(applicationContext).also {
						playUpdateManager = it
					}
				}

				override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
					val sink = events ?: return
					playUpdateListener?.let { prev ->
						runCatching { manager().unregisterListener(prev) }
						playUpdateListener = null
					}
					val update = InstallStateUpdatedListener { state ->
						val payload = mapOf(
							"status" to state.installStatus(),
							"bytesDownloaded" to state.bytesDownloaded(),
							"totalBytes" to state.totalBytesToDownload(),
							"errorCode" to state.installErrorCode()
						)
						runOnUiThread {
							if (!isDestroyed && !isFinishing) {
								replyToFlutter { sink.success(payload) }
							}
						}
					}
					playUpdateListener = update
					try {
						manager().registerListener(update)
					} catch (error: Exception) {
						playUpdateListener = null
						if (!isDestroyed && !isFinishing) {
							replyToFlutter { sink.error("PLAY_UPDATE_UNAVAILABLE", error.message, null) }
						}
					}
				}

				override fun onCancel(arguments: Any?) {
					playUpdateListener?.let { runCatching { manager().unregisterListener(it) } }
					playUpdateListener = null
				}
			}
		)
		if (!flutterEngine.plugins.has(FlutterFirebaseFirestorePlugin::class.java)) {
			flutterEngine.plugins.add(FlutterFirebaseFirestorePlugin())
		}

		methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
		methodChannel!!.setMethodCallHandler { call, result ->
			when (call.method) {
				"getInitialRoute" -> {
					val r = initialRoute
					initialRoute = null
					result.success(r)
				}
				"setSecureWindow" -> {
					val enabled = call.argument<Boolean>("enabled") == true
					runOnUiThread {
						if (!isDestroyed && !isFinishing) {
							if (enabled) {
								window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
							} else {
								window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
							}
						}
					}
					result.success(true)
				}
				"copySensitive" -> {
					val text = call.argument<String>("text") ?: ""
					if (text.isEmpty()) {
						result.success(true)
					} else {
						try {
							val clipboard = getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
							val clip = android.content.ClipData.newPlainText("1Wallet", text)
							if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
								clip.description.extras = android.os.PersistableBundle().apply {
									putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true)
								}
							} else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
								clip.description.extras = android.os.PersistableBundle().apply {
									putBoolean("android.content.extra.IS_SENSITIVE", true)
								}
							}
							clipboard.setPrimaryClip(clip)
							result.success(true)
						} catch (error: Exception) {
							android.util.Log.w("1Wallet", "Sensitive clipboard copy failed: ${error.javaClass.simpleName}")
							result.success(false)
						}
					}
				}
				"isAvailable" -> result.success(true)
				"getAppIconId" -> readAppIconId { id -> replyToFlutter { result.success(id) } }
				"setAppIcon" -> {
					val iconId = call.argument<String>("iconId") ?: ""
					val restart = call.argument<Boolean>("restart") == true
					switchAppIcon(iconId, restart) { ok -> replyToFlutter { result.success(ok) } }
				}
				"readInbox" -> {
					val maxCount = call.argument<Int>("maxCount") ?: 200
					val minDate = call.argument<Number>("minDate")?.toLong()
					val maxDate = call.argument<Number>("maxDate")?.toLong()
					runOnIo {
						try {
							val selectionParts = mutableListOf<String>()
							val selectionArgsList = mutableListOf<String>()
							if (minDate != null) {
								selectionParts.add("date >= ?")
								selectionArgsList.add(minDate.toString())
							}
							if (maxDate != null) {
								selectionParts.add("date <= ?")
								selectionArgsList.add(maxDate.toString())
							}

							val selection = if (selectionParts.isEmpty()) null else selectionParts.joinToString(" AND ")
							val selectionArgs = if (selectionArgsList.isEmpty()) null else selectionArgsList.toTypedArray()

							val cursor = contentResolver.query(
								Uri.parse("content://sms/inbox"),
								arrayOf("_id", "address", "body", "date"),
								selection,
								selectionArgs,
								"date DESC"
							)

							val jsonArray = JSONArray()
							cursor?.use {
								val idIdx = it.getColumnIndexOrThrow("_id")
								val addrIdx = it.getColumnIndexOrThrow("address")
								val bodyIdx = it.getColumnIndexOrThrow("body")
								val dateIdx = it.getColumnIndexOrThrow("date")
								var count = 0
								while (it.moveToNext()) {
									if (maxCount > 0 && count >= maxCount) break
									val body = if (it.isNull(bodyIdx)) "" else (it.getString(bodyIdx) ?: "")
									if (body.isBlank()) continue
									val obj = JSONObject()
									obj.put("_id", if (it.isNull(idIdx)) "" else (it.getString(idIdx) ?: ""))
									obj.put("address", if (it.isNull(addrIdx)) "" else (it.getString(addrIdx) ?: ""))
									obj.put("body", body)
									obj.put("date", if (it.isNull(dateIdx)) 0L else it.getLong(dateIdx))
									jsonArray.put(obj)
									count++
								}
							}
							val payload = jsonArray.toString()
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.success(payload) }
								}
							}
						} catch (e: Exception) {
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.error("ERROR", e.message, null) }
								}
							}
						}
					}
				}
				"checkNotificationPermission" -> {
					val enabled = NotificationManagerCompat.getEnabledListenerPackages(this@MainActivity).contains(packageName)
					result.success(enabled)
				}
				"requestNotificationPermission" -> {
					try {
						val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
						startActivity(intent)
						result.success(true)
					} catch (_: android.content.ActivityNotFoundException) {
						try {
							startActivity(Intent(Settings.ACTION_SETTINGS))
							result.success(true)
						} catch (_: Exception) {
							result.success(false)
						}
					}
				}
				"checkBatteryOptimizationExemption" -> {
					val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
						try {
							val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
							pm.isIgnoringBatteryOptimizations(packageName)
						} catch (e: Exception) {
							android.util.Log.w("1Wallet", "Battery optimization check failed: ${e.javaClass.simpleName}")
							false
						}
					} else {
						true
					}
					result.success(ignoring)
				}
				"openBatteryOptimizationSettings" -> {
					val opened = try {
						if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
							val batteryIntent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
							startActivity(batteryIntent)
							true
						} else {
							false
						}
					} catch (_: Exception) {
						try {
							val detailsIntent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
								data = Uri.parse("package:$packageName")
							}
							startActivity(detailsIntent)
							true
						} catch (_: Exception) {
							try {
								startActivity(Intent(Settings.ACTION_SETTINGS))
								true
							} catch (_: Exception) {
								false
							}
						}
					}
					result.success(opened)
				}
				"readActiveNotifications" -> {
					val requestedPackages = call.argument<List<String>>("packageNames")?.map { it.lowercase(java.util.Locale.ROOT) }?.toSet()
					runOnIo {
						try {
							val hasPermission = NotificationManagerCompat.getEnabledListenerPackages(this@MainActivity).contains(packageName)
							if (!hasPermission) {
								runOnUiThread {
									if (!isDestroyed && !isFinishing) {
										replyToFlutter { result.error("PERMISSION_DENIED", "Notification access permission not granted", null) }
									}
								}
								return@runOnIo
							}

							var instance = NotificationReceiver.instance
							if (instance == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
								try {
									NotificationListenerService.requestRebind(
										ComponentName(this@MainActivity, NotificationReceiver::class.java)
									)
									var waited = 0
									while (NotificationReceiver.instance == null && waited < 400) {
										Thread.sleep(50)
										waited += 50
									}
									instance = NotificationReceiver.instance
								} catch (error: Exception) {
									android.util.Log.w("1Wallet", "Notification listener rebind failed: ${error.javaClass.simpleName}")
								}
							}

							if (instance == null) {
								runOnUiThread {
									if (!isDestroyed && !isFinishing) {
										replyToFlutter { result.error("SERVICE_UNAVAILABLE", "Notification listener service not connected. Please ensure Notification Access is enabled.", null) }
									}
								}
								return@runOnIo
							}

							val sbns = instance.activeNotifications ?: emptyArray()
							val jsonArray = JSONArray()
							val pm = packageManager

							for (sbn in sbns) {
								if (sbn == null) continue
								val pkg = sbn.packageName ?: continue
								if (CaptureNotificationHelper.shouldSkipStatusBarNotification(sbn, packageName)) continue

								if (requestedPackages != null && requestedPackages.isNotEmpty()) {
									if (!requestedPackages.contains(pkg.lowercase(java.util.Locale.ROOT))) {
										continue
									}
								}

								val extras = sbn.notification?.extras
								val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
								val text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim() ?: ""
								val bigText = extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim() ?: ""
								val subText = extras?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.trim() ?: ""
								val textLines = extras?.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
									?.mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
									?.joinToString(" ")
									?: ""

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
								if (combinedText.isEmpty()) continue

								val appName = try {
									val appInfo = pm.getApplicationInfo(pkg, 0)
									pm.getApplicationLabel(appInfo).toString()
								} catch (_: Exception) {
									pkg
								}

								val postTime = if (sbn.postTime > 0) {
									sbn.postTime
								} else {
									val nWhen = sbn.notification?.`when` ?: 0L
									if (nWhen > 0) nWhen else System.currentTimeMillis()
								}

								val obj = JSONObject()
								obj.put("id", sbn.key ?: "${pkg}_${sbn.id}_${postTime}")
								obj.put("packageName", pkg)
								obj.put("appName", appName)
								obj.put("title", title)
								obj.put("text", text)
								obj.put("bigText", bigText)
								obj.put("subText", subText)
								obj.put("body", combinedText)
								obj.put("date", postTime)
								jsonArray.put(obj)
							}
							val payload = jsonArray.toString()
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.success(payload) }
								}
							}
						} catch (e: Exception) {
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.error("ERROR", e.message, null) }
								}
							}
						}
					}
				}
				"getInstalledApps" -> {
					runOnIo {
						try {
							val payload = launchableUserApps(packageManager, packageName).toString()
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.success(payload) }
								}
							}
						} catch (e: Exception) {
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.error("ERROR", e.message, null) }
								}
							}
						}
					}
				}
				"getAppIcon" -> {
					val pkg = call.argument<String>("packageName")
					runOnIo {
						try {
							if (pkg != null) {
								val pm = packageManager
								val icon = pm.getApplicationIcon(pkg)
								val rawBitmap = getBitmapFromDrawable(icon)
								val maxDim = 96
								val bitmap = if (rawBitmap.width > maxDim || rawBitmap.height > maxDim) {
									val scale = maxDim.toFloat() / maxOf(rawBitmap.width, rawBitmap.height)
									val w = (rawBitmap.width * scale).toInt().coerceAtLeast(1)
									val h = (rawBitmap.height * scale).toInt().coerceAtLeast(1)
									val scaled = Bitmap.createScaledBitmap(rawBitmap, w, h, true)
									if (scaled !== rawBitmap) rawBitmap.recycle()
									scaled
								} else {
									rawBitmap
								}
								val stream = ByteArrayOutputStream()
								bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
								val bytes = stream.toByteArray()
								bitmap.recycle()
								runOnUiThread {
									if (!isDestroyed && !isFinishing) {
										replyToFlutter { result.success(bytes) }
									}
								}
							} else {
								runOnUiThread {
									if (!isDestroyed && !isFinishing) {
										replyToFlutter { result.error("ERROR", "Package name is null", null) }
									}
								}
							}
						} catch (e: Exception) {
							runOnUiThread {
								if (!isDestroyed && !isFinishing) {
									replyToFlutter { result.error("ERROR", e.message, null) }
								}
							}
						}
					}
				}
				else -> result.notImplemented()
			}
		}
	}

	private fun getBitmapFromDrawable(drawable: Drawable): Bitmap {
		if (drawable is BitmapDrawable) {
			return drawable.bitmap
		}
		val width = if (drawable.intrinsicWidth > 0) drawable.intrinsicWidth else 100
		val height = if (drawable.intrinsicHeight > 0) drawable.intrinsicHeight else 100
		val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
		val canvas = Canvas(bitmap)
		drawable.setBounds(0, 0, canvas.width, canvas.height)
		drawable.draw(canvas)
		return bitmap
	}
}
