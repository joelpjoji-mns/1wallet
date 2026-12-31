import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import 'home_components.dart';
import 'home_widget_models.dart';
import '../../widgets/date_range_popup.dart';
import '../../widgets/privacy_text.dart';

/// Leading icon hit area (48dp) + gap beside the title + gap before the controls.
const double _headerLeadingExtent =
    kMinInteractiveDimension + AppSpacing.sm + AppSpacing.xs;

double _longestWordWidth(BuildContext context, String text, TextStyle? style) {
  var widest = 0.0;
  for (final word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final painter = TextPainter(
      text: TextSpan(text: word, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  return widest;
}

class HomeWidgetCard extends StatelessWidget {
  const HomeWidgetCard({
    required this.title,
    required this.icon,
    required this.child,
    super.key,
    this.subtitle,
    this.iconColor,
    this.actionLabel,
    this.onAction,
    this.headerTrailing,
    this.dateFilter,
    this.onDateFilterChanged,
    this.dateFilterOptions = standardHomeDateFilterOptions,
    this.onIconTap,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Color? iconColor;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? headerTrailing;
  final Widget child;
  final String? dateFilter;
  final ValueChanged<String>? onDateFilterChanged;
  final List<String> dateFilterOptions;
  final VoidCallback? onIconTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final resolvedIconColor = iconColor ?? scheme.primary;
    final reorderScope = HomeWidgetCardReorderScope.maybeOf(context);

    final headerActions = <Widget>[
      if (reorderScope?.reorderMode ?? false) ...[
        GlassIconButton(
          semanticLabel: 'Move up ${reorderScope!.label}',
          icon: const Icon(Icons.keyboard_arrow_up_rounded),
          onPressed: reorderScope.canMoveUp ? reorderScope.onMoveUp : null,
          quality: GlassQuality.minimal,
        ),
        GlassIconButton(
          semanticLabel: 'Move down ${reorderScope.label}',
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: reorderScope.canMoveDown ? reorderScope.onMoveDown : null,
          quality: GlassQuality.minimal,
        ),
      ] else if (dateFilter != null && onDateFilterChanged != null)
        _buildDateDropdown(context)
      else if (actionLabel != null &&
          onAction != null &&
          headerTrailing == null)
        AppActionButton(
          label: actionLabel!,
          onPressed: onAction,
          compact: true,
          dense: true,
        ),
      ?headerTrailing,
    ];

    Widget headerRow({required double maxWidth}) {
      final titleStyle = theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w900,
      );
      final titleColumn = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      );
      final leading = HomeWidgetReorderableIcon(
        icon: icon,
        iconColor: resolvedIconColor,
        onTap: onIconTap ?? onAction,
        tooltip: actionLabel != null ? '$title: $actionLabel' : title,
      );
      // Controls get at most 45% of the width, and less when the longest
      // title word needs it; below 25% they drop under the title instead of
      // splitting a word.
      final actionsMaxWidth = math.min(
        maxWidth * 0.45,
        maxWidth -
            _headerLeadingExtent -
            _longestWordWidth(context, title, titleStyle),
      );
      if (headerActions.isNotEmpty && actionsMaxWidth < maxWidth * 0.25) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                leading,
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: titleColumn),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: headerActions,
            ),
          ],
        );
      }
      return Row(
        children: [
          leading,
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: titleColumn),
          if (headerActions.isNotEmpty) ...[
            const SizedBox(width: AppSpacing.xs),
            // Controls stay on the title line while every title word fits;
            // on narrow cards they scale down.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: actionsMaxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerEnd,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < headerActions.length; i++) ...[
                      if (i > 0) const SizedBox(width: AppSpacing.xs),
                      headerActions[i],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }

    Widget cardContent = Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) =>
                headerRow(maxWidth: constraints.maxWidth),
          ),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );

    final borderWidth = AppSurfaces.panelBorderWidth(context);
    final borderColor = AppSurfaces.panelBorderColor(context);
    final isAmoled = AppSurfaces.isAmoled(context);

    if (!isAmoled) {
      return RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: borderWidth > 0
                ? Border.all(color: borderColor, width: borderWidth)
                : null,
          ),
          child: GlassContainer.card(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.all(AppSpacing.sm),
            shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
            quality: GlassQuality.standard,
            child: cardContent,
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: AppSurfaces.panel(context),
        child: cardContent,
      ),
    );
  }

  Widget _buildDateDropdown(BuildContext context) {
    final filter = dateFilter!;
    final isCustom = filter.startsWith('custom:');
    final activeCustomLabel = isCustom
        ? homeWidgetDateLabel(filter)
        : 'Custom range';

    final options = <GlassDropdownOption<String>>[
      for (final option in dateFilterOptions)
        if (option == 'Custom range' || option == 'custom')
          GlassDropdownOption(
            isCustom ? filter : 'custom',
            activeCustomLabel,
            icon: Icons.date_range_rounded,
          )
        else
          GlassDropdownOption(option, homeWidgetDateLabel(option)),
      if (isCustom &&
          !dateFilterOptions.contains('Custom range') &&
          !dateFilterOptions.contains('custom'))
        GlassDropdownOption(
          filter,
          activeCustomLabel,
          icon: Icons.date_range_rounded,
        ),
    ];

    final matchedOption = dateFilterOptions.cast<String?>().firstWhere((opt) {
      if (opt == null) return false;
      if (opt == filter) return true;
      final o = opt.toLowerCase().replaceAll(RegExp(r'[\s_]'), '');
      final f = filter.toLowerCase().replaceAll(RegExp(r'[\s_]'), '');
      return o == f;
    }, orElse: () => null);

    final resolvedValue = isCustom
        ? filter
        : (matchedOption ??
              (dateFilterOptions.contains(filter)
                  ? filter
                  : (dateFilterOptions.isNotEmpty
                        ? dateFilterOptions.first
                        : filter)));

    return GlassDropdownPill<String>(
      scale: kHomeCornerControlScale,
      value: resolvedValue,
      options: options,
      semanticLabel: '$title date filter',
      onPrevious: onDateFilterChanged != null
          ? () {
              final shifted =
                  (resolvedValue == 'All time' ||
                      resolvedValue == 'all' ||
                      resolvedValue == 'allTime')
                  ? shiftDateFilter('This month', -1)
                  : shiftDateFilter(resolvedValue, -1);
              onDateFilterChanged!(shifted);
            }
          : null,
      onNext: onDateFilterChanged != null
          ? () {
              final shifted =
                  (resolvedValue == 'All time' ||
                      resolvedValue == 'all' ||
                      resolvedValue == 'allTime')
                  ? 'This month'
                  : shiftDateFilter(resolvedValue, 1);
              onDateFilterChanged!(shifted);
            }
          : null,
      onChanged: (selected) async {
        if (selected == 'Custom range' ||
            selected == 'custom' ||
            selected.startsWith('custom:')) {
          final initial =
              parseCustomDateRange(selected) ?? parseCustomDateRange(filter);
          final picked = await showAppDateRangePicker(
            context: context,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100),
            initialDateRange: initial,
            helpText: 'Select date range for $title',
          );
          if (picked != null) {
            final key = formatCustomDateRangeKey(picked);
            onDateFilterChanged!(key);
          }
        } else {
          onDateFilterChanged!(selected);
        }
      },
    );
  }
}

