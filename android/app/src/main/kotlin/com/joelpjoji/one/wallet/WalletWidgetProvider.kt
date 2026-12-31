package com.joelpjoji.one.wallet

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Date
import java.util.concurrent.Executors

data class WalletWidgetSpec(
    val id: String,
    val title: Int,
    val route: String,
    val defaultAccent: Boolean = false,
)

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
        "SafeSpendWidgetProvider" to WalletWidgetSpec("safe", R.string.widget_title_safe, "/home", defaultAccent = true),
        "UpcomingWidgetProvider" to WalletWidgetSpec("upcoming", R.string.widget_title_upcoming, "/recurring"),
        "CalendarWidgetProvider" to WalletWidgetSpec("calendar", R.string.widget_title_calendar, "/calendar"),
        "AccountsWidgetProvider" to WalletWidgetSpec("accounts", R.string.widget_title_accounts, "/accounts"),
        "BalanceTrendWidgetProvider" to WalletWidgetSpec("balance_trend", R.string.widget_title_trend, "/home"),
        "TopCategoriesWidgetProvider" to WalletWidgetSpec("top_categories", R.string.widget_title_categories, "/categories"),
        "CurrencyValuesWidgetProvider" to WalletWidgetSpec("currency_values", R.string.widget_title_currencies, "/currencies"),
        "AccountGroupsWidgetProvider" to WalletWidgetSpec("account_groups", R.string.widget_title_groups, "/accounts"),
        "CreditUtilizationWidgetProvider" to WalletWidgetSpec("credit_utilization", R.string.widget_title_credit, "/accounts"),
        "SavingsRateWidgetProvider" to WalletWidgetSpec("savings_rate", R.string.widget_title_savings, "/home", defaultAccent = true),
        "TagCloudWidgetProvider" to WalletWidgetSpec("tag_cloud", R.string.widget_title_tags, "/?tab=1"),
        "NoSpendStreakWidgetProvider" to WalletWidgetSpec("no_spend_streak", R.string.widget_title_streak, "/home", defaultAccent = true),
        "WeekendWeekdayWidgetProvider" to WalletWidgetSpec("weekend_weekday", R.string.widget_title_weekend, "/home"),
        "PendingReviewWidgetProvider" to WalletWidgetSpec("pending_review", R.string.widget_title_review, "/review"),
    )

    fun refresh(context: Context) {
        try {
            val manager = AppWidgetManager.getInstance(context)
            for (name in specs.keys) {
                try {
                    val component = ComponentName(context.packageName, "${context.packageName}.$name")
                    val ids = manager.getAppWidgetIds(component)
                    if (ids.isNotEmpty()) {
                        context.sendBroadcast(
                            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                                .setComponent(component)
                                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids),
                        )
                    }
                } catch (error: Throwable) {
                    android.util.Log.w("1WalletWidgets", "Refresh failed for $name: ${error.javaClass.simpleName}")
                }
            }
        } catch (error: Throwable) {
            android.util.Log.w("1WalletWidgets", "Widget refresh skipped: ${error.javaClass.simpleName}")
        }
    }

    fun routeIntent(context: Context, route: String): Intent {
        require(route.startsWith("/") && !route.startsWith("//"))
        return Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse("onewallet://app$route")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            InternalRouteToken.attach(context, this)
        }
    }
}

enum class WalletWidgetSize { COMPACT, MEDIUM, WIDE, LARGE }

