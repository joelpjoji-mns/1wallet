package com.joelpjoji.one.wallet

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/**
 * Native rendering primitives mirroring 1Wallet's Flutter HomeWidgetCard,
 * HomeFlowPanel, HomeLiveProgressBar, and design tokens.
 */
object WalletWidgetAppearance {
    fun font(context: Context, bold: Boolean = false): Typeface =
        if (Build.VERSION.SDK_INT >= 26) {
            context.resources.getFont(
                if (bold) R.font.wallet_inter_bold else R.font.wallet_inter_regular,
            )
        } else {
            Typeface.createFromAsset(
                context.assets,
                "flutter_assets/assets/fonts/Inter-${if (bold) "Bold" else "Regular"}.ttf",
            )
        }

    fun panel(
        width: Int,
        height: Int,
        radius: Float,
        fill: Int,
        outline: Int,
        stroke: Float,
        dark: Boolean = false,
    ): Bitmap {
        val w = width.coerceAtLeast(2)
        val h = height.coerceAtLeast(2)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val bounds = RectF(0f, 0f, w.toFloat(), h.toFloat())
        val inset = stroke / 2f
        val inner = RectF(bounds).apply { inset(inset, inset) }
        val r = radius.coerceAtMost(minOf(w, h) / 2f)

        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill }
        canvas.drawRoundRect(inner, r, r, fillPaint)