class HomeWidgetReorderableIcon extends StatelessWidget {
  const HomeWidgetReorderableIcon({
    required this.icon,
    required this.iconColor,
    super.key,
    this.size = 42,
    this.iconSize = 24,
    this.borderRadius = AppRadii.md,
    this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final Color iconColor;
  final double size;
  final double iconSize;
  final double borderRadius;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reorderScope = HomeWidgetCardReorderScope.maybeOf(context);
    final isReorderMode = reorderScope?.reorderMode ?? false;

    Widget leadingIcon = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: iconColor.withAlphaFactor(0.16),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(icon, color: iconColor, size: iconSize),
    );

    if (isReorderMode) {
      leadingIcon = Stack(
        clipBehavior: Clip.none,
        children: [
          leadingIcon,
          Positioned(
            right: -AppSpacing.xxs,
            bottom: -AppSpacing.xxs,
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.xxxs),
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.drag_indicator_rounded,
                color: scheme.onPrimary,
                size: 14,
              ),
            ),
          ),
        ],
      );
    }

    // The tile keeps its visual size; interactive tiles get a 48dp hit area
    // whose extra space sits after the tile, keeping it aligned with content.
    if (onTap != null || reorderScope != null) {
      leadingIcon = ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: kMinInteractiveDimension,
          minHeight: kMinInteractiveDimension,
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1,
          heightFactor: 1,
          child: leadingIcon,
        ),
      );
    }

    if (onTap != null && !isReorderMode) {
      leadingIcon = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(borderRadius),
          child: leadingIcon,
        ),
      );
    }

    if (reorderScope == null) {
      if (tooltip != null) {
        return Tooltip(message: tooltip!, child: leadingIcon);
      }
      return leadingIcon;
    }

    if (isReorderMode) {
      return ReorderableDelayedDragStartListener(
        index: reorderScope.index,
        child: Tooltip(
          message: 'Drag ${reorderScope.label}',
          child: leadingIcon,
        ),
      );
    }

    return Semantics(
      button: true,
      label: 'Reorder ${reorderScope.label} widget',
      hint: 'Activate or long press to reorder widgets',
      onTap: reorderScope.onEnterReorderMode,
      onLongPress: reorderScope.onEnterReorderMode,
      child: FocusableActionDetector(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              reorderScope.onEnterReorderMode();
              return null;
            },
          ),
        },
        child: Tooltip(
          message: 'Long press ${reorderScope.label} to reorder widgets',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: reorderScope.onEnterReorderMode,
            child: leadingIcon,
          ),
        ),
      ),
    );
  }
}

