package com.joelpjoji.one.wallet

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.os.Build
import android.view.WindowInsets
import androidx.core.view.WindowCompat
import android.widget.Button
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView
import android.widget.TextView

class WalletWidgetConfigActivity : Activity() {
    private var selectedTheme = "app"
    private var hiddenChoice: CheckBox? = null

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("theme", selectedTheme)
        outState.putBoolean("hidden", hiddenChoice?.isChecked ?: false)
        super.onSaveInstanceState(outState)
    }

    private fun syncSecureWindowFlag() {
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            if (prefs.getBoolean("flutter.one_wallet.device.app_lock.enabled.v1", false) ||
                prefs.getBoolean("flutter.one_wallet.device.privacy_mode.v1", false)
            ) {
                window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
            }
        } catch (error: Exception) {
            android.util.Log.w("1WalletWidgets", "FLAG_SECURE sync failed: ${error.javaClass.simpleName}")
        }
    }

    override fun onResume() {
        super.onResume()
        syncSecureWindowFlag()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.enableEdgeToEdge(window)
        super.onCreate(savedInstanceState)
        syncSecureWindowFlag()
        setResult(RESULT_CANCELED)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val manager = AppWidgetManager.getInstance(this)
        val info = manager.getAppWidgetInfo(id)
        val provider = if (info?.provider?.packageName == packageName) {
            info.provider.shortClassName.substringAfterLast('.')
        } else {
            null
        }
        val spec = WalletWidgets.specs[provider]
        if (spec == null) {
            android.util.Log.w("1WalletWidgets", "Configuration requested for an invalid widget")
            finish()
            return
        }
        val config = getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        val dp = resources.displayMetrics.density
        val dark = resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        val savedSnapshot = try {
            es.antonborri.home_widget.HomeWidgetPlugin.getData(this)
                .getString("native_widgets_v2", null)
        } catch (error: Exception) {
            android.util.Log.w("1WalletWidgets", "Appearance load failed: ${error.javaClass.simpleName}")
            null
        }
        val palette = try {
            savedSnapshot
                ?.let { org.json.JSONObject(it).optJSONObject("appearance") }
                ?.optJSONObject(if (dark) "dark" else "light")
        } catch (error: Exception) {
            android.util.Log.w("1WalletWidgets", "Appearance parse failed: ${error.javaClass.simpleName}")
            null
        }
        val foreground = WalletWidgetAppearance.color(palette, "foreground", if (dark) "#F1F5F9" else "#0F172A")
        val secondary = WalletWidgetAppearance.color(palette, "secondary", if (dark) "#94A3B8" else "#475569")
        val accent = WalletWidgetAppearance.color(palette, "primary", if (dark) "#FFB2B9" else "#BA1A36")
        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding((24 * dp).toInt(), (32 * dp).toInt(), (24 * dp).toInt(), (24 * dp).toInt())
        }
        fun text(res: Int, size: Float = 16f) = TextView(this).apply {
            setText(res); textSize = size
            typeface = WalletWidgetAppearance.font(this@WalletWidgetConfigActivity, size >= 20)
            setTextColor(if (size >= 20) foreground else secondary)
            setPadding(0, (12 * dp).toInt(), 0, (12 * dp).toInt())
        }
        body.addView(text(spec.title, 26f))
        body.addView(text(R.string.widget_config_sizes))
        val previewHost = LinearLayout(this)
        body.addView(previewHost, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, (240 * dp).toInt()))
        body.addView(text(R.string.widget_config_appearance, 20f))
        val choices = listOf(
            "app" to R.string.widget_config_app,
            "system" to R.string.widget_config_system,
            "light" to R.string.widget_config_light,
            "dark" to R.string.widget_config_dark,
            "amoled" to R.string.widget_config_amoled,
        )
        val radios = RadioGroup(this)
        var theme = savedInstanceState?.getString("theme") ?: config.getString("theme_$id", "app")!!
        if (choices.none { it.first == theme }) theme = "app"
        selectedTheme = theme
        for ((value, label) in choices) {
            radios.addView(RadioButton(this).apply {
                this.id = View.generateViewId()
                tag = value; setText(label); minHeight = (48 * dp).toInt()
                typeface = WalletWidgetAppearance.font(this@WalletWidgetConfigActivity)
                isChecked = theme == value
            })
        }
        body.addView(radios)
        val hidden = CheckBox(this).apply {
            setText(R.string.widget_config_hide)
            isChecked = savedInstanceState?.getBoolean("hidden") ?: config.getBoolean("hidden_$id", false)
            minHeight = (48 * dp).toInt()
            typeface = WalletWidgetAppearance.font(this@WalletWidgetConfigActivity)
        }
        hiddenChoice = hidden
        fun updatePreview() {
            previewHost.removeAllViews()
            val width = (resources.displayMetrics.widthPixels / dp - 48).coerceAtLeast(160f)
            val preview = WalletWidgetProvider.render(this, spec, id, width, 240f,
                resources.configuration.fontScale, theme, hidden.isChecked).apply(this, previewHost)
            // A preview must not launch sensitive screens from configuration.
            fun disable(view: View) {
                view.isEnabled = false
                view.isClickable = false
                if (view is ViewGroup) for (i in 0 until view.childCount) disable(view.getChildAt(i))
            }
            disable(preview)
            previewHost.addView(preview)
        }
        radios.setOnCheckedChangeListener { group, checked ->
            val selectedButton = group.findViewById<RadioButton>(checked) ?: return@setOnCheckedChangeListener
            val tagValue = selectedButton.tag as? String ?: return@setOnCheckedChangeListener
            theme = tagValue
            selectedTheme = theme
            updatePreview()
        }
        hidden.setOnCheckedChangeListener { _, _ -> updatePreview() }
        updatePreview()
        body.addView(hidden)
        body.addView(text(R.string.widget_config_privacy))
        body.addView(Button(this).apply {
            setText(R.string.widget_config_save)
            typeface = WalletWidgetAppearance.font(this@WalletWidgetConfigActivity, true)
            isAllCaps = false
            setTextColor(accent)
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = 28 * dp
                setColor(accent and 0x00FFFFFF or 0x1A000000)
                setStroke((dp * 0.5f).toInt().coerceAtLeast(1), accent and 0x00FFFFFF or 0x33000000)
            }
            minHeight = (48 * dp).toInt()
            setOnClickListener {
                config.edit().putString("theme_$id", theme).putBoolean("hidden_$id", hidden.isChecked).apply()
                WalletWidgets.refresh(this@WalletWidgetConfigActivity)
                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                finish()
            }
        })
        body.addView(Button(this).apply {
            setText(R.string.widget_config_cancel)
            typeface = WalletWidgetAppearance.font(this@WalletWidgetConfigActivity, true)
            isAllCaps = false
            setTextColor(accent)
            background = android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT)
            minHeight = (48 * dp).toInt()
            setOnClickListener { finish() }
        })
        setContentView(ScrollView(this).apply {
            addView(body)
            setOnApplyWindowInsetsListener { view, insets ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val bars = insets.getInsets(WindowInsets.Type.systemBars())
                    view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                } else {
                    @Suppress("DEPRECATION")
                    view.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                        insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
                }
                insets
            }
        })
    }
}
