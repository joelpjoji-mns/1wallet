package com.joelpjoji.one.wallet

import android.app.Activity
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetHostView
import android.appwidget.AppWidgetManager
import android.graphics.Rect
import android.graphics.Bitmap
import android.graphics.Canvas
import android.content.res.Configuration
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.os.Build
import android.view.WindowInsets
import android.view.View
import android.view.ViewGroup
import android.util.SizeF
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONObject
import java.io.File

/** Debug-only real AppWidgetHost for repeatable native visual and resize checks. */
class WidgetQaActivity : Activity() {
    private lateinit var host: AppWidgetHost

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            setContentView(TextView(this).apply { text = "Native widget QA requires Android 12 or later." })
            return
        }
        val manager = AppWidgetManager.getInstance(this)
        if (intent.hasExtra("inspectWidgetId")) {
            val id = intent.getIntExtra("inspectWidgetId", -1)
            android.util.Log.i("WidgetQa", "Launcher widget $id: ${manager.getAppWidgetOptions(id)}")
            finish()
            return
        }
        if (intent.getBooleanExtra("exportPreviews", false)) {
            val night = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
            val directory = File(filesDir, if (night) "previews-dark" else "previews-light")
            check(directory.exists() || directory.mkdirs())
            val width = (360 * resources.displayMetrics.density).toInt()
            val height = (140 * resources.displayMetrics.density).toInt()
            for (name in WalletWidgets.specs.keys) {
                val info = manager.installedProviders.first {
                    it.provider == ComponentName(packageName, "$packageName.$name")
                }
                val preview = RemoteViews(packageName, info.initialLayout).apply(this, null)
                preview.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
                preview.layout(0, 0, width, height)
                val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                preview.draw(Canvas(bitmap))
                val imageName = resources.getResourceEntryName(info.previewImage)
                File(directory, "$imageName.png").outputStream().use {
                    check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                }
                bitmap.recycle()
            }
            setContentView(TextView(this).apply { text = "Exported 18 native launcher previews." })
            return
        }
        host = AppWidgetHost(this, 2048)
        host.deleteHost()
        val snapshotFile = File(filesDir, "widget-qa.json")
        if (snapshotFile.exists()) {
            val snapshot = JSONObject(snapshotFile.readText())
            intent.getStringExtra("state")?.let { snapshot.put("availability", it) }
            if (intent.getBooleanExtra("stale", false)) snapshot.put("updatedAt",
                System.currentTimeMillis() - 48 * 60 * 60 * 1000L)
            HomeWidgetPlugin.getData(this).edit().putString("native_widgets_v2", snapshot.toString()).commit()
        }
        val density = resources.displayMetrics.density
        val width = intent.getIntExtra("width", 360)
        val height = intent.getIntExtra("height", 240)
        val start = intent.getIntExtra("start", 0)
        val count = intent.getIntExtra("count", 18)
        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding((8 * density).toInt(), (24 * density).toInt(), (8 * density).toInt(), 0)
        }
        val configurations = getSharedPreferences("wallet_widget_config", Context.MODE_PRIVATE)
        for ((name, spec) in WalletWidgets.specs.entries.drop(start).take(count)) {
            val id = host.allocateAppWidgetId()
            val component = ComponentName(packageName, "$packageName.$name")
            check(manager.bindAppWidgetIdIfAllowed(id, component)) {
                "Grant binding on the disposable emulator: adb shell appwidget grantbind --package $packageName --user 0"
            }
            configurations.edit().putString("theme_$id", intent.getStringExtra("theme") ?: "system").commit()
            body.addView(TextView(this).apply { text = "${getString(spec.title)} · $width × $height"; textSize = 14f })
            val view = host.createView(this, id, manager.getAppWidgetInfo(id))
            val padding = AppWidgetHostView.getDefaultPaddingForWidget(this, component, Rect())
            body.addView(view, LinearLayout.LayoutParams(
                (width * density).toInt() + padding.left + padding.right,
                (height * density).toInt() + padding.top + padding.bottom).apply {
                bottomMargin = (12 * density).toInt()
            })
            // Exercise the platform sizing API, not a stretched preview image.
            view.updateAppWidgetSize(Bundle(), listOf(SizeF(
                width + (padding.left + padding.right) / density,
                height + (padding.top + padding.bottom) / density)))
            sendBroadcast(android.content.Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .setComponent(component).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(id)))
            fun verify(attempt: Int = 0) {
                val root = view.findViewById<View>(R.id.wallet_root)
                if ((root == null || !root.isLaidOut) && attempt < 100) {
                    view.postDelayed({ verify(attempt + 1) }, 50)
                    return
                }
                check(root != null) { "Native RemoteViews did not load: ${spec.id}" }
                check(kotlin.math.abs(root.width - width * density) <= 2 &&
                    kotlin.math.abs(root.height - height * density) <= 2) {
                    "Incorrect content size: ${spec.id}, ${root.width} x ${root.height}"
                }
                fun checkBounds(child: View, offset: Int = 0) {
                    if (child.visibility != View.VISIBLE) return
                    val top = offset + child.top
                    if (child is TextView && child.text.isNotEmpty()) {
                        check(top + child.height <= root.height) { "Native text overflow: ${spec.id}, ${child.text}" }
                        if (child.ellipsize == null) check((child.layout?.height ?: 0) <= child.height - child.compoundPaddingTop - child.compoundPaddingBottom) {
                            "Clipped native text: ${spec.id}, ${child.text}"
                        }
                    }
                    if (child is ViewGroup) for (i in 0 until child.childCount) checkBounds(child.getChildAt(i), top)
                }
                checkBounds(root, -root.top)
                android.util.Log.i("WidgetQa", "Verified ${spec.id} $width x $height")
            }
            view.post { verify() }
        }
        host.startListening()
        setContentView(ScrollView(this).apply {
            addView(body)
            setOnApplyWindowInsetsListener { view, insets ->
                val bars = insets.getInsets(WindowInsets.Type.systemBars())
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        })
    }

    override fun onDestroy() {
        if (::host.isInitialized) {
            host.stopListening()
            host.deleteHost()
        }
        super.onDestroy()
    }
}