class HomeWidgetCardReorderScope extends InheritedWidget {
  const HomeWidgetCardReorderScope({
    required this.reorderMode,
    required this.index,
    required this.label,
    required this.onEnterReorderMode,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMoveUp,
    required this.onMoveDown,
    required super.child,
    super.key,
  });

  final bool reorderMode;
  final int index;
  final String label;
  final VoidCallback onEnterReorderMode;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  static HomeWidgetCardReorderScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<HomeWidgetCardReorderScope>();
  }

  @override
  bool updateShouldNotify(HomeWidgetCardReorderScope oldWidget) {
    return reorderMode != oldWidget.reorderMode ||
        index != oldWidget.index ||
        label != oldWidget.label ||
        canMoveUp != oldWidget.canMoveUp ||
        canMoveDown != oldWidget.canMoveDown;
  }
}

class HomeMetricTile extends StatelessWidget {
  const HomeMetricTile({
    required this.label,
    required this.value,
    required this.icon,
    super.key,
    this.tone = MetricTone.standard,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final MetricTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = tone.resolve(scheme);
    final tile = _buildTile(context, scheme, color);
    if (onTap == null) return tile;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: tile,
      ),
    );
  }

  Widget _buildTile(BuildContext context, ColorScheme scheme, Color color) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: color.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withAlphaFactor(0.16),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Icon(icon, size: 17, color: color),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xxxs),
          // Amounts stay on one line and shrink instead of wrapping mid-number.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              semanticsLabel: maskedAmountSemanticsLabel(value),
              maxLines: 1,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.2),
            ),
          ),
        ],
      ),
    );
  }
}

class MiniLineChart extends StatefulWidget {
  const MiniLineChart({
    required this.values,
    super.key,
    this.color,
    this.xAxisLabels = const [],
    this.yAxisLabels = const [],
    this.tooltipFormatter,
    this.minY,
    this.maxY,
  });

  final List<num> values;
  final Color? color;
  final List<String> xAxisLabels;
  final List<String> yAxisLabels;
  final String Function(num)? tooltipFormatter;
  final double? minY;
  final double? maxY;

  @override
  State<MiniLineChart> createState() => _MiniLineChartState();
}

