package com.joelpjoji.one.wallet

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONObject
import java.io.File
import java.util.Date
import java.util.concurrent.Executors

data class WalletWidgetSpec(val id: String, val title: Int, val route: String)

object WalletWidgets {
    private val worker = Executors.newSingleThreadExecutor {
        Thread(it, "1wallet-widgets").apply { isDaemon = true }
    }

    fun background(action: () -> Unit) {
        worker.execute { action() }
    }

    val specs = linkedMapOf(
        "WalletBalanceWidgetProvider" to WalletWidgetSpec("balance", R.string.widget_title_balance, "/home"),
        "QuickActionsWidgetProvider" to WalletWidgetSpec("quick_actions", R.string.widget_title_quick, "/add"),
        "RecentTransactionsWidgetProvider" to WalletWidgetSpec("recent", R.string.widget_title_recent, "/transactions"),
        "SafeSpendWidgetProvider" to WalletWidgetSpec("safe", R.string.widget_title_safe, "/home"),
        "UpcomingWidgetProvider" to WalletWidgetSpec("upcoming", R.string.widget_title_upcoming, "/recurring"),
        "CalendarWidgetProvider" to WalletWidgetSpec("calendar", R.string.widget_title_calendar, "/calendar"),
        "AccountsWidgetProvider" to WalletWidgetSpec("accounts", R.string.widget_title_accounts, "/accounts"),
        "BalanceTrendWidgetProvider" to WalletWidgetSpec("balance_trend", R.string.widget_title_trend, "/home"),
        "TopCategoriesWidgetProvider" to WalletWidgetSpec("top_categories", R.string.widget_title_categories, "/categories"),
        "CurrencyValuesWidgetProvider" to WalletWidgetSpec("currency_values", R.string.widget_title_currencies, "/currencies"),
        "AccountGroupsWidgetProvider" to WalletWidgetSpec("account_groups", R.string.widget_title_groups, "/accounts"),
        "CreditUtilizationWidgetProvider" to WalletWidgetSpec("credit_utilization", R.string.widget_title_credit, "/accounts"),
        "SavingsRateWidgetProvider" to WalletWidgetSpec("savings_rate", R.string.widget_title_savings, "/home"),
        "TagCloudWidgetProvider" to WalletWidgetSpec("tag_cloud", R.string.widget_title_tags, "/?tab=1"),
        "CashBurnRunwayWidgetProvider" to WalletWidgetSpec("cash_burn_runway", R.string.widget_title_runway, "/home"),
        "NoSpendStreakWidgetProvider" to WalletWidgetSpec("no_spend_streak", R.string.widget_title_streak, "/home"),
        "WeekendWeekdayWidgetProvider" to WalletWidgetSpec("weekend_weekday", R.string.widget_title_weekend, "/home"),
        "PendingReviewWidgetProvider" to WalletWidgetSpec("pending_review", R.string.widget_title_review, "/review"),
    )

    fun refresh(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        for (name in specs.keys) {
            val component = ComponentName(context.packageName, "${context.packageName}.$name")
            val ids = manager.getAppWidgetIds(component)
            if (ids.isNotEmpty()) context.sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .setComponent(component).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids))
        }
    }

    fun routeIntent(context: Context, route: String): Intent {
        require(route.startsWith("/") && !route.startsWith("//"))
        return Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse("onewallet://app$route")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
    }
}

enum class WalletWidgetSize { COMPACT, MEDIUM, WIDE, LARGE }