        // Subtle vertical top sheen for depth on dark & AMOLED surfaces.
        if (dark) {
            val sheen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(
                    0f, 0f, 0f, h * 0.42f,
                    0x0CFFFFFF, 0x00FFFFFF,
                    Shader.TileMode.CLAMP,
                )
            }
            canvas.drawRoundRect(inner, r, r, sheen)
        }

        if (stroke > 0f && Color.alpha(outline) != 0) {
            val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = outline
                style = Paint.Style.STROKE
                strokeWidth = stroke
            }
            canvas.drawRoundRect(inner, r, r, strokePaint)
        }
        return bitmap
    }

    fun tintedBox(
        width: Int,
        height: Int,
        radius: Float,
        fill: Int,
        outline: Int,
        stroke: Float,
    ): Bitmap {
        val w = width.coerceAtLeast(2)
        val h = height.coerceAtLeast(2)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val r = radius.coerceAtMost(minOf(w, h) / 2f)
        val rect = RectF(stroke / 2f, stroke / 2f, w - stroke / 2f, h - stroke / 2f)
        canvas.drawRoundRect(rect, r, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill })
        if (stroke > 0f && Color.alpha(outline) > 0) {
            canvas.drawRoundRect(
                rect, r, r,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = outline
                    style = Paint.Style.STROKE
                    strokeWidth = stroke
                },
            )
        }
        return bitmap
    }

    fun icon(context: Context, codePoint: Int, color: Int, size: Int): Bitmap {
        val s = size.coerceAtLeast(16)
        val bitmap = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        // Exact mirror of Flutter HomeWidgetReorderableIcon:
        // flat rounded squircle (color @ 16%), zero outline border.
        val radius = s * 0.25f
        val rect = RectF(0f, 0f, s.toFloat(), s.toFloat())
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = withAlpha(color, 0x29)
        }
        canvas.drawRoundRect(rect, radius, radius, bgPaint)
        val glyphPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            typeface = if (Build.VERSION.SDK_INT >= 26) {
                context.resources.getFont(R.font.wallet_material_icons)
            } else {
                Typeface.createFromAsset(context.assets, "flutter_assets/fonts/MaterialIcons-Regular.otf")
            }
            textSize = s * 0.57f
            textAlign = Paint.Align.CENTER
        }
        val text = String(Character.toChars(codePoint))
        canvas.drawText(
            text,
            s / 2f,
            (s - glyphPaint.ascent() - glyphPaint.descent()) / 2f,
            glyphPaint,
        )
        return bitmap
    }

    fun dot(color: Int, size: Int): Bitmap {
        val s = size.coerceAtLeast(6)
        val bitmap = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawCircle(s / 2f, s / 2f, s / 2f - 0.5f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
        })
        return bitmap
    }

    fun progressBar(
        width: Int,
        height: Int,
        progress: Float,
        fillColor: Int,
        trackColor: Int,
    ): Bitmap {
        val w = width.coerceAtLeast(24)
        val h = height.coerceAtLeast(6)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val r = h / 2f
        val trackRect = RectF(0f, 0f, w.toFloat(), h.toFloat())
        canvas.drawRoundRect(trackRect, r, r, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = trackColor
        })
        val clamped = progress.coerceIn(0f, 1f)
        if (clamped > 0.005f) {
            val fillWidth = (w * clamped).coerceAtLeast(h.toFloat())
            val fillRect = RectF(0f, 0f, fillWidth, h.toFloat())
            val gradPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(
                    0f, 0f, fillWidth, 0f,
                    withAlpha(fillColor, 0xCC),
                    fillColor,
                    Shader.TileMode.CLAMP,
                )
            }
            canvas.drawRoundRect(fillRect, r, r, gradPaint)
        }
        return bitmap
    }

    fun splitBar(
        width: Int,
        height: Int,
        leftRatio: Float,
        leftColor: Int,
        rightColor: Int,
        trackColor: Int,
    ): Bitmap {
        val w = width.coerceAtLeast(24)
        val h = height.coerceAtLeast(6)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val r = h / 2f
        val trackPath = Path().apply {
            addRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), r, r, Path.Direction.CW)
        }
        canvas.save()
        canvas.clipPath(trackPath)
        canvas.drawColor(trackColor)
        val clamped = leftRatio.coerceIn(0f, 1f)
        val splitX = w * clamped
        if (clamped > 0.005f) {
            canvas.drawRect(0f, 0f, splitX, h.toFloat(), Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = leftColor
            })
        }
        if (clamped < 0.995f) {
            val gap = if (clamped > 0.01f) 3f else 0f
            canvas.drawRect(splitX + gap, 0f, w.toFloat(), h.toFloat(), Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = rightColor
            })
        }
        canvas.restore()
        return bitmap
    }

    fun currencyChips(
        context: Context,
        width: Int,
        height: Int,
        chips: JSONArray,
        textColor: Int,
        bgColor: Int,
        outlineColor: Int,
    ): Bitmap {
        val w = width.coerceAtLeast(120)
        val h = height.coerceAtLeast(28)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, true)
            textSize = (h * 0.44f).coerceIn(14f, 22f)
            color = textColor
            fontFeatureSettings = "tnum"
        }
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = bgColor }
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = outlineColor
            style = Paint.Style.STROKE
            strokeWidth = 1.5f
        }
        var x = 1f
        val padH = (h * 0.42f).coerceAtLeast(10f)
        val gap = (h * 0.25f).coerceAtLeast(8f)
        val radius = h / 2f
        val count = minOf(3, chips.length())
        for (i in 0 until count) {
            val text = chips.optString(i, "").takeIf { it.isNotEmpty() } ?: continue
            val tw = textPaint.measureText(text)
            val pillW = tw + padH * 2f
            if (x + pillW > w - 1f && i > 0) break
            val drawW = pillW.coerceAtMost(w - x - 1f)
            val rect = RectF(x, 1.5f, x + drawW, h - 1.5f)
            canvas.drawRoundRect(rect, radius, radius, bgPaint)
            canvas.drawRoundRect(rect, radius, radius, strokePaint)
            val baseline = (h - textPaint.ascent() - textPaint.descent()) / 2f
            canvas.save()
            canvas.clipRect(rect)
            canvas.drawText(text, x + padH, baseline, textPaint)
            canvas.restore()
            x += drawW + gap
        }
        return bitmap
    }

    fun barChart(
        context: Context,
        width: Int,
        height: Int,
        bars: JSONArray,
        maxLabel: String?,
        accentColor: Int,
        secondaryColor: Int,
        gridColor: Int,
        dark: Boolean,
    ): Bitmap {
        val w = width.coerceAtLeast(160)
        val h = height.coerceAtLeast(80)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val count = bars.length().coerceAtMost(7)
        if (count == 0) return bitmap

        // Subtle inner card container matching Flutter MiniLineChart.
        val cardFill = if (dark) 0x0FFFFFFF else 0x080F172A
        val cardStroke = withAlpha(gridColor, if (dark) 0x3A else 0x2E)
        val cardRect = RectF(1f, 1f, w - 1f, h - 1f)
        canvas.drawRoundRect(cardRect, 18f, 18f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = cardFill })
        canvas.drawRoundRect(
            cardRect, 18f, 18f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = cardStroke
                style = Paint.Style.STROKE
                strokeWidth = 1.5f
            },
        )

        val axisSp = (h * 0.112f).coerceIn(15f, 23f)
        val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, false)
            textSize = axisSp
            color = secondaryColor
            fontFeatureSettings = "tnum"
        }
        val boldLabelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, true)
            textSize = axisSp
            color = accentColor
            textAlign = Paint.Align.CENTER
        }

        val yLabelW = if (!maxLabel.isNullOrEmpty()) {
            maxOf(labelPaint.measureText(maxLabel), labelPaint.measureText("0")) + 18f
        } else {
            16f
        }
        val padLeft = yLabelW.coerceIn(16f, w * 0.22f)
        val padRight = 14f
        val padTop = 16f
        val padBottom = (axisSp + 14f).coerceAtLeast(26f)
        val plotW = (w - padLeft - padRight).coerceAtLeast(40f)
        val plotH = (h - padTop - padBottom).coerceAtLeast(24f)

        val gridPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(gridColor, 0x45)
            strokeWidth = 1.2f
            pathEffect = DashPathEffect(floatArrayOf(5f, 7f), 0f)
        }
        canvas.drawLine(padLeft, padTop, w - padRight, padTop, gridPaint)
        canvas.drawLine(padLeft, padTop + plotH / 2f, w - padRight, padTop + plotH / 2f, gridPaint)
        canvas.drawLine(
            padLeft, padTop + plotH, w - padRight, padTop + plotH,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(gridColor, 0x70)
                strokeWidth = 1.5f
            },
        )

        if (!maxLabel.isNullOrEmpty()) {
            labelPaint.textAlign = Paint.Align.RIGHT
            canvas.drawText(maxLabel, padLeft - 8f, padTop + axisSp * 0.35f, labelPaint)
            canvas.drawText("0", padLeft - 8f, padTop + plotH + axisSp * 0.2f, labelPaint)
        }

        val slotW = plotW / count
        val barW = (slotW * 0.44f).coerceIn(8f, 34f)
        labelPaint.textAlign = Paint.Align.CENTER
        for (i in 0 until count) {
            val item = bars.optJSONObject(i) ?: continue
            val ratio = item.optDouble("ratio", 0.0).toFloat().coerceIn(0f, 1f)
            val label = item.optString("label", "")
            val isToday = item.optBoolean("today", false)
            val cx = padLeft + slotW * i + slotW / 2f
            val barH = (plotH * ratio).coerceAtLeast(if (ratio > 0.01f) 6f else 2f)
            val rect = RectF(cx - barW / 2f, padTop + plotH - barH, cx + barW / 2f, padTop + plotH)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = when {
                    ratio <= 0.01f -> withAlpha(gridColor, 0x35)
                    isToday -> accentColor
                    else -> withAlpha(accentColor, 0x85)
                }
            }
            val r = (barW / 2f).coerceAtMost(8f)
            canvas.drawRoundRect(rect, r, r, paint)
            canvas.drawText(
                label, cx, h - 9f,
                if (isToday) boldLabelPaint else labelPaint,
            )
        }
        return bitmap
    }

    fun sparkline(
        context: Context,
        width: Int,
        height: Int,
        chart: JSONArray,
        lineColor: Int,
        gridColor: Int,
        surfaceColor: Int,
        chartMeta: JSONObject? = null,
        dark: Boolean = false,
        secondaryColor: Int = gridColor,
    ): Bitmap {
        val w = width.coerceAtLeast(160)
        val h = height.coerceAtLeast(72)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)

        val yTicks = chartMeta?.optJSONArray("yTicks")
        val xTicks = chartMeta?.optJSONArray("xTicks")
        val nicePoints = chartMeta?.optJSONArray("points")
        val points = if (nicePoints != null && nicePoints.length() >= 2) nicePoints else chart
        val hasYAxis = yTicks != null && yTicks.length() >= 2
        val hasXAxis = xTicks != null && xTicks.length() >= 2

        // Subtle inner card container matching Flutter MiniLineChart.
        val cardFill = if (dark) 0x0FFFFFFF else 0x080F172A
        val cardStroke = withAlpha(gridColor, if (dark) 0x3A else 0x2E)
        val cardRect = RectF(1f, 1f, w - 1f, h - 1f)
        canvas.drawRoundRect(cardRect, 18f, 18f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = cardFill })
        canvas.drawRoundRect(
            cardRect, 18f, 18f,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = cardStroke
                style = Paint.Style.STROKE
                strokeWidth = 1.5f
            },
        )

        val axisSp = (h * 0.11f).coerceIn(15f, 23f)
        val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, false)
            textSize = axisSp
            color = secondaryColor
            fontFeatureSettings = "tnum"
        }
        val boldAxisPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, true)
            textSize = axisSp
            color = lineColor
            fontFeatureSettings = "tnum"
        }

        var padLeft = 16f
        if (hasYAxis) {
            var maxLabelW = 0f
            for (i in 0 until yTicks.length()) {
                val lbl = yTicks.optJSONObject(i)?.optString("label", "") ?: ""
                maxLabelW = maxOf(maxLabelW, labelPaint.measureText(lbl))
            }
            padLeft = (maxLabelW + 24f).coerceIn(52f, w * 0.25f)
        }
        val padRight = 18f
        val padTop = 16f
        val padBottom = if (hasXAxis) (axisSp + 16f).coerceAtLeast(28f) else 14f
        val plotW = (w - padLeft - padRight).coerceAtLeast(48f)
        val plotH = (h - padTop - padBottom).coerceAtLeast(28f)

        val gridPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(gridColor, 0x42)
            strokeWidth = 1.2f
            pathEffect = DashPathEffect(floatArrayOf(5f, 7f), 0f)
        }

        // Horizontal gridlines & left Y-axis labels matching Flutter BalanceTrendHomeWidget.
        if (hasYAxis) {
            labelPaint.textAlign = Paint.Align.RIGHT
            for (i in 0 until yTicks.length()) {
                val tick = yTicks.optJSONObject(i) ?: continue
                val pos = tick.optDouble("pos", 0.0).toFloat().coerceIn(0f, 1f)
                val y = padTop + plotH * (1f - pos)
                canvas.drawLine(padLeft, y, w - padRight, y, gridPaint)
                val baseline = (y + axisSp * 0.34f).coerceIn(padTop + axisSp * 0.72f, padTop + plotH + 2f)
                canvas.drawText(tick.optString("label", ""), padLeft - 10f, baseline, labelPaint)
            }
        } else {
            for (i in 0..2) {
                val y = padTop + plotH * i / 2f
                canvas.drawLine(padLeft, y, w - padRight, y, gridPaint)
            }
        }

        // Vertical gridlines & bottom X-axis date labels.
        if (hasXAxis) {
            for (i in 0 until xTicks.length()) {
                val tick = xTicks.optJSONObject(i) ?: continue
                val pos = tick.optDouble("pos", 0.0).toFloat().coerceIn(0f, 1f)
                val isToday = tick.optBoolean("today", false)
                val x = padLeft + plotW * pos
                val vPaint = if (isToday) {
                    Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        color = withAlpha(lineColor, 0x66)
                        strokeWidth = 1.6f
                        pathEffect = DashPathEffect(floatArrayOf(6f, 5f), 0f)
                    }
                } else {
                    gridPaint
                }
                canvas.drawLine(x, padTop, x, padTop + plotH, vPaint)
                val lbl = tick.optString("label", "")
                val paint = if (isToday) boldAxisPaint else labelPaint
                paint.textAlign = when {
                    i == 0 -> Paint.Align.LEFT
                    i == xTicks.length() - 1 -> Paint.Align.RIGHT
                    else -> Paint.Align.CENTER
                }
                val textX = when {
                    i == 0 -> padLeft
                    i == xTicks.length() - 1 -> w - padRight
                    else -> x
                }
                canvas.drawText(lbl, textX, h - 9f, paint)
            }
        }

        // Solid zero baseline when values cross zero.
        if (chartMeta != null && chartMeta.has("zeroPos") && !chartMeta.isNull("zeroPos")) {
            val zPos = chartMeta.optDouble("zeroPos", Double.NaN)
            if (zPos.isFinite()) {
                val zy = padTop + plotH * (1f - zPos.toFloat().coerceIn(0f, 1f))
                canvas.drawLine(
                    padLeft, zy, w - padRight, zy,
                    Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        color = withAlpha(secondaryColor, 0x80)
                        strokeWidth = 1.8f
                    },
                )
            }
        }

        val count = points.length()
        if (count == 0) return bitmap
        val xs = FloatArray(count)
        val ys = FloatArray(count)
        for (i in 0 until count) {
            val value = points.optDouble(i, 0.0).toFloat().coerceIn(0f, 1f)
            xs[i] = padLeft + (if (count == 1) plotW / 2f else plotW * i / (count - 1).toFloat())
            ys[i] = padTop + plotH * (1f - value)
        }

        val linePath = Path()
        linePath.moveTo(xs[0], ys[0])
        if (count == 2) {
            linePath.lineTo(xs[1], ys[1])
        } else {
            for (i in 1 until count) {
                val prevX = xs[i - 1]
                val prevY = ys[i - 1]
                val midX = (prevX + xs[i]) / 2f
                val midY = (prevY + ys[i]) / 2f
                if (i == 1) {
                    linePath.lineTo(midX, midY)
                } else {
                    linePath.quadTo(prevX, prevY, midX, midY)
                }
                if (i == count - 1) {
                    linePath.lineTo(xs[i], ys[i])
                }
            }
        }

        // Gradient area fill underneath the curve.
        val fillPath = Path(linePath).apply {
            lineTo(xs[count - 1], padTop + plotH)
            lineTo(xs[0], padTop + plotH)
            close()
        }
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                0f, padTop, 0f, padTop + plotH,
                withAlpha(lineColor, 0x45),
                withAlpha(lineColor, 0x02),
                Shader.TileMode.CLAMP,
            )
            style = Paint.Style.FILL
        }
        canvas.drawPath(fillPath, fillPaint)

        // Soft halo stroke.
        canvas.drawPath(
            linePath,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = withAlpha(lineColor, 0x2C)
                strokeWidth = 9f
                style = Paint.Style.STROKE
                strokeJoin = Paint.Join.ROUND
                strokeCap = Paint.Cap.ROUND
            },
        )
        // Primary crisp curve.
        canvas.drawPath(
            linePath,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = lineColor
                strokeWidth = 3.8f
                style = Paint.Style.STROKE
                strokeJoin = Paint.Join.ROUND
                strokeCap = Paint.Cap.ROUND
            },
        )

        // Endpoint halo dot.
        val ex = xs[count - 1]
        val ey = ys[count - 1]
        canvas.drawCircle(ex, ey, 9.5f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = withAlpha(lineColor, 0x3A)
        })
        canvas.drawCircle(ex, ey, 5.5f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = lineColor
        })
        canvas.drawCircle(ex, ey, 2.3f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = surfaceColor
        })
        return bitmap
    }

    fun streakStrip(
        context: Context,
        width: Int,
        height: Int,
        days: JSONArray,
        positive: Int,
        negative: Int,
        secondary: Int,
        outline: Int,
    ): Bitmap {
        val w = width.coerceAtLeast(200)
        val h = height.coerceAtLeast(52)
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val count = days.length().coerceAtMost(7)
        if (count == 0) return bitmap
        val slotW = w.toFloat() / count
        val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = font(context, true)
            textSize = (h * 0.25f).coerceIn(14f, 22f)
            textAlign = Paint.Align.CENTER
        }
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        // Mirror Flutter NoSpendStreakHomeWidget: day letter over circle with check / X icon.
        val circleR = (h * 0.24f).coerceIn(12f, 22f)
        for (i in 0 until count) {
            val item = days.optJSONObject(i) ?: continue
            val label = item.optString("label", "")
            val spent = item.optBoolean("spent", false)
            val isToday = item.optBoolean("today", false)
            val cx = slotW * i + slotW / 2f
            val tone = if (spent) secondary else positive

            labelPaint.color = if (isToday) positive else secondary
            canvas.drawText(label, cx, h * 0.29f, labelPaint)

            val cy = h * 0.66f
            fillPaint.color = withAlpha(tone, if (spent) 0x26 else 0x33)
            canvas.drawCircle(cx, cy, circleR, fillPaint)
            strokePaint.color = if (spent) withAlpha(outline, 0x90) else positive
            strokePaint.strokeWidth = if (isToday) 3f else 2f
            canvas.drawCircle(cx, cy, circleR, strokePaint)

            val iconR = circleR * 0.44f
            strokePaint.color = tone
            strokePaint.strokeWidth = (circleR * 0.16f).coerceAtLeast(2.2f)
            if (!spent) {
                val p = Path().apply {
                    moveTo(cx - iconR * 0.85f, cy + iconR * 0.05f)
                    lineTo(cx - iconR * 0.2f, cy + iconR * 0.72f)
                    lineTo(cx + iconR * 0.9f, cy - iconR * 0.6f)
                }
                canvas.drawPath(p, strokePaint)
            } else {
                val xr = iconR * 0.68f
                canvas.drawLine(cx - xr, cy - xr, cx + xr, cy + xr, strokePaint)
                canvas.drawLine(cx + xr, cy - xr, cx - xr, cy + xr, strokePaint)
            }
        }
        return bitmap
    }

    fun withAlpha(color: Int, alpha: Int): Int =
        (color and 0x00FFFFFF) or ((alpha.coerceIn(0, 255)) shl 24)

    fun color(palette: JSONObject?, name: String, fallback: String): Int {
        if (palette == null || !palette.has(name) || palette.isNull(name)) {
            return Color.parseColor(fallback)
        }
        val raw = palette.opt(name)
        return when (raw) {
            is Number -> raw.toLong().toInt()
            is String -> try {
                Color.parseColor(raw)
            } catch (_: Exception) {
                Color.parseColor(fallback)
            }
            else -> Color.parseColor(fallback)
        }
    }
}