class _MiniLineChartState extends State<MiniLineChart> {
  Offset? _touchPosition;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      height: 150,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
        ),
      ),
      child: GestureDetector(
        onPanDown: (details) =>
            setState(() => _touchPosition = details.localPosition),
        onPanUpdate: (details) =>
            setState(() => _touchPosition = details.localPosition),
        onPanEnd: (details) => setState(() => _touchPosition = null),
        onPanCancel: () => setState(() => _touchPosition = null),
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _MiniLineChartPainter(
              values: widget.values.map((value) => value.toDouble()).toList(),
              lineColor: widget.color ?? scheme.primary,
              gridColor: scheme.outlineVariant,
              xAxisLabels: widget.xAxisLabels,
              yAxisLabels: widget.yAxisLabels,
              textColor: scheme.onSurfaceVariant,
              touchPosition: _touchPosition,
              tooltipFormatter: widget.tooltipFormatter,
              minY: widget.minY,
              maxY: widget.maxY,
              dotBackgroundColor: scheme.surface,
              tooltipBackgroundColor: scheme.inverseSurface,
              labelTextStyle: textTheme.labelSmall!.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
              tooltipTextStyle: textTheme.labelMedium!.copyWith(
                color: scheme.onInverseSurface,
                fontWeight: FontWeight.bold,
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _MiniLineChartPainter extends CustomPainter {
  const _MiniLineChartPainter({
    required this.values,
    required this.lineColor,
    required this.gridColor,
    required this.xAxisLabels,
    required this.yAxisLabels,
    required this.textColor,
    required this.dotBackgroundColor,
    required this.tooltipBackgroundColor,
    required this.labelTextStyle,
    required this.tooltipTextStyle,
    this.touchPosition,
    this.tooltipFormatter,
    this.minY,
    this.maxY,
  });

  final List<double> values;
  final Color lineColor;
  final Color gridColor;
  final List<String> xAxisLabels;
  final List<String> yAxisLabels;
  final Color textColor;
  final Offset? touchPosition;
  final String Function(num)? tooltipFormatter;
  final double? minY;
  final double? maxY;

  /// Background fill for the touch-indicator dot. Passed in (rather than
  /// resolved via `Theme.of(context)` inside [paint]) so this painter never
  /// needs to hold on to a [BuildContext] outside of the widget build phase.
  final Color dotBackgroundColor;

  /// Touch tooltip bubble fill (inverse surface role).
  final Color tooltipBackgroundColor;

  /// Axis label and tooltip text styles, resolved from the theme's type
  /// scale in the widget's build method.
  final TextStyle labelTextStyle;
  final TextStyle tooltipTextStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final hasYLabels = yAxisLabels.isNotEmpty;
    final hasXLabels = xAxisLabels.isNotEmpty;

    final labelStyle = labelTextStyle;

    // Calculate chart area
    final leftPadding = hasYLabels ? 45.0 : 0.0;
    final chartWidth = size.width - leftPadding;
    final chartHeight = hasXLabels ? size.height - 20 : size.height;

    final paintGrid = Paint()
      ..color = gridColor.withAlphaFactor(0.55)
      ..strokeWidth = 0.7;

    // Draw Y labels and grid
    if (hasYLabels) {
      for (var index = 0; index < yAxisLabels.length; index += 1) {
        final y = chartHeight * index / (yAxisLabels.length - 1);
        canvas.drawLine(
          Offset(leftPadding, y),
          Offset(size.width, y),
          paintGrid,
        );

        final tp = TextPainter(
          text: TextSpan(text: yAxisLabels[index], style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 40);

        tp.paint(canvas, Offset(0, y - tp.height / 2));
      }
    } else {
      for (var index = 1; index < 4; index += 1) {
        final y = chartHeight * index / 4;
        canvas.drawLine(
          Offset(leftPadding, y),
          Offset(size.width, y),
          paintGrid,
        );
      }
    }

    // Draw X labels
    if (hasXLabels) {
      for (var index = 0; index < xAxisLabels.length; index += 1) {
        final tp = TextPainter(
          text: TextSpan(text: xAxisLabels[index], style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();

        double x;
        if (index == 0) {
          x = leftPadding;
        } else if (index == xAxisLabels.length - 1) {
          x = size.width - tp.width;
        } else {
          x =
              leftPadding +
              (chartWidth * index / (xAxisLabels.length - 1)) -
              (tp.width / 2);
        }

        tp.paint(canvas, Offset(x, chartHeight + 5));
      }
    }

    if (values.length < 2) return;

    final actualMin = minY ?? values.reduce(math.min);
    final actualMax = maxY ?? values.reduce(math.max);
    final span = (actualMax - actualMin).abs() < 0.01
        ? 1.0
        : actualMax - actualMin;

    if (actualMin < 0 && actualMax > 0) {
      final normalized0 = (0 - actualMin) / span;
      final y0 = chartHeight - normalized0 * chartHeight;
      final paint0 = Paint()
        ..color = gridColor
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(leftPadding, y0), Offset(size.width, y0), paint0);
    }

    final path = Path();
    for (var index = 0; index < values.length; index += 1) {
      final x = leftPadding + chartWidth * index / (values.length - 1);
      final normalized = (values[index] - actualMin) / span;
      final y = chartHeight - normalized * chartHeight;
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final shadowPaint = Paint()
      ..color = lineColor.withAlphaFactor(0.18)
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, shadowPaint);
    canvas.drawPath(path, linePaint);

    if (touchPosition != null &&
        values.isNotEmpty &&
        tooltipFormatter != null) {
      final touchX = touchPosition!.dx.clamp(leftPadding, size.width);
      final progress = (touchX - leftPadding) / chartWidth;
      var nearestIndex = (progress * (values.length - 1)).round();
      nearestIndex = nearestIndex.clamp(0, values.length - 1);

      final x = leftPadding + chartWidth * nearestIndex / (values.length - 1);
      final normalized = (values[nearestIndex] - actualMin) / span;
      final y = chartHeight - normalized * chartHeight;

      final vLinePaint = Paint()
        ..color = textColor.withAlphaFactor(0.5)
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(x, 0), Offset(x, chartHeight), vLinePaint);

      final dotPaint = Paint()..color = lineColor;
      final dotBgPaint = Paint()..color = dotBackgroundColor;
      canvas.drawCircle(Offset(x, y), 5, dotBgPaint);
      canvas.drawCircle(Offset(x, y), 4, dotPaint);

      final text = tooltipFormatter!(values[nearestIndex]);
      final tpTip = TextPainter(
        text: TextSpan(text: text, style: tooltipTextStyle),
        textDirection: TextDirection.ltr,
      )..layout();

      var tipX = x - tpTip.width / 2;
      tipX = tipX.clamp(0.0, size.width - tpTip.width);
      var tipY = y - 25;
      if (tipY < 0) tipY = y + 10;

      final bgRect = Rect.fromLTWH(
        tipX - 6,
        tipY - 4,
        tpTip.width + 12,
        tpTip.height + 8,
      );
      final bgRRect = RRect.fromRectAndRadius(
        bgRect,
        const Radius.circular(AppRadii.xs),
      );
      canvas.drawRRect(bgRRect, Paint()..color = tooltipBackgroundColor);

      tpTip.paint(canvas, Offset(tipX, tipY));
    }
  }

  @override
  bool shouldRepaint(covariant _MiniLineChartPainter oldDelegate) {
    return oldDelegate.values != values ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.xAxisLabels != xAxisLabels ||
        oldDelegate.yAxisLabels != yAxisLabels ||
        oldDelegate.textColor != textColor ||
        oldDelegate.dotBackgroundColor != dotBackgroundColor ||
        oldDelegate.tooltipBackgroundColor != tooltipBackgroundColor ||
        oldDelegate.labelTextStyle != labelTextStyle ||
        oldDelegate.tooltipTextStyle != tooltipTextStyle ||
        oldDelegate.touchPosition != touchPosition;
  }
}