data class WalletWidgetLayout(
    val size: WalletWidgetSize, val rows: Int, val summary: Boolean, val footer: Boolean,
) {
    companion object {
        fun select(width: Float, height: Float, fontScale: Float): WalletWidgetLayout {
            val scale = fontScale.coerceAtLeast(1f)
            val size = when {
                height >= 260 * scale -> WalletWidgetSize.LARGE
                width >= 300 && height >= 170 * scale -> WalletWidgetSize.WIDE
                height >= 170 * scale -> WalletWidgetSize.MEDIUM
                else -> WalletWidgetSize.COMPACT
            }
            // A row is stacked at narrow widths, with a native 48dp tap target.
            val rowHeight = if (width < 280) 76 * scale else 56 * scale
            val summary = height >= 132 * scale
            val footer = height >= 176 * scale
            val overhead = 88 * scale + (if (summary) 24 * scale else 0f) +
                (if (footer) 24 * scale else 0f)
            val rows = ((height - overhead) / rowHeight).toInt().coerceIn(0, 6)
            return WalletWidgetLayout(size, rows, summary, footer)
        }
    }
}

abstract class WalletWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        dispatch {
            removeLegacyBitmaps(context)
            for (id in ids) update(context, manager, id)
        }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle,
    ) = dispatch { update(context, manager, id) }

    private fun dispatch(action: () -> Unit) {
        val pending = goAsync()
        if (pending == null) {
            action()
        } else WalletWidgets.background {
            try { action() } finally { pending.finish() }
        }
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val editor = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE).edit()
        for (id in ids) {
            editor.remove("theme_$id")
            editor.remove("hidden_$id")
        }
        editor.apply()
    }

    override fun onRestored(context: Context, oldIds: IntArray, newIds: IntArray) {
        val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        val editor = config.edit()
        for ((index, id) in newIds.withIndex()) {
            val old = oldIds.getOrNull(index)
            // Device-local configuration is excluded from backup: fail closed.
            editor.putBoolean("hidden_$id", if (old != null && config.contains("hidden_$old"))
                config.getBoolean("hidden_$old", true) else true)
            editor.putString("theme_$id", if (old != null) config.getString("theme_$old", "system") else "system")
        }
        for (old in oldIds) if (old !in newIds) {
            editor.remove("hidden_$old")
            editor.remove("theme_$old")
        }
        editor.apply()
        val manager = AppWidgetManager.getInstance(context)
        for (id in newIds) manager.updateAppWidgetOptions(id, Bundle().apply {
            putBoolean(AppWidgetManager.OPTION_APPWIDGET_RESTORE_COMPLETED, true)
        })
    }

    private fun update(context: Context, manager: AppWidgetManager, id: Int) {
        val spec = WalletWidgets.specs[javaClass.simpleName]
        if (spec == null) {
            android.util.Log.e("1WalletWidgets", "Unregistered widget provider: ${javaClass.simpleName}")
            return
        }
        val preferences = HomeWidgetPlugin.getData(context)
        val device = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        val revision = preferences.getString("native_widgets_v2", null)
        val locked = device.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false)
        val hidden = config.getBoolean("hidden_$id", false)
        val theme = config.getString("theme_$id", "system")
        fun publish(views: RemoteViews) {
            if (revision != preferences.getString("native_widgets_v2", null) ||
                locked != device.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false) ||
                hidden != config.getBoolean("hidden_$id", false) ||
                theme != config.getString("theme_$id", "system")) return
            manager.updateAppWidget(id, views)
        }
        val options = manager.getAppWidgetOptions(id)
        val scale = context.resources.configuration.fontScale
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) {
                publish(RemoteViews(sizes.take(16).associateWith {
                    render(context, spec, id, it.width, it.height, scale)
                }))
                return
            }
        }
        val portrait = render(context, spec, id,
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 300).toFloat(),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 180).toFloat(), scale)
        val landscape = render(context, spec, id,
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 300).toFloat(),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 180).toFloat(), scale)
        publish(RemoteViews(landscape, portrait))
    }

    companion object {
        fun render(context: Context, spec: WalletWidgetSpec, id: Int,
                   width: Float, height: Float, fontScale: Float,
                   themeOverride: String? = null, hiddenOverride: Boolean? = null): RemoteViews {
            val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
            val theme = themeOverride ?: config.getString("theme_$id", "system")
            val dark = theme == "dark" || (theme == "system" &&
                context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES)
            val saved = HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)
            val appearance = try { saved?.let { JSONObject(it).optJSONObject("appearance") } }
                catch (error: org.json.JSONException) {
                    android.util.Log.w("1WalletWidgets", "Invalid appearance snapshot")
                    null
                }
            val palette = appearance?.optJSONObject(if (dark) "dark" else "light")
            fun color(name: String, light: String, night: String): Int =
                WalletWidgetAppearance.color(palette, name, if (dark) night else light)
            val foreground = color("foreground", "#191C20", "#E2E2E9")
            val secondary = color("secondary", "#44474F", "#C4C6D0")
            val accent = color("primary", "#BA1A36", "#FFB2B9")
            val positive = color("positive", "#137A3A", "#8ED99F")
            val negative = color("negative", "#BA1A1A", "#FFB4AB")
            val layout = WalletWidgetLayout.select(width, height, fontScale)
            val views = RemoteViews(context.packageName, R.layout.wallet_widget)
            val metrics = context.resources.displayMetrics
            val padding = 12f
            val paddingPixels = (padding * metrics.density).toInt()
            val headingSize = if (layout.size == WalletWidgetSize.COMPACT) 14f else 16f
            val iconSize = if (layout.size == WalletWidgetSize.COMPACT || Build.VERSION.SDK_INT < 31) 22 else 42
            views.setViewPadding(R.id.wallet_content, paddingPixels, paddingPixels, paddingPixels, paddingPixels)
            val textWidth = width - padding * 2
            val textPaint = android.text.TextPaint().apply {
                typeface = WalletWidgetAppearance.font(context, true)
            }
            fun measure(text: String, sp: Float, availableWidth: Float = textWidth,
                        maxLines: Int = Int.MAX_VALUE, medium: Boolean = true): android.text.StaticLayout {
                val paint = android.text.TextPaint().apply {
                    typeface = if (medium) textPaint.typeface else WalletWidgetAppearance.font(context)
                    textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, metrics)
                }
                val builder = android.text.StaticLayout.Builder.obtain(text, 0, text.length, paint,
                    (availableWidth * metrics.density).toInt().coerceAtLeast(1))
                    .setIncludePad(false).setMaxLines(maxLines)
                    .setBreakStrategy(android.graphics.text.LineBreaker.BREAK_STRATEGY_SIMPLE)
                if (maxLines == 1) builder.setEllipsize(android.text.TextUtils.TruncateAt.END)
                if (Build.VERSION.SDK_INT >= 28) builder.setUseLineSpacingFromFallbacks(true)
                return builder.build()
            }
            fun lineHeight(sp: Float, text: String = "Ag", medium: Boolean = true): Float =
                measure(text, sp, maxLines = 1, medium = medium).height / metrics.density
            fun headingHeight(text: String): Float = maxOf(iconSize.toFloat(), lineHeight(headingSize, text))
            var titleText = context.getString(spec.title)
            var summaryText = context.getString(R.string.widget_open_app)
            var footerText = summaryText
            var titleVisible = height >= padding * 2 + 8 + headingHeight(titleText) + lineHeight(14f)
            fun overhead(): Float = padding * 2 + 8 +
                (if (titleVisible) headingHeight(titleText) else 0f) +
                (if (layout.summary) lineHeight(14f, summaryText, false) + 6 else 0f) +
                (if (layout.footer) lineHeight(12f, footerText, false) + 8 else 0f)
            fun fitText(text: String, maxSize: Int, availableWidth: Float,
                        availableHeight: Float = Float.POSITIVE_INFINITY, maxLines: Int = 2): Pair<String, Float> {
                for (sp in maxSize downTo 14) {
                    val measured = measure(text, sp.toFloat(), availableWidth)
                    if (measured.lineCount <= maxLines && measured.height <= availableHeight * metrics.density) {
                        return text to sp.toFloat()
                    }
                }
                return context.getString(R.string.widget_open_short) to 14f
            }
            fun primary(text: String, reservedHeight: Float = 0f): String {
                val available = height - overhead() - reservedHeight - 2 / metrics.density
                val fitted = fitText(text, if (layout.size == WalletWidgetSize.COMPACT) 22 else 28,
                    textWidth, available, 1)
                views.setTextViewText(R.id.wallet_value, fitted.first)
                views.setTextViewTextSize(R.id.wallet_value, TypedValue.COMPLEX_UNIT_SP, fitted.second)
                return fitted.first
            }
            views.setInt(R.id.wallet_root, "setBackgroundResource", 0)
            val panelScale = minOf(0.5f, 180f / width)
            views.setImageViewBitmap(R.id.wallet_panel, WalletWidgetAppearance.panel(
                (width * panelScale).toInt(), (height * panelScale).toInt(), 14 * panelScale,
                color("surface", "#F8FAFC", "#000000"), color("outline", "#1FE2E8F0", "#26FFFFFF"), 0.4f * panelScale))
            val codePoint = appearance?.optJSONObject("icons")?.optInt(spec.id, 0) ?: 0
            views.setViewVisibility(R.id.wallet_icon, if (codePoint > 0) View.VISIBLE else View.GONE)
            if (codePoint > 0) views.setImageViewBitmap(R.id.wallet_icon,
                WalletWidgetAppearance.icon(context, codePoint, accent, (iconSize * metrics.density).toInt()))
            if (Build.VERSION.SDK_INT >= 31) {
                views.setViewLayoutWidth(R.id.wallet_icon, iconSize.toFloat(), TypedValue.COMPLEX_UNIT_DIP)
                views.setViewLayoutHeight(R.id.wallet_icon, iconSize.toFloat(), TypedValue.COMPLEX_UNIT_DIP)
            }
            views.setTextViewTextSize(R.id.wallet_title, TypedValue.COMPLEX_UNIT_SP, headingSize)
            fun textColor(target: RemoteViews, view: Int, light: String, night: String) {
                val resolved = when (light) {
                    "#182528" -> foreground
                    "#526368" -> secondary
                    "#A72D29" -> negative
                    "#246958" -> positive
                    else -> Color.parseColor(if (dark) night else light)
                }
                target.setTextColor(view, resolved)
            }
            views.setTextViewText(R.id.wallet_title, context.getString(spec.title))
            views.setViewVisibility(R.id.wallet_heading, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_title, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_value, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_rows, View.VISIBLE)
            views.setContentDescription(R.id.wallet_root, context.getString(spec.title))
            views.setContentDescription(R.id.wallet_value, null)
            views.setTextColor(R.id.wallet_title, secondary)
            views.setTextColor(R.id.wallet_value, foreground)
            views.setTextColor(R.id.wallet_summary, secondary)
            views.setTextColor(R.id.wallet_footer, secondary)
            for (view in listOf(R.id.wallet_title, R.id.wallet_summary, R.id.wallet_footer)) {
                textColor(views, view, "#526368", "#B3C0C3")
            }
            textColor(views, R.id.wallet_value, "#182528", "#F1F4F5")
            views.setViewVisibility(R.id.wallet_summary, if (layout.summary) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.wallet_footer, if (layout.footer) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.wallet_chart, View.GONE)
            views.setImageViewBitmap(R.id.wallet_chart, null)
            views.setContentDescription(R.id.wallet_chart, null)
            views.setViewVisibility(R.id.wallet_actions, View.GONE)
            if (!titleVisible) {
                views.setViewVisibility(R.id.wallet_heading, View.GONE)
            }
            views.removeAllViews(R.id.wallet_rows)
            views.setInt(R.id.wallet_value, "setMaxLines", 1)

            fun tap(view: Int, route: String, index: Int) {
                views.setOnClickPendingIntent(view, PendingIntent.getActivity(context, id * 32 + index,
                    WalletWidgets.routeIntent(context, route),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            }
            tap(R.id.wallet_root, spec.route, 0)
            val preferences = HomeWidgetPlugin.getData(context)
            val raw = preferences.getString("native_widgets_v2", null)
            val snapshot = try {
                if (raw == null) null else JSONObject(raw).also {
                    require(it.getInt("version") == 2)
                    require(it.getString("availability") in listOf("ready", "private", "signedOut", "loading", "error"))
                    if (it.getString("availability") == "ready") {
                        it.getLong("updatedAt")
                        val data = it.getJSONObject("widgets").getJSONObject(spec.id)
                        require(data.get("value") is String && data.get("summary") is String)
                        require(data.getString("status") in listOf("ready", "empty", "error"))
                        val rows = data.getJSONArray("rows")
                        for (i in 0 until rows.length()) {
                            val row = rows.getJSONObject(i)
                            require(row.get("label") is String && row.get("value") is String)
                            val route = row.optString("route", spec.route)
                            require(route.startsWith("/") && !route.startsWith("//"))
                            if (row.has("progress")) require(row.getDouble("progress").isFinite())
                        }
                        if (data.has("chart")) {
                            val chart = data.getJSONArray("chart")
                            for (i in 0 until chart.length()) require(chart.getDouble(i).isFinite())
                        }
                    }
                }
            } catch (error: org.json.JSONException) {
                android.util.Log.e("1WalletWidgets", "Invalid ${spec.id} snapshot: ${error.javaClass.simpleName}")
                JSONObject().put("availability", "error")
            } catch (error: IllegalArgumentException) {
                android.util.Log.e("1WalletWidgets", "Invalid ${spec.id} snapshot: ${error.javaClass.simpleName}")
                JSONObject().put("availability", "error")
            }
            val appLocked = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false)
            val availability = if (appLocked || (hiddenOverride ?: config.getBoolean("hidden_$id", false))) "private"
                else snapshot?.optString("availability", "loading") ?: "loading"
            val content = snapshot?.optJSONObject("widgets")?.optJSONObject(spec.id)
            val state = if (availability != "ready") availability else content?.optString("status", "error") ?: "error"
            val message = when (state) {
                "private" -> R.string.widget_private
                "signedOut" -> R.string.widget_signed_out
                "loading" -> R.string.widget_loading
                "error" -> R.string.widget_error
                else -> null
            }
            if (message != null) {
                val short = layout.size == WalletWidgetSize.COMPACT && fontScale > 1.3f
                val compactMessage = when (state) {
                    "private" -> R.string.widget_private_short
                    "signedOut" -> R.string.widget_sign_in_short
                    "error" -> R.string.widget_retry_short
                    else -> R.string.widget_open_short
                }
                primary(context.getString(if (short) compactMessage else message))
                views.setContentDescription(R.id.wallet_root,
                    context.getString(spec.title) + ", " + context.getString(message))
                views.setTextViewText(R.id.wallet_summary, context.getString(R.string.widget_open_app))
                views.setTextViewText(R.id.wallet_footer, context.getString(R.string.widget_open_app))
                return views
            }
            var value = content!!.getString("value")
            val summary = content.getString("summary")
            val rows = content.getJSONArray("rows")
            var tone = content.optString("tone")
            var accessibleSummary = summary
            if (!layout.summary && rows.length() > 0) {
                val first = rows.getJSONObject(0)
                val heading = when (spec.id) {
                    "recent" -> R.string.widget_recent_compact
                    "accounts" -> R.string.widget_account_compact
                    "account_groups" -> R.string.widget_group_compact
                    "top_categories" -> R.string.widget_category_compact
                    "tag_cloud" -> R.string.widget_tag_compact
                    else -> null
                }
                if (heading != null) {
                    titleText = context.getString(heading, first.getString("label"))
                    value = first.getString("value")
                    tone = first.optString("tone")
                    accessibleSummary = first.getString("label") + ", " + first.optString("detail")
                } else if (spec.id == "currency_values") {
                    titleText = first.optString("detail")
                }
            }
            val chart = content.optJSONArray("chart")
            val chartVisible = chart != null && layout.rows >= 2 && width >= 280
            var rowLimit = if (spec.id == "quick_actions") 0 else
                minOf(rows.length(), (layout.rows - if (chartVisible) 1 else 0).coerceAtLeast(0))
            val updated = snapshot.getLong("updatedAt")
            val stale = System.currentTimeMillis() - updated >= 24 * 60 * 60 * 1000L ||
                android.text.format.DateUtils.isToday(updated).not()
            titleVisible = height >= padding * 2 + 8 + headingHeight(titleText) + lineHeight(14f)
            views.setTextViewText(R.id.wallet_title, titleText)
            views.setViewVisibility(R.id.wallet_title, if (titleVisible) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.wallet_heading, if (titleVisible) View.VISIBLE else View.GONE)
            summaryText = if (stale && layout.summary) context.getString(R.string.widget_stale_short) else summary
            val stamp = android.text.format.DateFormat.getTimeFormat(context).format(Date(updated))
            footerText = context.getString(if (stale) R.string.widget_stale else R.string.widget_updated, stamp)
            val rowWidth = if (width < 280) textWidth else (textWidth - 8) / 2
            val fittedRows = (0 until rowLimit).map { fitText(rows.getJSONObject(it).getString("value"), 16, rowWidth) }
            val rowHeights = fittedRows.mapIndexed { index, fitted ->
                val row = rows.getJSONObject(index)
                val label = measure(row.getString("label"), 14f, rowWidth, 1, false).height / metrics.density
                val detail = row.optString("detail").let {
                    if (it.isEmpty()) 0f else measure(it, 12f, rowWidth, 1, false).height / metrics.density + 3
                }
                val amount = measure(fitted.first, fitted.second, rowWidth).height / metrics.density
                maxOf(48f, (if (width < 280) label + 3 + amount + detail else maxOf(label + detail, amount)) +
                    12 + (if (row.has("progress")) 9 else 0)) + 2 / metrics.density
            }
            fun reserved(): Float = rowHeights.take(rowLimit).sum() + if (chartVisible) 46f else 0f
            while (rowLimit > 0 && overhead() + lineHeight(14f) + reserved() > height) rowLimit--
            val reservedHeight = reserved()
            val compactStale = stale && !layout.summary && spec.id != "quick_actions"
            val staleLabel = context.getString(R.string.widget_stale_compact)
            val displayed = primary(if (compactStale) "$value · $staleLabel" else value, reservedHeight)
            if (compactStale && displayed == context.getString(R.string.widget_open_short)) {
                primary(staleLabel, reservedHeight)
            }
            views.setContentDescription(R.id.wallet_value, value)
            views.setContentDescription(R.id.wallet_root,
                context.getString(spec.title) + ", " + accessibleSummary + ", " + value)
            views.setTextViewText(R.id.wallet_summary, summary)
            if (tone == "negative") textColor(views, R.id.wallet_value, "#A72D29", "#FFB4AB")
            else if (tone == "positive") views.setTextColor(R.id.wallet_value, positive)
            else if (spec.id in listOf("safe", "savings_rate", "cash_burn_runway", "no_spend_streak"))
                views.setTextColor(R.id.wallet_value, accent)
            views.setTextViewText(R.id.wallet_footer, footerText)
            if (stale) {
                views.setContentDescription(R.id.wallet_root,
                    context.getString(spec.title) + ", " + accessibleSummary + ", " + value + ", " + context.getString(R.string.widget_stale_short))
                views.setContentDescription(R.id.wallet_value,
                    value + ", " + context.getString(R.string.widget_stale_short))
            }
            if (stale && layout.summary) {
                views.setTextViewText(R.id.wallet_summary, context.getString(R.string.widget_stale_short))
            }
            if (chartVisible) {
                val bitmap = Bitmap.createBitmap(520, 72, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(bitmap)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = accent; strokeWidth = 4f; style = Paint.Style.STROKE
                    strokeJoin = Paint.Join.ROUND; strokeCap = Paint.Cap.ROUND
                }
                val path = Path()
                for (i in 0 until chart!!.length()) {
                    val x = 4f + i * 512f / (chart.length() - 1).coerceAtLeast(1)
                    val y = 66f - chart.getDouble(i).toFloat().coerceIn(0f, 1f) * 60
                    if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                canvas.drawPath(path, paint)
                views.setImageViewBitmap(R.id.wallet_chart, bitmap)
                views.setViewVisibility(R.id.wallet_chart, View.VISIBLE)
                views.setContentDescription(R.id.wallet_chart, summary)
            }
            for (i in 0 until minOf(rowLimit, rows.length())) {
                val row = rows.getJSONObject(i)
                val child = RemoteViews(context.packageName,
                    if (width < 280) R.layout.wallet_widget_row_narrow else R.layout.wallet_widget_row)
                child.setTextViewText(R.id.wallet_row_label, row.getString("label"))
                val rowValue = row.getString("value")
                val fittedRow = fittedRows[i]
                child.setTextViewText(R.id.wallet_row_value, fittedRow.first)
                child.setTextViewTextSize(R.id.wallet_row_value, TypedValue.COMPLEX_UNIT_SP, fittedRow.second)
                child.setTextViewText(R.id.wallet_row_detail, row.optString("detail"))
                child.setViewVisibility(R.id.wallet_row_detail,
                    if (row.optString("detail").isEmpty()) View.GONE else View.VISIBLE)
                child.setTextColor(R.id.wallet_row_label, foreground)
                child.setTextColor(R.id.wallet_row_detail, secondary)
                child.setTextColor(R.id.wallet_row_value, when (row.optString("tone")) {
                    "negative" -> negative; "positive" -> positive; else -> foreground
                })
                textColor(child, R.id.wallet_row_label, "#182528", "#F1F4F5")
                textColor(child, R.id.wallet_row_detail, "#526368", "#B3C0C3")
                when (row.optString("tone")) {
                    "negative" -> textColor(child, R.id.wallet_row_value, "#A72D29", "#FFB4AB")
                    "positive" -> textColor(child, R.id.wallet_row_value, "#246958", "#90D3C4")
                    else -> textColor(child, R.id.wallet_row_value, "#182528", "#F1F4F5")
                }
                child.setContentDescription(R.id.wallet_row_root,
                    "${row.getString("label")}, ${row.getString("value")}, ${row.optString("detail")}")
                val route = row.optString("route", spec.route)
                child.setOnClickPendingIntent(R.id.wallet_row_root,
                    PendingIntent.getActivity(context, id * 32 + i + 1,
                        WalletWidgets.routeIntent(context, route),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                child.setViewVisibility(R.id.wallet_row_progress, if (row.has("progress")) View.VISIBLE else View.GONE)
                if (row.has("progress")) child.setProgressBar(R.id.wallet_row_progress, 100,
                    (row.getDouble("progress") * 100).toInt(), false)
                if (Build.VERSION.SDK_INT >= 31) {
                    child.setColorStateList(R.id.wallet_row_progress, "setProgressTintList",
                        android.content.res.ColorStateList.valueOf(accent))
                    child.setColorStateList(R.id.wallet_row_progress, "setProgressBackgroundTintList",
                        android.content.res.ColorStateList.valueOf(accent and 0x00FFFFFF or 0x29000000))
                }
                views.addView(R.id.wallet_rows, child)
            }
            if (spec.id == "quick_actions") {
                val quickTitle = titleVisible && height >= padding * 2 + 8 + headingHeight(titleText) + 48
                if (!quickTitle) {
                    views.setViewVisibility(R.id.wallet_heading, View.GONE)
                }
                views.setViewVisibility(R.id.wallet_rows, View.GONE)
                views.setViewVisibility(R.id.wallet_actions, View.VISIBLE)
                views.setViewVisibility(R.id.wallet_value, View.GONE)
                views.setViewVisibility(R.id.wallet_summary, View.GONE)
                views.setTextColor(R.id.wallet_add, foreground)
                views.setTextColor(R.id.wallet_scan, foreground)
                views.setTextColor(R.id.wallet_income, foreground)
                for (view in listOf(R.id.wallet_add, R.id.wallet_scan, R.id.wallet_income)) {
                    views.setTextColor(view, accent)
                    if (Build.VERSION.SDK_INT >= 31) views.setColorStateList(view, "setBackgroundTintList",
                        android.content.res.ColorStateList.valueOf(accent and 0x00FFFFFF or 0x29000000))
                }
                tap(R.id.wallet_add, "/add?type=expense", 10)
                tap(R.id.wallet_income, "/add?type=income", 11)
                tap(R.id.wallet_scan, "/add?scan=1", 12)
                textPaint.textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 14f, metrics)
                val actionWidth = maxOf(48f, listOf(R.string.widget_add, R.string.widget_income, R.string.widget_scan)
                    .maxOf { textPaint.measureText(context.getString(it)) } / metrics.density + 12)
                val incomeVisible = width >= 280 && textWidth >= actionWidth * 3 + 16
                val scanVisible = textWidth >= actionWidth * 2 + 8
                views.setViewVisibility(R.id.wallet_income, if (incomeVisible) View.VISIBLE else View.GONE)
                views.setViewVisibility(R.id.wallet_scan, if (scanVisible) View.VISIBLE else View.GONE)
                val overhead = padding * 2 + 8 + 48 + (if (quickTitle) headingHeight(titleText) else 0f) +
                    (if (layout.footer) lineHeight(12f) + 8 else 0f)
                val capacity = ((height - overhead) / 56).toInt().coerceAtLeast(0)
                val extras = buildList {
                    if (!incomeVisible) add(Triple(R.string.widget_income, "/add?type=income", 11))
                    if (!scanVisible) add(Triple(R.string.widget_scan, "/add?scan=1", 12))
                    add(Triple(R.string.widget_title_review, "/review", 13))
                }.take(capacity)
                views.removeAllViews(R.id.wallet_rows)
                views.setViewVisibility(R.id.wallet_rows, if (extras.isEmpty()) View.GONE else View.VISIBLE)
                for ((label, route, code) in extras) {
                    val action = RemoteViews(context.packageName, R.layout.wallet_widget_action_row)
                    action.setTextViewText(R.id.wallet_row_label, context.getString(label))
                    action.setTextColor(R.id.wallet_row_label, accent)
                    if (Build.VERSION.SDK_INT >= 31) action.setColorStateList(
                        R.id.wallet_row_root, "setBackgroundTintList",
                        android.content.res.ColorStateList.valueOf(accent and 0x00FFFFFF or 0x29000000))
                    action.setOnClickPendingIntent(R.id.wallet_row_root, PendingIntent.getActivity(context,
                        id * 32 + code, WalletWidgets.routeIntent(context, route),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                    views.addView(R.id.wallet_rows, action)
                }
            }
            return views
        }

        fun removeLegacyBitmaps(context: Context) {
            val preferences = HomeWidgetPlugin.getData(context)
            val editor = preferences.edit()
            for ((key, value) in preferences.all) {
                if (key.startsWith("widget_") && key.endsWith("_bitmap")) {
                    if (value is String) {
                        try {
                            val file = File(value).canonicalFile
                            if (file.path.startsWith(context.filesDir.canonicalPath + File.separator) ||
                                file.path.startsWith(context.cacheDir.canonicalPath + File.separator)) {
                                if (file.isFile && !file.delete()) android.util.Log.w("1WalletWidgets", "Could not remove legacy bitmap")
                            }
                        } catch (error: java.io.IOException) {
                            android.util.Log.e("1WalletWidgets", "Legacy bitmap cleanup failed", error)
                        } catch (error: SecurityException) {
                            android.util.Log.e("1WalletWidgets", "Legacy bitmap cleanup denied", error)
                        }

                    }
                    editor.remove(key)
                }
            }
            editor.apply()
        }
    }
}