data class WalletWidgetLayout(
    val size: WalletWidgetSize,
    val rows: Int,
    val summary: Boolean,
    val footer: Boolean,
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
            val rowHeight = if (width < 280) 58 * scale else 36 * scale
            val summary = height >= 122 * scale
            val footer = false
            val overhead = 78 * scale +
                (if (summary) 18 * scale else 0f)
            val rows = ((height - overhead) / rowHeight).toInt().coerceIn(0, 8)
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
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) = dispatch { update(context, manager, id) }

    private fun dispatch(action: () -> Unit) {
        val pending = goAsync()
        if (pending == null) {
            try {
                action()
            } catch (error: Throwable) {
                android.util.Log.e("1WalletWidgets", "Widget update failed: ${error.javaClass.simpleName}", error)
            }
        } else {
            WalletWidgets.background {
                try {
                    action()
                } catch (error: Throwable) {
                    android.util.Log.e("1WalletWidgets", "Widget update failed: ${error.javaClass.simpleName}", error)
                } finally {
                    try {
                        pending.finish()
                    } catch (e: Exception) {
                        android.util.Log.w("1WalletWidgets", "pending.finish() failed: ${e.javaClass.simpleName}")
                    }
                }
            }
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
            editor.putBoolean(
                "hidden_$id",
                if (old != null && config.contains("hidden_$old")) config.getBoolean("hidden_$old", true) else true,
            )
            editor.putString(
                "theme_$id",
                if (old != null) config.getString("theme_$old", "app") else "app",
            )
        }
        for (old in oldIds) {
            if (old !in newIds) {
                editor.remove("hidden_$old")
                editor.remove("theme_$old")
            }
        }
        editor.apply()
        val manager = AppWidgetManager.getInstance(context)
        for (id in newIds) {
            manager.updateAppWidgetOptions(
                id,
                Bundle().apply { putBoolean(AppWidgetManager.OPTION_APPWIDGET_RESTORE_COMPLETED, true) },
            )
        }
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
        val privacy = device.getBoolean("flutter.one_wallet.device.privacy_mode.v1", false)
        val hidden = config.getBoolean("hidden_$id", false)
        val theme = config.getString("theme_$id", "app")
        fun publish(views: RemoteViews) {
            if (revision != preferences.getString("native_widgets_v2", null) ||
                locked != device.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false) ||
                privacy != device.getBoolean("flutter.one_wallet.device.privacy_mode.v1", false) ||
                hidden != config.getBoolean("hidden_$id", false) ||
                theme != config.getString("theme_$id", "app")
            ) return
            try {
                manager.updateAppWidget(id, views)
            } catch (error: Throwable) {
                android.util.Log.e("1WalletWidgets", "updateAppWidget failed: ${error.javaClass.simpleName}", error)
            }
        }
        val options = manager.getAppWidgetOptions(id)
        val scale = context.resources.configuration.fontScale
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val sizes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                options.getParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
            } else {
                @Suppress("DEPRECATION")
                options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            }
            if (!sizes.isNullOrEmpty()) {
                // Cap to 2 responsive sizes to stay safely inside Binder IPC
                // bitmap limits on large 600dp widgets.
                publish(
                    RemoteViews(
                        sizes.take(2).associateWith {
                            render(context, spec, id, it.width, it.height, scale)
                        },
                    ),
                )
                return
            }
        }
        val portrait = render(
            context, spec, id,
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 300).toFloat(),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 180).toFloat(),
            scale,
        )
        val landscape = render(
            context, spec, id,
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 300).toFloat(),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 180).toFloat(),
            scale,
        )
        publish(RemoteViews(landscape, portrait))
    }

    companion object {
        private const val FALLBACK_ICON_BALANCE = 0xe850

        internal fun resolveRowToneColor(
            specId: String,
            explicitColor: Int,
            rowTone: String,
            positive: Int,
            negative: Int,
            accent: Int,
        ): Int = when {
            specId in listOf("top_categories", "account_groups") && rowTone == "positive" -> positive
            specId in listOf("top_categories", "account_groups") && rowTone == "negative" -> negative
            explicitColor != 0 -> explicitColor
            rowTone == "positive" -> positive
            rowTone == "negative" -> negative
            else -> accent
        }

        fun render(
            context: Context,
            spec: WalletWidgetSpec,
            id: Int,
            width: Float,
            height: Float,
            fontScale: Float,
            themeOverride: String? = null,
            hiddenOverride: Boolean? = null,
        ): RemoteViews {
            val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
            val saved = HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)
            val appearance = try {
                saved?.let { JSONObject(it).optJSONObject("appearance") }
            } catch (_: org.json.JSONException) {
                android.util.Log.w("1WalletWidgets", "Invalid appearance snapshot")
                null
            }
            val appThemeMode = appearance?.optString("themeMode", "")?.takeIf { it.isNotEmpty() }
            // "app" (also passed by the config preview) means follow the app's theme.
            val requestedTheme = themeOverride ?: config.getString("theme_$id", null)
            val widgetTheme = requestedTheme?.takeIf { it.isNotEmpty() && it != "app" }
            val theme = widgetTheme ?: appThemeMode ?: "system"
            val isAmoled = theme == "amoled"
            val dark = isAmoled || theme == "dark" || (
                theme == "system" &&
                    context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
                )
            val palette = appearance?.optJSONObject(if (dark) "dark" else "light")
            fun color(name: String, light: String, night: String): Int =
                WalletWidgetAppearance.color(palette, name, if (dark) night else light)

            val surfaceColor = when {
                isAmoled -> color("surface", "#FFFFFF", "#0A0B0E")
                dark -> color("surface", "#FFFFFF", "#121418")
                else -> color("surface", "#FFFFFF", "#121418")
            }
            val outlineColor = when {
                isAmoled -> color("outline", "#1A0F172A", "#24FFFFFF")
                dark -> color("outline", "#1A0F172A", "#22FFFFFF")
                else -> color("outline", "#1A0F172A", "#22FFFFFF")
            }
            val outlineStrokeDp = palette?.optDouble("outlineThickness", 0.5)
                ?.takeIf { !it.isNaN() && !it.isInfinite() && it >= 0.0 && it <= 3.0 }
                ?.toFloat() ?: 0.5f
            val foreground = color("foreground", "#0F172A", "#F1F5F9")
            val secondary = color("secondary", "#64748B", "#94A3B8")
            val accent = color("primary", "#FA233B", "#FFB2B9")
            val positive = color("positive", "#137A3A", "#8ED99F")
            val negative = color("negative", "#BA1A1A", "#FFB4AB")

            val layout = WalletWidgetLayout.select(width, height, fontScale)
            val views = RemoteViews(context.packageName, R.layout.wallet_widget)
            val metrics = context.resources.displayMetrics
            val padding = if (layout.size == WalletWidgetSize.COMPACT) 12f else 14f
            val paddingPx = (padding * metrics.density).toInt()
            views.setViewPadding(R.id.wallet_content, paddingPx, paddingPx, paddingPx, paddingPx)

            val headingSize = if (layout.size == WalletWidgetSize.COMPACT) 13f else 14f
            val iconSize = when {
                layout.size == WalletWidgetSize.COMPACT || Build.VERSION.SDK_INT < 31 -> 22
                else -> 30
            }
            val textWidth = (width - padding * 2f).coerceAtLeast(40f)
            val boldFace = WalletWidgetAppearance.font(context, true)
            val regularFace = WalletWidgetAppearance.font(context, false)

            fun measure(
                text: String,
                sp: Float,
                availableWidth: Float = textWidth,
                maxLines: Int = Int.MAX_VALUE,
                bold: Boolean = true,
                tabular: Boolean = false,
            ): StaticLayout {
                val paint = TextPaint().apply {
                    typeface = if (bold) boldFace else regularFace
                    textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, metrics)
                    if (tabular) {
                        fontFeatureSettings = "tnum"
                        letterSpacing = -0.025f
                    }
                }
                val builder = StaticLayout.Builder.obtain(
                    text, 0, text.length, paint,
                    (availableWidth * metrics.density).toInt().coerceAtLeast(1),
                )
                    .setIncludePad(false)
                    .setMaxLines(maxLines)
                    .setBreakStrategy(android.graphics.text.LineBreaker.BREAK_STRATEGY_SIMPLE)
                if (maxLines == 1) builder.setEllipsize(TextUtils.TruncateAt.END)
                if (Build.VERSION.SDK_INT >= 28) builder.setUseLineSpacingFromFallbacks(true)
                return builder.build()
            }

            fun lineHeight(sp: Float, text: String = "Ag", bold: Boolean = true): Float =
                measure(text, sp, maxLines = 1, bold = bold).height / metrics.density

            fun textWidthDp(text: String, sp: Float, bold: Boolean = true): Float {
                val paint = TextPaint().apply {
                    typeface = if (bold) boldFace else regularFace
                    textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, metrics)
                }
                return paint.measureText(text) / metrics.density
            }

            fun headingHeight(text: String): Float = maxOf(iconSize.toFloat(), lineHeight(headingSize, text, true))

            fun fitText(
                text: String,
                maxSize: Int,
                availableWidth: Float,
                availableHeight: Float = Float.POSITIVE_INFINITY,
                maxLines: Int = 2,
                tabular: Boolean = false,
            ): Pair<String, Float> {
                val safeWidth = (availableWidth - if (tabular) 6f else 2f).coerceAtLeast(36f)
                for (sp in maxSize downTo 14) {
                    val measured = measure(text, sp.toFloat(), safeWidth, maxLines, true, tabular)
                    val textFits = measured.lineCount <= maxLines &&
                        measured.height <= availableHeight * metrics.density &&
                        (maxLines != 1 || measured.getEllipsisCount(0) == 0)
                    if (textFits) {
                        return text to sp.toFloat()
                    }
                }
                return context.getString(R.string.widget_open_short) to 14f
            }

            // Reset every optional slot so host reapply() never retains stale state.
            views.setInt(R.id.wallet_root, "setBackgroundResource", 0)
            val panelScale = minOf(0.75f, 240f / width.coerceAtLeast(1f))
            views.setImageViewBitmap(
                R.id.wallet_panel,
                WalletWidgetAppearance.panel(
                    (width * panelScale).toInt().coerceAtLeast(2),
                    (height * panelScale).toInt().coerceAtLeast(2),
                    14f * panelScale,
                    surfaceColor,
                    outlineColor,
                    outlineStrokeDp * panelScale,
                    dark = dark,
                ),
            )

            val codePoint = appearance?.optJSONObject("icons")?.optInt(spec.id, 0) ?: 0
            views.setViewVisibility(R.id.wallet_icon, if (codePoint > 0) View.VISIBLE else View.GONE)
            if (codePoint > 0) {
                views.setImageViewBitmap(
                    R.id.wallet_icon,
                    WalletWidgetAppearance.icon(context, codePoint, accent, (iconSize * metrics.density).toInt()),
                )
            }
            if (Build.VERSION.SDK_INT >= 31) {
                views.setViewLayoutWidth(R.id.wallet_icon, iconSize.toFloat(), TypedValue.COMPLEX_UNIT_DIP)
                views.setViewLayoutHeight(R.id.wallet_icon, iconSize.toFloat(), TypedValue.COMPLEX_UNIT_DIP)
            }

            views.setViewVisibility(R.id.wallet_heading, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_title, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_subtitle, View.GONE)
            views.setTextViewText(R.id.wallet_subtitle, "")
            views.setViewVisibility(R.id.wallet_period_pill, View.GONE)
            views.setTextViewText(R.id.wallet_period_pill, "")
            views.setViewVisibility(R.id.wallet_kicker, View.GONE)
            views.setTextViewText(R.id.wallet_kicker, "")
            views.setViewVisibility(R.id.wallet_hero_row, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_value, View.VISIBLE)
            views.setViewVisibility(R.id.wallet_badge, View.GONE)
            views.setTextViewText(R.id.wallet_badge, "")
            views.setViewVisibility(R.id.wallet_summary, if (layout.summary) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.wallet_chips_img, View.GONE)
            views.setImageViewBitmap(R.id.wallet_chips_img, null)
            views.setViewVisibility(R.id.wallet_chips, View.GONE)
            views.setTextViewText(R.id.wallet_chips, "")
            views.setTextColor(R.id.wallet_chips, secondary)
            views.setViewVisibility(R.id.wallet_progress_meta, View.GONE)
            views.setTextViewText(R.id.wallet_progress_left, "")
            views.setTextViewText(R.id.wallet_progress_right, "")
            views.setViewVisibility(R.id.wallet_hero_progress, View.GONE)
            views.setImageViewBitmap(R.id.wallet_hero_progress, null)
            views.setViewVisibility(R.id.wallet_pair, View.GONE)
            views.setImageViewBitmap(R.id.wallet_pair_left_bg, null)
            views.setImageViewBitmap(R.id.wallet_pair_right_bg, null)
            views.setViewVisibility(R.id.wallet_chart, View.GONE)
            views.setImageViewBitmap(R.id.wallet_chart, null)
            views.setContentDescription(R.id.wallet_chart, null)
            views.setViewVisibility(R.id.wallet_rows, View.VISIBLE)
            views.removeAllViews(R.id.wallet_rows)
            views.setViewVisibility(R.id.wallet_actions, View.GONE)
            views.setViewVisibility(R.id.wallet_footer, View.GONE)
            views.setInt(R.id.wallet_value, "setMaxLines", 1)

            views.setTextViewTextSize(R.id.wallet_title, TypedValue.COMPLEX_UNIT_SP, headingSize)
            views.setTextViewText(R.id.wallet_title, context.getString(spec.title))
            // Mirror Flutter HomeWidgetCard: crisp onSurface title (Balance uses onSurfaceVariant).
            views.setTextColor(R.id.wallet_title, if (spec.id == "balance") secondary else foreground)
            views.setTextColor(R.id.wallet_subtitle, secondary)
            views.setTextColor(R.id.wallet_kicker, secondary)
            views.setTextColor(R.id.wallet_progress_left, secondary)
            views.setTextColor(R.id.wallet_progress_right, positive)
            views.setTextColor(R.id.wallet_period_pill, accent)
            views.setTextColor(R.id.wallet_value, foreground)
            views.setTextColor(R.id.wallet_badge, accent)
            views.setTextColor(R.id.wallet_summary, secondary)
            views.setTextColor(R.id.wallet_footer, secondary)
            views.setContentDescription(R.id.wallet_root, context.getString(spec.title))
            views.setContentDescription(R.id.wallet_value, null)

            if (Build.VERSION.SDK_INT >= 31) {
                // Exact mirror of Flutter HomeBalancePill: primary @ 28% dark / 16% light, no outline.
                views.setColorStateList(
                    R.id.wallet_period_pill,
                    "setBackgroundTintList",
                    ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(accent, if (dark) 0x47 else 0x29)),
                )
            }

            fun tap(view: Int, route: String, index: Int) {
                views.setOnClickPendingIntent(
                    view,
                    PendingIntent.getActivity(
                        context,
                        id * 32 + index,
                        WalletWidgets.routeIntent(context, route),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
            }
            tap(R.id.wallet_root, spec.route, 0)

            var titleText = context.getString(spec.title)
            var summaryText = context.getString(R.string.widget_open_app)
            var footerText = summaryText
            var titleVisible = height >= padding * 2 + 8 + headingHeight(titleText) + lineHeight(14f)

            var periodShown = false
            var badgeShown = false
            var subtitleVisible = false
            var kickerVisible = false
            var summaryVisible = layout.summary
            var progressMetaVisible = false
            var badgeWidthReserved = 0f
            var heroProgressVisible = false
            var chipsVisible = false
            var chipsImgVisible = false
            var pairVisible = false
            var chartVisible = false
            var chartHeightDp = 96f
            var staleFooterVisible = false
            var pairHeight = 0f

            fun headingTotalHeight(text: String): Float = maxOf(
                iconSize.toFloat(),
                lineHeight(headingSize, text, true) + (if (subtitleVisible) lineHeight(11f, "Ag", false) + 2f else 0f),
            )

            fun overhead(): Float = padding * 2 + 4 +
                (if (titleVisible) headingTotalHeight(titleText) else 0f) +
                (if (kickerVisible) lineHeight(11f, "Ag", true) + 6f else 0f) +
                (if (summaryVisible) lineHeight(12f, summaryText, false) + 4 else 0f) +
                (if (chipsImgVisible) 28f else if (chipsVisible) lineHeight(11f, "Ag", true) + 4 else 0f) +
                (if (progressMetaVisible) lineHeight(11f, "Ag", true) + 8f else 0f) +
                (if (heroProgressVisible) 15f else 0f) +
                (if (pairVisible) pairHeight + 10f else 0f) +
                (if (chartVisible) chartHeightDp + 8f else 0f) +
                (if (staleFooterVisible) lineHeight(11f, footerText, false) + 6 else 0f)

            fun applyPrimary(text: String, reservedHeight: Float = 0f): String {
                val available = height - overhead() - reservedHeight - 2f / metrics.density
                val maxSp = if (layout.size == WalletWidgetSize.COMPACT) 22 else 28
                val availW = (textWidth - badgeWidthReserved).coerceAtLeast(48f)
                val fitted = fitText(text, maxSp, availW, available, 1, tabular = true)
                views.setTextViewText(R.id.wallet_value, fitted.first)
                views.setTextViewTextSize(R.id.wallet_value, TypedValue.COMPLEX_UNIT_SP, fitted.second)
                return fitted.first
            }

            if (!titleVisible) {
                views.setViewVisibility(R.id.wallet_heading, View.GONE)
            }

            // Parse and strictly validate snapshot payload.
            val preferences = HomeWidgetPlugin.getData(context)
            val raw = preferences.getString("native_widgets_v2", null)
            val snapshot = try {
                if (raw == null) {
                    null
                } else {
                    JSONObject(raw).also {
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
                }
            } catch (error: org.json.JSONException) {
                android.util.Log.e("1WalletWidgets", "Invalid ${spec.id} snapshot: ${error.javaClass.simpleName}")
                JSONObject().put("availability", "error")
            } catch (error: IllegalArgumentException) {
                android.util.Log.e("1WalletWidgets", "Invalid ${spec.id} snapshot: ${error.javaClass.simpleName}")
                JSONObject().put("availability", "error")
            }

            val devicePrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val appLocked = devicePrefs.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false)
            val privacyEnabled = devicePrefs.getBoolean("flutter.one_wallet.device.privacy_mode.v1", false)
            val availability = if (appLocked || privacyEnabled || (hiddenOverride ?: config.getBoolean("hidden_$id", false))) {
                "private"
            } else {
                snapshot?.optString("availability", "loading") ?: "loading"
            }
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
                applyPrimary(context.getString(if (short) compactMessage else message))
                views.setContentDescription(
                    R.id.wallet_root,
                    context.getString(spec.title) + ", " + context.getString(message),
                )
                views.setTextViewText(R.id.wallet_summary, context.getString(R.string.widget_open_app))
                views.setTextViewText(R.id.wallet_footer, context.getString(R.string.widget_open_app))
                return views
            }

            var value = content!!.getString("value")
            val summary = content.getString("summary")
            val rows = content.getJSONArray("rows")
            var tone = content.optString("tone")
            var accessibleSummary = summary
            val period = content.optString("period", "")
            val badge = content.optString("badge", "")
            val kicker = content.optString("kicker", "")
            val headerSubtitle = content.optString("subtitle", "")
            val progressMeta = content.optJSONObject("progressMeta")
            val chartMeta = content.optJSONObject("chartMeta")
            val barsArray = content.optJSONArray("bars")
            val barsMaxLabel = content.optString("barsMaxLabel", "").takeIf { it.isNotEmpty() }
            val splitPct = if (content.has("splitPct") && !content.isNull("splitPct")) {
                val sp = content.optDouble("splitPct", Double.NaN)
                if (sp.isFinite()) sp.toFloat().coerceIn(0f, 1f) else null
            } else {
                null
            }
            val heroProgress = if (content.has("progress") && !content.isNull("progress")) {
                val p = content.optDouble("progress", Double.NaN)
                if (p.isFinite()) p.toFloat().coerceIn(0f, 1f) else null
            } else {
                null
            }
            val pairArray = content.optJSONArray("pair")
            val chipsArray = content.optJSONArray("chips")
            val daysArray = content.optJSONArray("days")
            val chartArray = content.optJSONArray("chart")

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

            val updated = snapshot.getLong("updatedAt")
            val stale = System.currentTimeMillis() - updated >= 24 * 60 * 60 * 1000L ||
                !android.text.format.DateUtils.isToday(updated)

            titleVisible = height >= padding * 2 + 8 + headingHeight(titleText) + lineHeight(14f)
            views.setTextViewText(R.id.wallet_title, titleText)
            views.setViewVisibility(R.id.wallet_title, if (titleVisible) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.wallet_heading, if (titleVisible) View.VISIBLE else View.GONE)

            // Period pill on wide/medium headers when it fits cleanly next to title.
            if (titleVisible && period.isNotEmpty() && !stale && width >= 250 && fontScale <= 1.35f) {
                val neededTitleW = textWidthDp(titleText, headingSize, true)
                val pillW = textWidthDp(period, 11f, true) + 16f
                val iconW = if (codePoint > 0) iconSize + 8f else 0f
                if (iconW + neededTitleW + 12f + pillW <= textWidth) {
                    views.setTextViewText(R.id.wallet_period_pill, period)
                    views.setViewVisibility(R.id.wallet_period_pill, View.VISIBLE)
                    periodShown = true
                }
            }

            // Mirror Flutter HomeWidgetCard: subtitle directly under the title next to the icon badge.
            if (titleVisible && headerSubtitle.isNotEmpty() && !stale && spec.id != "quick_actions" &&
                layout.summary && width >= 240 && height >= 165 * fontScale.coerceAtLeast(1f)
            ) {
                views.setTextViewText(R.id.wallet_subtitle, headerSubtitle)
                views.setViewVisibility(R.id.wallet_subtitle, View.VISIBLE)
                subtitleVisible = true
                // Avoid duplicating the subtitle under the hero KPI when already shown in the header.
                summaryVisible = false
                views.setViewVisibility(R.id.wallet_summary, View.GONE)
            }

            // Subtle eyebrow kicker above the hero KPI (e.g. "Today's allowance", "Net worth").
            if (kicker.isNotEmpty() && !stale && spec.id != "quick_actions" &&
                layout.summary && width >= 240 && height >= 172 * fontScale.coerceAtLeast(1f)
            ) {
                views.setTextViewText(R.id.wallet_kicker, kicker)
                views.setViewVisibility(R.id.wallet_kicker, View.VISIBLE)
                kickerVisible = true
            }

            // Hero badge pill next to primary KPI on medium/wide/large cards.
            if (badge.isNotEmpty() && !stale && spec.id != "quick_actions" && width >= 260 && fontScale <= 1.35f) {
                val pillW = textWidthDp(badge, 11f, true) + 24f
                val valueW = textWidthDp(value, 22f, true)
                if (valueW + pillW <= textWidth) {
                    val badgeColor = when (tone) {
                        "positive" -> positive
                        "negative" -> negative
                        else -> accent
                    }
                    views.setTextViewText(R.id.wallet_badge, badge)
                    views.setTextColor(R.id.wallet_badge, badgeColor)
                    if (Build.VERSION.SDK_INT >= 31) {
                        views.setColorStateList(
                            R.id.wallet_badge,
                            "setBackgroundTintList",
                            ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(badgeColor, if (dark) 0x29 else 0x1A)),
                        )
                    }
                    views.setViewVisibility(R.id.wallet_badge, View.VISIBLE)
                    badgeShown = true
                    badgeWidthReserved = pillW
                }
            }

            summaryText = if (stale && layout.summary) context.getString(R.string.widget_stale_short) else summary
            val stamp = android.text.format.DateFormat.getTimeFormat(context).format(Date(updated))
            footerText = context.getString(if (stale) R.string.widget_stale else R.string.widget_updated, stamp)

            // Decide rich visual modules (strictly gated by height & width so nothing ever clips).
            val hasStreakStrip = spec.id == "no_spend_streak" && daysArray != null && daysArray.length() >= 7
            val hasBarChart = spec.id == "calendar" && barsArray != null && barsArray.length() >= 2
            val hasSparkline = chartArray != null && chartArray.length() >= 2
            chartVisible = (hasSparkline || hasStreakStrip || hasBarChart) &&
                width >= 260 &&
                height >= (if (hasStreakStrip) 190 else 195) * fontScale.coerceAtLeast(1f) &&
                spec.id != "quick_actions"
            chartHeightDp = when {
                !chartVisible -> 0f
                hasStreakStrip -> 58f
                height >= 260 * fontScale.coerceAtLeast(1f) -> 124f
                height >= 210 * fontScale.coerceAtLeast(1f) -> 96f
                else -> 82f
            }
            if (chartVisible && Build.VERSION.SDK_INT >= 31) {
                views.setViewLayoutHeight(R.id.wallet_chart, chartHeightDp, TypedValue.COMPLEX_UNIT_DIP)
            }
            // Drop eyebrow kicker on tighter chart/progress cards so visual charts get priority.
            if (kickerVisible && (chartVisible || height < 245 * fontScale.coerceAtLeast(1f))) {
                kickerVisible = false
                views.setViewVisibility(R.id.wallet_kicker, View.GONE)
            }

            heroProgressVisible = (heroProgress != null || splitPct != null) &&
                width >= 220 &&
                height >= 165 * fontScale.coerceAtLeast(1f) &&
                spec.id != "quick_actions"

            if (heroProgressVisible && progressMeta != null && !stale && width >= 240 &&
                height >= 175 * fontScale.coerceAtLeast(1f)
            ) {
                val pLeft = progressMeta.optString("left", "")
                val pRight = progressMeta.optString("right", "")
                if (pLeft.isNotEmpty() || pRight.isNotEmpty()) {
                    views.setTextViewText(R.id.wallet_progress_left, pLeft)
                    views.setTextViewText(R.id.wallet_progress_right, pRight)
                    val pTone = progressMeta.optString("tone", "")
                    views.setTextColor(
                        R.id.wallet_progress_right,
                        when (pTone) {
                            "negative" -> negative
                            "positive" -> positive
                            else -> accent
                        },
                    )
                    views.setViewVisibility(R.id.wallet_progress_meta, View.VISIBLE)
                    progressMetaVisible = true
                }
            }

            val pairCandidate = pairArray != null &&
                pairArray.length() == 2 &&
                spec.id in listOf("balance", "savings_rate", "weekend_weekday", "upcoming") &&
                width >= 250 &&
                height >= 185 * fontScale.coerceAtLeast(1f)
            if (pairCandidate) {
                pairHeight = 16f + lineHeight(11f, "Ag", true) + 3f + lineHeight(14f, "Ag", true)
                pairVisible = true
            }

            if (chipsArray != null && chipsArray.length() > 0 && !stale && spec.id == "balance" &&
                width >= 250 && height >= 165 * fontScale.coerceAtLeast(1f)
            ) {
                if (Build.VERSION.SDK_INT >= 24) {
                    val chipsW = (textWidth * 2f).toInt().coerceAtLeast(240)
                    val chipBg = WalletWidgetAppearance.withAlpha(secondary, if (dark) 0x26 else 0x16)
                    val chipOutline = WalletWidgetAppearance.withAlpha(outlineColor, if (dark) 0x80 else 0x99)
                    views.setImageViewBitmap(
                        R.id.wallet_chips_img,
                        WalletWidgetAppearance.currencyChips(
                            context, chipsW, 44, chipsArray, secondary, chipBg, chipOutline,
                        ),
                    )
                    chipsImgVisible = true
                } else {
                    val joined = (0 until minOf(3, chipsArray.length()))
                        .mapNotNull { chipsArray.optString(it).takeIf(String::isNotEmpty) }
                        .joinToString("  ·  ")
                    if (joined.isNotEmpty()) {
                        views.setTextViewText(R.id.wallet_chips, joined)
                        chipsVisible = true
                    }
                }
            }

            // Only show the footer line when the snapshot is actually stale.
            staleFooterVisible = stale && height >= 176 * fontScale.coerceAtLeast(1f)
            views.setViewVisibility(R.id.wallet_footer, if (staleFooterVisible) View.VISIBLE else View.GONE)

            // Drop optional chrome first (kicker -> subtitle -> chips -> shrink chart) so charts/KPI always fit.
            if (kickerVisible && overhead() + lineHeight(18f) > height) {
                kickerVisible = false
                views.setViewVisibility(R.id.wallet_kicker, View.GONE)
            }
            if (subtitleVisible && (chartVisible || pairVisible || heroProgressVisible) &&
                overhead() + lineHeight(18f) > height
            ) {
                subtitleVisible = false
                views.setViewVisibility(R.id.wallet_subtitle, View.GONE)
                summaryVisible = false
                views.setViewVisibility(R.id.wallet_summary, View.GONE)
            }
            if (chipsImgVisible && overhead() + lineHeight(18f) > height) {
                chipsImgVisible = false
            }
            views.setViewVisibility(R.id.wallet_chips_img, if (chipsImgVisible) View.VISIBLE else View.GONE)
            if (chipsVisible && overhead() + lineHeight(18f) > height) {
                chipsVisible = false
            }
            views.setViewVisibility(R.id.wallet_chips, if (chipsVisible) View.VISIBLE else View.GONE)
            if (progressMetaVisible && overhead() + lineHeight(18f) > height) {
                progressMetaVisible = false
                views.setViewVisibility(R.id.wallet_progress_meta, View.GONE)
            }
            if (pairVisible && overhead() + lineHeight(18f) > height) {
                pairVisible = false
            }
            if (chartVisible && overhead() + lineHeight(18f) > height) {
                val shrunk = (chartHeightDp - 20f).coerceAtLeast(if (hasStreakStrip) 50f else 68f)
                if (shrunk < chartHeightDp) {
                    chartHeightDp = shrunk
                    if (Build.VERSION.SDK_INT >= 31) {
                        views.setViewLayoutHeight(R.id.wallet_chart, chartHeightDp, TypedValue.COMPLEX_UNIT_DIP)
                    }
                }
            }
            if (chartVisible && overhead() + lineHeight(18f) > height) {
                chartVisible = false
            }
            if (heroProgressVisible && overhead() + lineHeight(18f) > height) {
                heroProgressVisible = false
            }
            if (subtitleVisible && overhead() + lineHeight(18f) > height) {
                subtitleVisible = false
                views.setViewVisibility(R.id.wallet_subtitle, View.GONE)
                summaryVisible = layout.summary
                views.setViewVisibility(R.id.wallet_summary, if (summaryVisible) View.VISIBLE else View.GONE)
            }

            var rowLimit = if (spec.id == "quick_actions") {
                0
            } else {
                minOf(rows.length(), (layout.rows - (if (chartVisible) 1 else 0)).coerceAtLeast(0))
            }

            val rowWidth = if (width < 280) textWidth else (textWidth - 18f) / 2f
            val fittedRows = (0 until rowLimit).map {
                fitText(rows.getJSONObject(it).getString("value"), 14, rowWidth, maxLines = 2, tabular = true)
            }
            val rowHeights = fittedRows.mapIndexed { index, fitted ->
                val row = rows.getJSONObject(index)
                val label = measure(row.getString("label"), 13f, rowWidth, 1, true).height / metrics.density
                val detail = row.optString("detail").let {
                    if (it.isEmpty()) 0f else measure(it, 11f, rowWidth, 1, false).height / metrics.density + 2f
                }
                val amount = measure(fitted.first, fitted.second, rowWidth, 2, true).height / metrics.density
                val baseH = if (width < 280) label + 2f + amount + detail else maxOf(label + detail, amount)
                maxOf(28f, baseH + 8f + (if (row.has("progress")) 11f else 0f)) + 2f / metrics.density
            }
            fun reserved(): Float = rowHeights.take(rowLimit).sum() + (if (rowLimit > 0) 4f else 0f)
            while (rowLimit > 0 && overhead() + lineHeight(16f) + reserved() > height) {
                rowLimit--
            }

            val compactStale = stale && !layout.summary && spec.id != "quick_actions"
            val staleLabel = context.getString(R.string.widget_stale_compact)
            val displayed = applyPrimary(if (compactStale) "$value · $staleLabel" else value, reserved())
            if (compactStale && displayed == context.getString(R.string.widget_open_short)) {
                applyPrimary(staleLabel, reserved())
            }

            views.setContentDescription(R.id.wallet_value, value)
            views.setContentDescription(
                R.id.wallet_root,
                context.getString(spec.title) + ", " + accessibleSummary + ", " + value,
            )
            views.setTextViewText(R.id.wallet_summary, summary)
            when {
                // On Net worth trend, color the headline by the net worth sign itself
                // while keeping the change badge colored by the 30-day delta tone.
                spec.id == "balance_trend" && value.startsWith("-") -> views.setTextColor(R.id.wallet_value, negative)
                spec.id == "balance_trend" -> views.setTextColor(R.id.wallet_value, foreground)
                tone == "negative" -> views.setTextColor(R.id.wallet_value, negative)
                tone == "positive" -> views.setTextColor(R.id.wallet_value, positive)
                spec.defaultAccent -> views.setTextColor(R.id.wallet_value, accent)
                else -> views.setTextColor(R.id.wallet_value, foreground)
            }
            views.setTextViewText(R.id.wallet_footer, footerText)

            if (stale) {
                views.setContentDescription(
                    R.id.wallet_root,
                    context.getString(spec.title) + ", " + accessibleSummary + ", " + value + ", " +
                        context.getString(R.string.widget_stale_short),
                )
                views.setContentDescription(
                    R.id.wallet_value,
                    value + ", " + context.getString(R.string.widget_stale_short),
                )
                if (layout.summary) {
                    views.setTextViewText(R.id.wallet_summary, context.getString(R.string.widget_stale_short))
                    views.setViewVisibility(R.id.wallet_summary, View.VISIBLE)
                    summaryVisible = true
                }
            }

            // Render hero gradient capsule progress bar or dual-segment weekend/weekday split bar.
            if (heroProgressVisible) {
                val trackColor = WalletWidgetAppearance.withAlpha(secondary, if (dark) 0x33 else 0x24)
                if (splitPct != null && spec.id == "weekend_weekday") {
                    views.setImageViewBitmap(
                        R.id.wallet_hero_progress,
                        WalletWidgetAppearance.splitBar(
                            (textWidth * 2).toInt().coerceAtLeast(120),
                            20,
                            splitPct,
                            accent,
                            positive,
                            trackColor,
                        ),
                    )
                    views.setViewVisibility(R.id.wallet_hero_progress, View.VISIBLE)
                } else if (heroProgress != null) {
                    val barTone = when {
                        spec.id == "safe" && heroProgress <= 0.9f -> positive
                        tone == "negative" -> negative
                        tone == "positive" -> positive
                        else -> accent
                    }
                    views.setImageViewBitmap(
                        R.id.wallet_hero_progress,
                        WalletWidgetAppearance.progressBar(
                            (textWidth * 2).toInt().coerceAtLeast(120),
                            20,
                            heroProgress,
                            barTone,
                            trackColor,
                        ),
                    )
                    views.setViewVisibility(R.id.wallet_hero_progress, View.VISIBLE)
                }
            }

            // Render side-by-side flow panels (Income/Expense or Weekday/Weekend).
            if (pairVisible && pairArray != null && pairArray.length() >= 2) {
                val left = pairArray.optJSONObject(0)
                val right = pairArray.optJSONObject(1)
                if (left == null || right == null) {
                    throw IllegalArgumentException("Malformed pair entries in widget snapshot")
                }
                val tileW = ((textWidth - 8f) / 2f * 2f).toInt().coerceAtLeast(120)
                val tileH = (pairHeight * 2f).toInt().coerceAtLeast(60)
                fun bindSide(
                    obj: JSONObject,
                    bgView: Int,
                    labelView: Int,
                    valView: Int,
                ) {
                    val sideTone = obj.optString("tone")
                    val c = when (sideTone) {
                        "positive" -> positive
                        "negative" -> negative
                        else -> foreground
                    }
                    val base = when (sideTone) {
                        "positive" -> positive
                        "negative" -> negative
                        else -> secondary
                    }
                    views.setImageViewBitmap(
                        bgView,
                        WalletWidgetAppearance.tintedBox(
                            tileW, tileH, 24f,
                            WalletWidgetAppearance.withAlpha(base, if (dark) 0x22 else 0x14),
                            WalletWidgetAppearance.withAlpha(base, if (dark) 0x42 else 0x2E),
                            1.5f,
                        ),
                    )
                    views.setTextViewText(labelView, obj.optString("label"))
                    views.setTextColor(labelView, secondary)
                    views.setTextViewText(valView, obj.optString("value"))
                    views.setTextColor(valView, c)
                }
                bindSide(left, R.id.wallet_pair_left_bg, R.id.wallet_pair_left_label, R.id.wallet_pair_left_value)
                bindSide(right, R.id.wallet_pair_right_bg, R.id.wallet_pair_right_label, R.id.wallet_pair_right_value)
                views.setViewVisibility(R.id.wallet_pair, View.VISIBLE)
            }

            // Render smooth sparkline chart (with X/Y axes), daily bar chart, or 7-day no-spend streak strip.
            if (chartVisible) {
                val rawW = (textWidth * 2f).toInt().coerceAtLeast(320)
                val rawH = (chartHeightDp * 2f).toInt().coerceAtLeast(116)
                // Keep chart bitmaps bounded so responsive RemoteViews stay safely inside Binder IPC limits.
                val scaleDown = minOf(1f, 640f / rawW.toFloat())
                val bitmapW = (rawW * scaleDown).toInt().coerceAtLeast(240)
                val bitmapH = (rawH * scaleDown).toInt().coerceAtLeast(96)
                if (hasStreakStrip) {
                    views.setImageViewBitmap(
                        R.id.wallet_chart,
                        WalletWidgetAppearance.streakStrip(
                            context, bitmapW, bitmapH, daysArray,
                            positive, negative, secondary, outlineColor,
                        ),
                    )
                    views.setContentDescription(R.id.wallet_chart, "Last 7 days spending streak")
                } else if (hasBarChart) {
                    views.setImageViewBitmap(
                        R.id.wallet_chart,
                        WalletWidgetAppearance.barChart(
                            context, bitmapW, bitmapH, barsArray, barsMaxLabel,
                            accent, secondary, secondary, dark,
                        ),
                    )
                    views.setContentDescription(R.id.wallet_chart, "Last 7 days daily spending")
                } else if (chartArray != null) {
                    val lineColor = when (tone) {
                        "positive" -> positive
                        "negative" -> negative
                        else -> accent
                    }
                    views.setImageViewBitmap(
                        R.id.wallet_chart,
                        WalletWidgetAppearance.sparkline(
                            context, bitmapW, bitmapH, chartArray, lineColor, secondary, surfaceColor,
                            chartMeta = chartMeta, dark = dark, secondaryColor = secondary,
                        ),
                    )
                    views.setContentDescription(R.id.wallet_chart, summary)
                }
                views.setViewVisibility(R.id.wallet_chart, View.VISIBLE)
            }

            // Render dynamic rows with color dots & rounded progress bars.
            for (i in 0 until minOf(rowLimit, rows.length())) {
                val row = rows.getJSONObject(i)
                val child = RemoteViews(
                    context.packageName,
                    if (width < 280) R.layout.wallet_widget_row_narrow else R.layout.wallet_widget_row,
                )
                child.setTextViewText(R.id.wallet_row_label, row.getString("label"))
                val fittedRow = fittedRows[i]
                child.setTextViewText(R.id.wallet_row_value, fittedRow.first)
                child.setTextViewTextSize(R.id.wallet_row_value, TypedValue.COMPLEX_UNIT_SP, fittedRow.second)
                val detail = row.optString("detail")
                child.setTextViewText(R.id.wallet_row_detail, detail)
                child.setViewVisibility(R.id.wallet_row_detail, if (detail.isEmpty()) View.GONE else View.VISIBLE)
                child.setTextColor(R.id.wallet_row_label, foreground)
                child.setTextColor(R.id.wallet_row_detail, secondary)
                val rowTone = row.optString("tone")
                val rowValColor = when (rowTone) {
                    "negative" -> negative
                    "positive" -> positive
                    else -> foreground
                }
                child.setTextColor(R.id.wallet_row_value, rowValColor)

                val explicitColor = if (row.has("color") && !row.isNull("color")) row.optLong("color", 0L).toInt() else 0
                val showDot = explicitColor != 0 || spec.id in listOf("top_categories", "accounts", "account_groups")
                val dotColor = resolveRowToneColor(spec.id, explicitColor, rowTone, positive, negative, accent)
                child.setViewVisibility(R.id.wallet_row_dot, if (showDot) View.VISIBLE else View.GONE)
                if (showDot) {
                    child.setImageViewBitmap(
                        R.id.wallet_row_dot,
                        WalletWidgetAppearance.dot(dotColor, (9 * metrics.density).toInt().coerceAtLeast(10)),
                    )
                }

                child.setContentDescription(
                    R.id.wallet_row_root,
                    "${row.getString("label")}, ${row.getString("value")}, $detail",
                )
                val route = row.optString("route", spec.route)
                child.setOnClickPendingIntent(
                    R.id.wallet_row_root,
                    PendingIntent.getActivity(
                        context,
                        id * 32 + i + 1,
                        WalletWidgets.routeIntent(context, route),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                child.setViewVisibility(R.id.wallet_row_progress, if (row.has("progress")) View.VISIBLE else View.GONE)
                if (row.has("progress")) {
                    child.setProgressBar(
                        R.id.wallet_row_progress,
                        100,
                        (row.getDouble("progress") * 100).toInt().coerceIn(0, 100),
                        false,
                    )
                    if (Build.VERSION.SDK_INT >= 31) {
                        val barColor = resolveRowToneColor(spec.id, explicitColor, rowTone, positive, negative, accent)
                        child.setColorStateList(
                            R.id.wallet_row_progress,
                            "setProgressTintList",
                            ColorStateList.valueOf(barColor),
                        )
                        child.setColorStateList(
                            R.id.wallet_row_progress,
                            "setProgressBackgroundTintList",
                            ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(barColor, 0x26)),
                        )
                    }
                }
                views.addView(R.id.wallet_rows, child)
            }

            // Special Quick Actions widget layout with semantic-tinted action pills.
            if (spec.id == "quick_actions") {
                val quickTitle = titleVisible && height >= padding * 2 + 8 + headingHeight(titleText) + 48
                if (!quickTitle) {
                    views.setViewVisibility(R.id.wallet_heading, View.GONE)
                }
                views.setViewVisibility(R.id.wallet_period_pill, View.GONE)
                views.setViewVisibility(R.id.wallet_subtitle, View.GONE)
                views.setViewVisibility(R.id.wallet_kicker, View.GONE)
                views.setViewVisibility(R.id.wallet_badge, View.GONE)
                views.setViewVisibility(R.id.wallet_progress_meta, View.GONE)
                views.setViewVisibility(R.id.wallet_hero_progress, View.GONE)
                views.setViewVisibility(R.id.wallet_pair, View.GONE)
                views.setViewVisibility(R.id.wallet_chart, View.GONE)
                views.setViewVisibility(R.id.wallet_rows, View.GONE)
                views.setViewVisibility(R.id.wallet_actions, View.VISIBLE)
                views.setViewVisibility(R.id.wallet_value, View.GONE)
                views.setViewVisibility(R.id.wallet_summary, View.GONE)
                views.setViewVisibility(R.id.wallet_chips_img, View.GONE)
                views.setViewVisibility(R.id.wallet_chips, View.GONE)

                views.setTextColor(R.id.wallet_add, negative)
                views.setTextColor(R.id.wallet_income, positive)
                views.setTextColor(R.id.wallet_scan, accent)
                if (Build.VERSION.SDK_INT >= 31) {
                    views.setColorStateList(
                        R.id.wallet_add, "setBackgroundTintList",
                        ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(negative, if (dark) 0x2A else 0x1A)),
                    )
                    views.setColorStateList(
                        R.id.wallet_income, "setBackgroundTintList",
                        ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(positive, if (dark) 0x2A else 0x1A)),
                    )
                    views.setColorStateList(
                        R.id.wallet_scan, "setBackgroundTintList",
                        ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(accent, if (dark) 0x2A else 0x1A)),
                    )
                }
                tap(R.id.wallet_add, "/add?type=expense", 10)
                tap(R.id.wallet_income, "/add?type=income", 11)
                tap(R.id.wallet_scan, "/add?scan=1", 12)

                val actionWidth = maxOf(
                    48f,
                    listOf(R.string.widget_add, R.string.widget_income, R.string.widget_scan)
                        .maxOf { textWidthDp(context.getString(it), 13f, true) } + 16f,
                )
                val incomeVisible = width >= 280 && textWidth >= actionWidth * 3 + 16
                val scanVisible = textWidth >= actionWidth * 2 + 8
                views.setViewVisibility(R.id.wallet_income, if (incomeVisible) View.VISIBLE else View.GONE)
                views.setViewVisibility(R.id.wallet_scan, if (scanVisible) View.VISIBLE else View.GONE)
                val quickOverhead = padding * 2 + 8 + 48 +
                    (if (quickTitle) headingHeight(titleText) else 0f) +
                    (if (layout.footer) lineHeight(11f, footerText, false) + 8 else 0f)
                val capacity = ((height - quickOverhead) / 56).toInt().coerceAtLeast(0)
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
                    val actionColor = when (label) {
                        R.string.widget_income -> positive
                        else -> accent
                    }
                    action.setTextColor(R.id.wallet_row_label, actionColor)
                    if (Build.VERSION.SDK_INT >= 31) {
                        action.setColorStateList(
                            R.id.wallet_row_root, "setBackgroundTintList",
                            ColorStateList.valueOf(WalletWidgetAppearance.withAlpha(actionColor, if (dark) 0x26 else 0x18)),
                        )
                    }
                    action.setOnClickPendingIntent(
                        R.id.wallet_row_root,
                        PendingIntent.getActivity(
                            context, id * 32 + code,
                            WalletWidgets.routeIntent(context, route),
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                        ),
                    )
                    views.addView(R.id.wallet_rows, action)
                }
            }

            // Silence unused warning for flags kept for clarity in future layout diagnostics.
            @Suppress("UNUSED_EXPRESSION")
            periodShown && badgeShown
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
                                file.path.startsWith(context.cacheDir.canonicalPath + File.separator)
                            ) {
                                if (file.isFile && !file.delete()) {
                                    android.util.Log.w("1WalletWidgets", "Could not remove legacy bitmap")
                                }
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
