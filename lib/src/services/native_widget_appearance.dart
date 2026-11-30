import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../theme/app_theme.dart';

Map<String, Object> buildNativeWidgetAppearance({
  required ThemeData light,
  required ThemeData dark,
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
      'outline': (isDark ? Colors.white : scheme.outlineVariant)
          .withValues(alpha: customization.outlineOpacity.clamp(0.0, 1.0))
          .toARGB32(),
      'actionFill': scheme.primary
          .withValues(alpha: isDark ? 0.16 : 0.10)
          .toARGB32(),
      'actionOutline': scheme.primary
          .withValues(alpha: isDark ? 0.25 : 0.20)
          .toARGB32(),
    };
  }

  const icons = {
    'balance': Icons.account_balance_wallet_rounded,
    'quick_actions': Icons.bolt_rounded,
    'recent': Icons.receipt_long_rounded,
    'safe': Icons.speed_outlined,
    'upcoming': Icons.event_available_rounded,
    'calendar': Icons.calendar_month_rounded,
    'accounts': Icons.account_balance_wallet_rounded,
    'balance_trend': Icons.show_chart_rounded,
    'top_categories': Icons.pie_chart_outline_rounded,
    'currency_values': Icons.currency_exchange_rounded,
    'account_groups': Icons.folder_outlined,
    'credit_utilization': Icons.credit_card_rounded,
    'savings_rate': Icons.savings_outlined,
    'tag_cloud': Icons.label_outline_rounded,
    'cash_burn_runway': Icons.local_fire_department_outlined,
    'no_spend_streak': Icons.eco_outlined,
    'weekend_weekday': Icons.date_range_rounded,
    'pending_review': Icons.inbox_outlined,
  };
  return {
    'light': palette(light),
    'dark': palette(dark),
    'icons': {
      for (final entry in icons.entries) entry.key: entry.value.codePoint,
    },
  };
}
