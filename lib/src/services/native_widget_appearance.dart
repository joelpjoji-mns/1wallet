import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../theme/app_theme.dart';

Map<String, Object> buildNativeWidgetAppearance({
  required ThemeData light,
  required ThemeData dark,
  ThemeMode themeMode = ThemeMode.system,
}) {
  Map<String, Object> palette(ThemeData theme) {
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final customization =
        theme.extension<AppThemeCustomization>() ??
        const AppThemeCustomization();
    return {
      'surface': scheme.surface.toARGB32(),
      'foreground': scheme.onSurface.toARGB32(),
      'secondary': scheme.onSurfaceVariant.toARGB32(),
      'primary': scheme.primary.toARGB32(),
      'positive': (isDark ? AppColors.positiveDark : AppColors.positiveLight)
          .toARGB32(),
      'negative': scheme.error.toARGB32(),
      'container': scheme.surfaceContainerHigh.toARGB32(),
      'outline': (isDark ? Colors.white : Colors.black)
          .withValues(
            alpha:
                (isDark
                        ? customization.outlineOpacity
                        : customization.outlineOpacity * 0.45)
                    .clamp(0.0, 1.0),
          )
          .toARGB32(),
      'outlineThickness': customization.outlineThickness.clamp(0.0, 4.0),
      'actionFill': scheme.primary
          .withValues(alpha: isDark ? 0.16 : 0.10)
          .toARGB32(),
      'actionOutline': scheme.primary
          .withValues(alpha: isDark ? 0.25 : 0.20)
          .toARGB32(),
    };
  }

  const icons = {
    'balance': Icons.account_balance_wallet_outlined,
    'quick_actions': Icons.bolt_rounded,
    'recent': Icons.format_list_bulleted_rounded,
    'safe': Icons.speed_outlined,
    'upcoming': Icons.event_available_outlined,
    'calendar': Icons.calendar_month_rounded,
    'accounts': Icons.grid_view_rounded,
    'balance_trend': Icons.bar_chart_rounded,
    'top_categories': Icons.category_outlined,
    'currency_values': Icons.currency_exchange_rounded,
    'account_groups': Icons.account_tree_outlined,
    'credit_utilization': Icons.credit_card_rounded,
    'savings_rate': Icons.trending_up_rounded,
    'tag_cloud': Icons.label_outline_rounded,
    'no_spend_streak': Icons.local_fire_department_outlined,
    'weekend_weekday': Icons.date_range_rounded,
    'pending_review': Icons.mark_email_unread_outlined,
  };
  return {
    'themeMode': switch (themeMode) {
      ThemeMode.light => 'light',
      ThemeMode.dark =>
        dark.colorScheme.surface == AppColors.amoledBackground
            ? 'amoled'
            : 'dark',
      ThemeMode.system => 'system',
    },
    'light': palette(light),
    'dark': palette(dark),
    'icons': {
      for (final entry in icons.entries) entry.key: entry.value.codePoint,
    },
  };
}
