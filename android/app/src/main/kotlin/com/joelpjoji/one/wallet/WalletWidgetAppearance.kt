package com.joelpjoji.one.wallet

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import org.json.JSONObject

/** Native equivalents of the exported Flutter theme and HomeWidgetCard tokens. */
object WalletWidgetAppearance {
    fun font(context: Context, bold: Boolean = false): Typeface =
        if (Build.VERSION.SDK_INT >= 26) context.resources.getFont(
            if (bold) R.font.wallet_inter_bold else R.font.wallet_inter_regular)
        else Typeface.createFromAsset(context.assets,
            "flutter_assets/assets/fonts/Inter-${if (bold) "Bold" else "Regular"}.ttf")

    fun panel(width: Int, height: Int, radius: Float, fill: Int, outline: Int, stroke: Float): Bitmap {
        val bitmap = Bitmap.createBitmap(width.coerceAtLeast(1), height.coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill }
        val bounds = android.graphics.RectF(0f, 0f, bitmap.width.toFloat(), bitmap.height.toFloat())
        canvas.drawRoundRect(bounds, radius, radius, paint)
        paint.color = outline
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = stroke
        bounds.inset(stroke / 2, stroke / 2)
        canvas.drawRoundRect(bounds, radius, radius, paint)
        return bitmap
    }

    fun icon(context: Context, codePoint: Int, color: Int, size: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color and 0x00FFFFFF or 0x29000000 }
        canvas.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), size / 3f, size / 3f, paint)
        paint.apply {
            this.color = color
            typeface = if (Build.VERSION.SDK_INT >= 26) context.resources.getFont(R.font.wallet_material_icons)
                else Typeface.createFromAsset(context.assets, "flutter_assets/fonts/MaterialIcons-Regular.otf")
            textSize = size * 24f / 42
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(String(Character.toChars(codePoint)), size / 2f,
            (size - paint.ascent() - paint.descent()) / 2f, paint)
        return bitmap
    }

    fun color(palette: JSONObject?, name: String, fallback: String): Int =
        if (palette?.has(name) == true) palette.getLong(name).toInt() else android.graphics.Color.parseColor(fallback)
}
