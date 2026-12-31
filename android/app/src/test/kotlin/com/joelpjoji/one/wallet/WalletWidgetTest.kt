package com.joelpjoji.one.wallet

import android.content.Context
import android.appwidget.AppWidgetManager
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.RadioButton
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class WalletWidgetTest {
    private lateinit var context: Context

    @Before fun setup() {
        context = ApplicationProvider.getApplicationContext()
        android.os.SystemClock.setCurrentTimeMillis(System.currentTimeMillis())
        context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().clear().commit()
        HomeWidgetPlugin.getData(context).edit().clear().commit()
    }

    private fun publish(availability: String = "ready", updated: Long = System.currentTimeMillis()) {
        val widgets = JSONObject()
        for (spec in WalletWidgets.specs.values) {
            val rows = JSONArray()
            repeat(6) {
                rows.put(JSONObject().put("label", "A very long international account name $it")
                    .put("value", "-USD 1,234,567,890.12").put("detail", "Everyday savings")
                    .put("route", "/transaction/record%20$it").put("progress", 0.75))
            }
            val data = JSONObject().put("status", "ready")
                .put("value", "-USD 1,234,567,890.12").put("summary", "Your current snapshot")
                .put("rows", rows)
            if (spec.id == "balance_trend") data.put("chart", JSONArray("[0,0.4,0.3,1]"))
            widgets.put(spec.id, data)
        }
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2",
            JSONObject().put("version", 2).put("availability", availability)
                .put("updatedAt", updated).put("widgets", widgets).toString()).commit()
    }

    private fun render(spec: WalletWidgetSpec, width: Int, height: Int, scale: Float = 1f, id: Int = 42): View {
        RuntimeEnvironment.setFontScale(scale)
        val host = FrameLayout(context)
        val view = WalletWidgetProvider.render(context, spec, id, width.toFloat(),
            height.toFloat(), scale).apply(context, host)
        val density = context.resources.displayMetrics.density
        view.measure(View.MeasureSpec.makeMeasureSpec((width * density).toInt(), View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec((height * density).toInt(), View.MeasureSpec.EXACTLY))
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        return view
    }

    @Test fun resizeSelectsRealInformationBudgetsAndHonorsFontScale() {
        assertEquals(WalletWidgetSize.COMPACT, WalletWidgetLayout.select(160f, 100f, 1f).size)
        assertEquals(WalletWidgetSize.MEDIUM, WalletWidgetLayout.select(240f, 220f, 1f).size)
        assertEquals(WalletWidgetSize.WIDE, WalletWidgetLayout.select(360f, 220f, 1f).size)
        assertEquals(WalletWidgetSize.LARGE, WalletWidgetLayout.select(360f, 420f, 1f).size)
        assertTrue(WalletWidgetLayout.select(360f, 420f, 1f).rows >
            WalletWidgetLayout.select(360f, 220f, 1f).rows)
        assertTrue(WalletWidgetLayout.select(360f, 420f, 2f).rows <
            WalletWidgetLayout.select(360f, 420f, 1f).rows)
    }

    @Test fun nativePublicationReplacesFinancialDataInTheExistingSharedStore() {
        publish()
        val privateSnapshot = JSONObject().put("version", 2)
            .put("availability", "private").put("updatedAt", System.currentTimeMillis()).toString()
        WalletWidgetPublisher.persist(context, privateSnapshot)
        assertEquals(privateSnapshot, HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null))
        val root = render(WalletWidgets.specs.values.first(), 360, 220)
        assertEquals(context.getString(R.string.widget_private), root.findViewById<TextView>(R.id.wallet_value).text)
        assertEquals(0, root.findViewById<ViewGroup>(R.id.wallet_rows).childCount)
    }

    @Test fun internationalMoneyAndFallbackGlyphsFitWithoutLosingFinancialSemantics() {
        val spec = WalletWidgets.specs.values.first()
        for (amount in listOf("-₹12,34,56,789.01", "¥123,456,789", "د.إ١٬٢٣٤٬٥٦٧٫٨٩",
            "CHF-1’234’567.89", "KWD1,234,567.890")) {
            publish()
            val snapshot = JSONObject(HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)!!)
            val data = snapshot.getJSONObject("widgets").getJSONObject(spec.id)
            data.put("value", amount)
            val rows = data.getJSONArray("rows")
            for (i in 0 until rows.length()) rows.getJSONObject(i)
                .put("label", "国際口座の非常に長い名前").put("detail", "銀行口座").put("value", amount)
            HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", snapshot.toString()).commit()
            for (scale in listOf(1f, 2f)) for ((width, height) in listOf(160 to 100, 240 to 220, 360 to 392)) {
                val root = render(spec, width, height, scale)
                val value = root.findViewById<TextView>(R.id.wallet_value)
                assertEquals(amount, value.contentDescription)
                assertTrue(value.text == amount || value.text == context.getString(R.string.widget_open_short))
                fun bounds(view: View, top: Int) {
                    if (view.visibility != View.VISIBLE) return
                    if (view is TextView && view.text.isNotEmpty()) {
                        assertTrue("${view.text}: outside $height dp", top + view.height <= root.height)
                        if (view.ellipsize == null) assertTrue("${view.text}: clipped glyphs",
                            view.layout.height <= view.height - view.compoundPaddingTop - view.compoundPaddingBottom)
                    }
                    if (view is ViewGroup) for (i in 0 until view.childCount) {
                        val child = view.getChildAt(i)
                        bounds(child, top + child.top)
                    }
                }
                bounds(root, 0)
            }
        }
    }

    @Test fun olderLauncherOptionCallbacksReplaceContentRatherThanStretching() {
        publish()
        val manager = AppWidgetManager.getInstance(context)
        val shadow = Shadows.shadowOf(manager)
        val id = shadow.createWidget(WalletBalanceWidgetProvider::class.java, R.layout.widget_balance)
        fun resize(height: Int) {
            val options = Bundle().apply {
                putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 360)
                putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 360)
                putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height)
                putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, height)
            }
            manager.updateAppWidgetOptions(id, options)
            WalletBalanceWidgetProvider().onAppWidgetOptionsChanged(context, manager, id, options)
        }
        resize(100)
        assertEquals(0, shadow.getViewFor(id).findViewById<ViewGroup>(R.id.wallet_rows).childCount)
        resize(420)
        assertTrue(shadow.getViewFor(id).findViewById<ViewGroup>(R.id.wallet_rows).childCount > 0)
    }

    @Test @Config(sdk = [31])
    fun modernLauncherSizeMapUpdatesTheRegisteredNativeWidget() {
        publish()
        val manager = AppWidgetManager.getInstance(context)
        val shadow = Shadows.shadowOf(manager)
        val id = shadow.createWidget(WalletBalanceWidgetProvider::class.java, R.layout.widget_balance)
        val options = Bundle().apply {
            putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES,
                arrayListOf(SizeF(160f, 100f), SizeF(360f, 420f)))
        }
        manager.updateAppWidgetOptions(id, options)
        WalletBalanceWidgetProvider().onAppWidgetOptionsChanged(context, manager, id, options)
        assertNotNull(shadow.getViewFor(id).findViewById<TextView>(R.id.wallet_value))
    }

    @Test @Config(sdk = [28, 31])
    fun allNativeWidgetsRenderAcrossSizesThemesAndLargeFontsWithoutVerticalOverflow() {
        publish()
        for (theme in listOf("light", "dark")) {
            context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
                .edit().putString("theme_42", theme).commit()
            for (spec in WalletWidgets.specs.values) {
                for ((width, height) in listOf(160 to 80, 160 to 100, 280 to 100, 240 to 220, 360 to 220, 360 to 420)) {
                    for (scale in listOf(1f, 1.5f, 2f)) {
                        val root = render(spec, width, height, scale)
                        fun check(view: View, offset: Int = 0) {
                            if (view.visibility != View.VISIBLE) return
                            val top = offset + view.top
                            if (view is TextView && view.text.isNotEmpty()) {
                                assertTrue("${spec.id} $theme $width x $height scale $scale: ${view.text} top=$top height=${view.height} root=${root.height}",
                                    top + view.height <= root.height)
                                if (view.ellipsize == null) assertTrue(
                                    "${spec.id} $width x $height scale $scale clipped text: ${view.text}, layout=${view.layout?.height}, view=${view.height}",
                                    (view.layout?.height ?: 0) <= view.height - view.compoundPaddingTop - view.compoundPaddingBottom)
                            }
                            if (view is ViewGroup) for (i in 0 until view.childCount) check(view.getChildAt(i), top)
                        }
                        check(root)
                    }
                }
            }
        }
    }

    @Test fun unavailableStatesNeverRetainSensitiveValuesAndStaleSnapshotsAreLabelled() {
        val spec = WalletWidgets.specs.values.first()
        for (state in listOf("private", "signedOut", "loading", "error")) {
            publish(state)
            val root = render(spec, 360, 220)
            assertFalse(root.findViewById<TextView>(R.id.wallet_value).text.contains("1,234"))
            assertEquals(0, root.findViewById<ViewGroup>(R.id.wallet_rows).childCount)
        }
        publish(updated = System.currentTimeMillis() - 48 * 60 * 60 * 1000L)
        assertTrue(render(spec, 360, 220).findViewById<TextView>(R.id.wallet_summary)
            .text.contains("Older snapshot"))
        val compact = render(spec, 160, 100)
        assertEquals(context.getString(spec.title), compact.findViewById<TextView>(R.id.wallet_title).text)
        assertTrue(compact.findViewById<TextView>(R.id.wallet_value).text.contains("Stale"))
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", """{"version":2}""").commit()
        assertEquals(context.getString(R.string.widget_error),
            render(spec, 360, 220).findViewById<TextView>(R.id.wallet_value).text)
    }

    @Test fun appLockAndPerWidgetPrivacyOverrideEvenPreviouslyPopulatedSnapshots() {
        publish()
        val spec = WalletWidgets.specs.values.first()
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit()
            .putBoolean("flutter.one_wallet.device.app_lock.enabled.v1", true).commit()
        assertEquals(context.getString(R.string.widget_private),
            render(spec, 360, 220).findViewById<TextView>(R.id.wallet_value).text)
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE).edit()
            .putBoolean("hidden_42", true).commit()
        assertEquals(context.getString(R.string.widget_private),
            render(spec, 360, 220).findViewById<TextView>(R.id.wallet_value).text)
    }

    @Test fun restorePreservesKnownPrivacyAndMasksWidgetsWithMissingDeviceSettings() {
        publish()
        val manager = AppWidgetManager.getInstance(context)
        val shadow = Shadows.shadowOf(manager)
        val old = shadow.createWidget(WalletBalanceWidgetProvider::class.java, R.layout.widget_balance)
        val restored = shadow.createWidget(WalletBalanceWidgetProvider::class.java, R.layout.widget_balance)
        val missing = shadow.createWidget(WalletBalanceWidgetProvider::class.java, R.layout.widget_balance)
        val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        config.edit().putBoolean("hidden_$old", true).putString("theme_$old", "dark").commit()
        WalletBalanceWidgetProvider().onRestored(context, intArrayOf(old, -1), intArrayOf(restored, missing))
        assertTrue(config.getBoolean("hidden_$restored", false))
        assertEquals("dark", config.getString("theme_$restored", null))
        assertTrue(config.getBoolean("hidden_$missing", false))
        assertTrue(manager.getAppWidgetOptions(restored).getBoolean(AppWidgetManager.OPTION_APPWIDGET_RESTORE_COMPLETED))
    }

    @Test fun configLabelsPreviewAndSavedWidgetAgreeOnTheChosenTheme() {
        publish()
        val snapshot = JSONObject(HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)!!)
        snapshot.put("appearance", JSONObject().put("themeMode", "amoled"))
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", snapshot.toString()).commit()
        val lightTitle = android.graphics.Color.parseColor("#0F172A")
        val nightTitle = android.graphics.Color.parseColor("#F1F5F9")
        fun titleColor(root: View) = root.findViewById<TextView>(R.id.wallet_title).currentTextColor

        val manager = AppWidgetManager.getInstance(context)
        val id = Shadows.shadowOf(manager).createWidget(TopCategoriesWidgetProvider::class.java, R.layout.widget_balance)
        Shadows.shadowOf(manager).putWidgetInfo(id, android.appwidget.AppWidgetProviderInfo().apply {
            provider = android.content.ComponentName(context, TopCategoriesWidgetProvider::class.java)
        })
        val config = context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        config.edit().putString("theme_$id", "system").commit()
        val activity = Robolectric.buildActivity(
            WalletWidgetConfigActivity::class.java,
            android.content.Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id),
        ).setup().get()
        fun radios(view: View): List<RadioButton> = when (view) {
            is RadioButton -> listOf(view)
            is ViewGroup -> (0 until view.childCount).flatMap { radios(view.getChildAt(it)) }
            else -> emptyList()
        }
        val choices = radios(activity.window.decorView)
        assertFalse("config finished early; provider=${manager.getAppWidgetInfo(id)?.provider}", activity.isFinishing)
        val labels = choices.associate { it.tag as String to it.text.toString() }
        assertEquals("Match app", labels["app"])
        assertEquals("Follow device", labels["system"])
        // A stored device-following theme stays selected as what it actually does.
        assertEquals("system", choices.single { it.isChecked }.tag)
        assertEquals(lightTitle, titleColor(activity.window.decorView))

        // The device is light and the app is AMOLED: "Match app" must preview dark.
        choices.single { it.tag == "app" }.performClick()
        assertEquals(nightTitle, titleColor(activity.window.decorView))
        val save = ArrayList<View>()
        activity.window.decorView.findViewsWithText(save, context.getString(R.string.widget_config_save),
            View.FIND_VIEWS_WITH_TEXT)
        save.single().performClick()
        assertEquals("app", config.getString("theme_$id", null))
        val spec = WalletWidgets.specs["TopCategoriesWidgetProvider"]!!
        assertEquals(nightTitle, titleColor(render(spec, 360, 320, id = id)))

        // Restored widgets without a saved theme match the app, like fresh ones.
        val restored = Shadows.shadowOf(manager).createWidget(TopCategoriesWidgetProvider::class.java, R.layout.widget_balance)
        TopCategoriesWidgetProvider().onRestored(context, intArrayOf(-1), intArrayOf(restored))
        assertEquals("app", config.getString("theme_$restored", null))
        assertEquals(nightTitle, titleColor(render(spec, 360, 320, id = restored)))
    }

    @Test fun hostReapplicationClearsOldFinancialSemanticsAndRestoresResizeVisibility() {
        publish()
        val spec = WalletWidgets.specs.values.first()
        val root = render(spec, 160, 100, 2.5f)
        assertEquals(View.GONE, root.findViewById<View>(R.id.wallet_title).visibility)
        assertTrue(root.contentDescription.contains("1,234"))
        publish("private")
        WalletWidgetProvider.render(context, spec, 42, 360f, 420f, 1f).reapply(context, root)
        assertFalse(root.contentDescription.contains("1,234"))
        assertNull(root.findViewById<View>(R.id.wallet_value).contentDescription)
        assertEquals(View.VISIBLE, root.findViewById<View>(R.id.wallet_title).visibility)
        assertEquals(View.VISIBLE, root.findViewById<View>(R.id.wallet_heading).visibility)
        assertEquals(0, root.findViewById<ViewGroup>(R.id.wallet_rows).childCount)

        val quick = WalletWidgets.specs["QuickActionsWidgetProvider"]!!
        publish()
        val quickRoot = render(quick, 360, 220)
        assertEquals(View.GONE, quickRoot.findViewById<View>(R.id.wallet_value).visibility)
        publish("private")
        WalletWidgetProvider.render(context, quick, 42, 360f, 220f, 1f).reapply(context, quickRoot)
        assertEquals(View.VISIBLE, quickRoot.findViewById<View>(R.id.wallet_value).visibility)
        assertEquals(View.GONE, quickRoot.findViewById<View>(R.id.wallet_actions).visibility)

        val trend = WalletWidgets.specs["BalanceTrendWidgetProvider"]!!
        publish()
        val trendRoot = render(trend, 360, 420)
        assertEquals(View.VISIBLE, trendRoot.findViewById<View>(R.id.wallet_chart).visibility)
        publish("private")
        WalletWidgetProvider.render(context, trend, 42, 360f, 420f, 1f).reapply(context, trendRoot)
        assertEquals(View.GONE, trendRoot.findViewById<View>(R.id.wallet_chart).visibility)
        val cleared = trendRoot.findViewById<android.widget.ImageView>(R.id.wallet_chart).drawable
        assertTrue(cleared == null || (cleared is android.graphics.drawable.BitmapDrawable && cleared.bitmap == null))
        assertNull(trendRoot.findViewById<View>(R.id.wallet_chart).contentDescription)
    }

    @Test fun actualRootAndRowTapsLaunchExplicitAppRoutesAndQuickActionsAreIndependent() {
        publish()
        val spec = WalletWidgets.specs["RecentTransactionsWidgetProvider"]!!
        val root = render(spec, 360, 420)
        root.performClick()
        assertEquals("onewallet://app/transactions",
            Shadows.shadowOf(context as android.app.Application).nextStartedActivity.data.toString())
        val row = root.findViewById<ViewGroup>(R.id.wallet_rows).getChildAt(0)
        row.performClick()
        assertEquals("onewallet://app/transaction/record%200",
            Shadows.shadowOf(context as android.app.Application).nextStartedActivity.data.toString())
        val quick = render(WalletWidgets.specs["QuickActionsWidgetProvider"]!!, 360, 220)
        for ((view, route) in listOf(R.id.wallet_add to "/add?type=expense",
            R.id.wallet_income to "/add?type=income", R.id.wallet_scan to "/add?scan=1")) {
            quick.findViewById<View>(view).performClick()
            assertEquals("onewallet://app$route",
                Shadows.shadowOf(context as android.app.Application).nextStartedActivity.data.toString())
        }
        publish("private")
        render(WalletWidgets.specs["AccountsWidgetProvider"]!!, 360, 220).performClick()
        assertEquals("onewallet://app/accounts",
            Shadows.shadowOf(context as android.app.Application).nextStartedActivity.data.toString())
    }

    @Test @Config(sdk = [31])
    fun richModulesRenderCleanlyAcrossAmoledDarkAndLightAndClearOnPrivacy() {
        publish()
        val snapshot = JSONObject(HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)!!)
        val w = snapshot.getJSONObject("widgets")
        w.getJSONObject("balance")
            .put("period", "This month")
            .put("pair", JSONArray()
                .put(JSONObject().put("label", "Income").put("value", "+₹1,42,000").put("tone", "positive"))
                .put(JSONObject().put("label", "Expense").put("value", "₹58,420").put("tone", "negative")))
        w.getJSONObject("safe")
            .put("period", "Day 27/30")
            .put("badge", "34% used")
            .put("progress", 0.34)
        w.getJSONObject("no_spend_streak")
            .put("period", "Last 7 days")
            .put("badge", "Best 9 d")
            .put("days", JSONArray()
                .put(JSONObject().put("label", "M").put("spent", false).put("today", false))
                .put(JSONObject().put("label", "T").put("spent", true).put("today", false))
                .put(JSONObject().put("label", "W").put("spent", false).put("today", false))
                .put(JSONObject().put("label", "T").put("spent", false).put("today", false))
                .put(JSONObject().put("label", "F").put("spent", false).put("today", false))
                .put(JSONObject().put("label", "S").put("spent", false).put("today", false))
                .put(JSONObject().put("label", "S").put("spent", false).put("today", true)))
        w.getJSONObject("top_categories").getJSONArray("rows").getJSONObject(0)
            .put("color", 0xFF10B981L)
            .put("tone", "positive")
            .put("value", "+₹1,25,000")
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", snapshot.toString()).commit()

        val balance = render(WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 360, 320)
        for (theme in listOf("amoled", "dark", "light")) {
            context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
                .edit().putString("theme_42", theme).commit()
            val balance = render(WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 360, 260)
            assertEquals(View.GONE, balance.findViewById<View>(R.id.wallet_footer).visibility)
            val b = render(WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 360, 320)
            assertEquals(
                "theme=$theme balance value=${b.findViewById<TextView>(R.id.wallet_value).text} summary=${b.findViewById<TextView>(R.id.wallet_summary).text} h=${b.height} pair=${b.findViewById<View>(R.id.wallet_pair).visibility} titleVis=${b.findViewById<View>(R.id.wallet_title).visibility} footerVis=${b.findViewById<View>(R.id.wallet_footer).visibility}",
                View.VISIBLE,
                b.findViewById<View>(R.id.wallet_pair).visibility,
            )
            val safe = render(WalletWidgets.specs["SafeSpendWidgetProvider"]!!, 360, 220)
            assertEquals(View.VISIBLE, safe.findViewById<View>(R.id.wallet_hero_progress).visibility)
            val streak = render(WalletWidgets.specs["NoSpendStreakWidgetProvider"]!!, 360, 260)
            assertEquals(View.VISIBLE, streak.findViewById<View>(R.id.wallet_chart).visibility)
        }
        balance.hashCode()

        // Switching to privacy clears every rich module on reapply().
        val balanceView = render(WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 360, 260)
        publish("private")
        WalletWidgetProvider.render(
            context, WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 42, 360f, 260f, 1f,
        ).reapply(context, balanceView)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_pair).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_hero_progress).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_progress_meta).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_chips_img).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_kicker).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_subtitle).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_period_pill).visibility)
        assertEquals(View.GONE, balanceView.findViewById<View>(R.id.wallet_badge).visibility)
    }

    @Test @Config(sdk = [31])
    fun chartAxesBarsAndProgressMetaRenderCleanlyWithoutOverflow() {
        publish()
        val snapshot = JSONObject(HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)!!)
        val w = snapshot.getJSONObject("widgets")
        w.getJSONObject("balance_trend")
            .put("kicker", "Net worth")
            .put("subtitle", "27 Nov · 27 Dec")
            .put("chartMeta", JSONObject()
                .put("points", JSONArray("[0.1,0.5,0.4,0.9]"))
                .put("zeroPos", 0.5)
                .put("yTicks", JSONArray()
                    .put(JSONObject().put("label", "-10K").put("pos", 0.0))
                    .put(JSONObject().put("label", "0").put("pos", 0.5))
                    .put(JSONObject().put("label", "10K").put("pos", 1.0)))
                .put("xTicks", JSONArray()
                    .put(JSONObject().put("label", "27 Nov").put("pos", 0.0).put("today", false))
                    .put(JSONObject().put("label", "Now").put("pos", 1.0).put("today", true))))
        w.getJSONObject("calendar")
            .put("barsMaxLabel", "500")
            .put("bars", JSONArray()
                .put(JSONObject().put("label", "M").put("ratio", 0.4).put("today", false))
                .put(JSONObject().put("label", "T").put("ratio", 0.8).put("today", false))
                .put(JSONObject().put("label", "W").put("ratio", 0.0).put("today", false))
                .put(JSONObject().put("label", "T").put("ratio", 0.3).put("today", false))
                .put(JSONObject().put("label", "F").put("ratio", 0.6).put("today", false))
                .put(JSONObject().put("label", "S").put("ratio", 1.0).put("today", false))
                .put(JSONObject().put("label", "S").put("ratio", 0.2).put("today", true)))
        w.getJSONObject("safe")
            .put("kicker", "Today's allowance")
            .put("subtitle", "5 days remaining in this month")
            .put("progress", 0.34)
            .put("progressMeta", JSONObject()
                .put("left", "Spent today: £0.00")
                .put("right", "0% used")
                .put("tone", "positive"))
        w.getJSONObject("weekend_weekday")
            .put("splitPct", 0.72)
            .put("progressMeta", JSONObject()
                .put("left", "Weekdays 72%")
                .put("right", "Weekends 28%"))
        w.getJSONObject("balance")
            .put("chips", JSONArray().put("USD $1,200").put("INR ₹98,400"))
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", snapshot.toString()).commit()

        val trend = render(WalletWidgets.specs["BalanceTrendWidgetProvider"]!!, 360, 260)
        assertEquals(
            "trend chart hidden at 360x260: rootH=${trend.height} val=${trend.findViewById<TextView>(R.id.wallet_value).text} valH=${trend.findViewById<View>(R.id.wallet_value).height} headH=${trend.findViewById<View>(R.id.wallet_heading).height} subVis=${trend.findViewById<View>(R.id.wallet_subtitle).visibility} sumVis=${trend.findViewById<View>(R.id.wallet_summary).visibility}",
            View.VISIBLE,
            trend.findViewById<View>(R.id.wallet_chart).visibility,
        )
        val trendTall = render(WalletWidgets.specs["BalanceTrendWidgetProvider"]!!, 360, 320)
        assertEquals(View.VISIBLE, trendTall.findViewById<View>(R.id.wallet_subtitle).visibility)
        assertEquals(View.VISIBLE, trendTall.findViewById<View>(R.id.wallet_chart).visibility)

        val cal = render(WalletWidgets.specs["CalendarWidgetProvider"]!!, 360, 260)
        assertEquals(View.VISIBLE, cal.findViewById<View>(R.id.wallet_chart).visibility)

        val safe = render(WalletWidgets.specs["SafeSpendWidgetProvider"]!!, 360, 260)
        assertEquals(View.VISIBLE, safe.findViewById<View>(R.id.wallet_progress_meta).visibility)
        assertEquals(View.VISIBLE, safe.findViewById<View>(R.id.wallet_hero_progress).visibility)

        val bal = render(WalletWidgets.specs["WalletBalanceWidgetProvider"]!!, 360, 260)
        assertEquals(View.VISIBLE, bal.findViewById<View>(R.id.wallet_chips_img).visibility)

        // Top categories & Account groups horizontal bars use positive/negative semantic tones
        // matching Savings rate (ignoring custom category colors for the bar itself).
        context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
            .edit().putString("theme_42", "light").commit()
        val topCatJson = JSONObject(HomeWidgetPlugin.getData(context).getString("native_widgets_v2", null)!!)
        topCatJson.getJSONObject("widgets").getJSONObject("top_categories")
            .getJSONArray("rows").getJSONObject(0)
            .put("color", 0xFF8B5CF6L)
            .put("tone", "positive")
            .put("progress", 0.5)
        HomeWidgetPlugin.getData(context).edit().putString("native_widgets_v2", topCatJson.toString()).commit()
        val topCat = render(WalletWidgets.specs["TopCategoriesWidgetProvider"]!!, 360, 320)
        val firstRow = topCat.findViewById<ViewGroup>(R.id.wallet_rows).getChildAt(0)
        val firstRowBar = firstRow.findViewById<android.widget.ProgressBar>(R.id.wallet_row_progress)
        assertEquals(
            android.graphics.Color.parseColor("#137A3A"),
            firstRowBar.progressTintList?.defaultColor,
        )
        assertEquals(
            View.VISIBLE,
            firstRow.findViewById<android.widget.ImageView>(R.id.wallet_row_dot).visibility,
        )
        assertEquals(
            android.graphics.Color.parseColor("#137A3A"),
            WalletWidgetProvider.resolveRowToneColor(
                specId = "top_categories",
                explicitColor = 0xFF8B5CF6.toInt(),
                rowTone = "positive",
                positive = android.graphics.Color.parseColor("#137A3A"),
                negative = android.graphics.Color.parseColor("#B3261E"),
                accent = android.graphics.Color.parseColor("#2563EB"),
            ),
        )
        context.getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
            .edit().putString("theme_42", "dark").commit()
        val topCatDark = render(WalletWidgets.specs["TopCategoriesWidgetProvider"]!!, 360, 320)
        val firstRowDark = topCatDark.findViewById<ViewGroup>(R.id.wallet_rows).getChildAt(0)
        val firstRowBarDark = firstRowDark.findViewById<android.widget.ProgressBar>(R.id.wallet_row_progress)
        assertEquals(
            android.graphics.Color.parseColor("#8ED99F"),
            firstRowBarDark.progressTintList?.defaultColor,
        )
        assertEquals(
            android.graphics.Color.parseColor("#8ED99F"),
            WalletWidgetProvider.resolveRowToneColor(
                specId = "top_categories",
                explicitColor = 0xFF8B5CF6.toInt(),
                rowTone = "positive",
                positive = android.graphics.Color.parseColor("#8ED99F"),
                negative = android.graphics.Color.parseColor("#F2B8B5"),
                accent = android.graphics.Color.parseColor("#93C5FD"),
            ),
        )
    }

    @Test fun allWidgetInfoXmlUseMatchingLightAndNightPickerPreviewsWithoutStaleLayoutOverride() {
        val resRoot = java.io.File("src/main/res")
        val xmlFiles = java.io.File(resRoot, "xml").listFiles { f ->
            f.name.startsWith("widget_") && f.name.endsWith("_info.xml")
        } ?: emptyArray()
        assertEquals(17, xmlFiles.size)
        for (file in xmlFiles) {
            val content = file.readText()
            // Below Android 12 a declared configure activity always opens on drop.
            assertFalse("${file.name} must not launch a configuration prompt on drop before Android 12",
                content.contains("android:configure="))
            assertFalse("${file.name} must not override previewImage with placeholder previewLayout",
                content.contains("android:previewLayout="))
            val match = Regex("""android:previewImage="@drawable/(widget_preview_[^"]+)"""").find(content)
            assertNotNull("${file.name} must declare android:previewImage", match)
            val drawableName = match!!.groupValues[1]
            val lightFile = java.io.File(resRoot, "drawable-nodpi/$drawableName.png")
            val nightFile = java.io.File(resRoot, "drawable-night-nodpi/$drawableName.png")
            assertTrue("Missing light preview: $lightFile", lightFile.isFile && lightFile.length() > 10_000)
            assertTrue("Missing night preview: $nightFile", nightFile.isFile && nightFile.length() > 10_000)
        }
    }

    @Test fun everyWidgetIsReconfigurableOnAndroid12WithoutAPromptOnDrop() {
        val resRoot = java.io.File("src/main/res")
        val baseFiles = java.io.File(resRoot, "xml").listFiles { f ->
            f.name.startsWith("widget_") && f.name.endsWith("_info.xml")
        } ?: emptyArray()
        val v31Names = java.io.File(resRoot, "xml-v31").listFiles { f ->
            f.name.startsWith("widget_") && f.name.endsWith("_info.xml")
        }?.map { it.name }?.toSet() ?: emptySet()
        assertEquals(baseFiles.map { it.name }.toSet(), v31Names)
        val configureAttrs = Regex(
            """\s*android:configure="com\.joelpjoji\.one\.wallet\.WalletWidgetConfigActivity"""" +
                """\s*android:widgetFeatures="reconfigurable\|configuration_optional"""",
        )
        fun normalized(text: String) = text.replace("\r\n", "\n")
        for (base in baseFiles) {
            val v31 = normalized(java.io.File(resRoot, "xml-v31/${base.name}").readText())
            assertEquals("${base.name} must declare the configure activity exactly once on Android 12+",
                1, configureAttrs.findAll(v31).count())
            assertEquals("xml-v31/${base.name} must only add the configure attributes to xml/${base.name}",
                normalized(base.readText()), v31.replace(configureAttrs, ""))
        }
        val manifest = java.io.File("src/main/AndroidManifest.xml").readText()
        val activity = Regex(
            """<activity\s+android:name="\.WalletWidgetConfigActivity"[\s\S]*?</activity>""",
        ).find(manifest)?.value
        assertNotNull("WalletWidgetConfigActivity must be declared", activity)
        assertTrue(activity!!.contains("""android:exported="true""""))
        assertTrue(activity.contains("android.appwidget.action.APPWIDGET_CONFIGURE"))
    }
}
