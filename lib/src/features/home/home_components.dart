import 'package:flutter/material.dart';

import '../../data/ledger_models.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';

/// Size of the dashboard corner controls (date range, currency) relative to
/// the standard pill: 25% larger than the earlier 0.75 scale.
const double kHomeCornerControlScale = 0.9375;

class HomeBalancePill extends StatelessWidget {
  const HomeBalancePill({
    required this.label,
    super.key,
    this.icon,
    this.showChevron = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pill = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm * kHomeCornerControlScale,
        vertical: AppSpacing.xs * kHomeCornerControlScale,
      ),
      decoration: BoxDecoration(
        color: scheme.primary.withAlphaFactor(isDark ? 0.28 : 0.16),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 16 * kHomeCornerControlScale,
              color: scheme.primary,
            ),
            const SizedBox(width: AppSpacing.xxs * kHomeCornerControlScale),
          ],
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelLarge
                ?.apply(
                  fontSizeFactor: kHomeCornerControlScale,
                  letterSpacingFactor: kHomeCornerControlScale,
                )
                .copyWith(color: scheme.primary, fontWeight: FontWeight.w900),
          ),
          if (showChevron) ...[
            const SizedBox(width: AppSpacing.xxxs * kHomeCornerControlScale),
            Icon(
              Icons.expand_more_rounded,
              size: 16 * kHomeCornerControlScale,
              color: scheme.primary,
            ),
          ],
        ],
      ),
    );

    if (onTap != null) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: pill,
      );
    }
    return pill;
  }
}

class HomeFlowPanel extends StatelessWidget {
  const HomeFlowPanel({
    required this.label,
    required this.value,
    required this.locale,
    required this.tone,
    super.key,
  });

  final String label;
  final Money value;
  final String locale;
  final MetricTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = tone.resolve(scheme, standard: scheme.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs * 0.75,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: AppSpacing.xxxs * 0.75),
          TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutCubic,
            tween: Tween<double>(
              begin: value.amountMinor.toDouble(),
              end: value.amountMinor.toDouble(),
            ),
            builder: (context, amountMinor, child) {
              return FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: PrivacyText(
                  formatMoney(
                    value.copyWith(amountMinor: amountMinor.round()),
                    locale,
                  ),
                  maxLines: 1,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class HomeProgressRow extends StatelessWidget {
  const HomeProgressRow({
    required this.label,
    required this.value,
    required this.progress,
    required this.color,
    super.key,
  });

  final String label;
  final String value;
  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            PrivacyText(
              value,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        HomeLiveProgressBar(
          progress: progress.clamp(0, 1).toDouble(),
          color: color,
          height: 8,
        ),
      ],
    );
  }
}

class AddAccountHomeRow extends StatelessWidget {
  const AddAccountHomeRow({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadii.md),
      onTap: onTap,
      child: Container(
        height: 60,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.24)),
          color: scheme.primary.withValues(alpha: 0.09),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: scheme.primary),
            const SizedBox(width: AppSpacing.xs),
            Text(
              'Add account',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A smooth, high-fidelity animated progress bar for live finance data.
///
/// Features animated fluid tweening, capsule rounding, gradient shading,
/// and responsive scaling.
class HomeLiveProgressBar extends StatelessWidget {
  const HomeLiveProgressBar({
    required this.progress,
    this.color,
    this.gradientColors,
    this.backgroundColor,
    this.height = 10.0,
    this.duration = const Duration(milliseconds: 650),
    this.curve = Curves.easeOutCubic,
    super.key,
  });

  final double progress;
  final Color? color;
  final List<Color>? gradientColors;
  final Color? backgroundColor;
  final double height;
  final Duration duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolvedColor = color ?? scheme.primary;
    final bg =
        backgroundColor ??
        scheme.surfaceContainerHighest.withValues(alpha: 0.5);

    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: Container(
        height: height,
        width: double.infinity,
        color: bg,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0.0, end: progress.clamp(0.0, 1.0)),
          duration: duration,
          curve: curve,
          builder: (context, animatedValue, child) {
            return FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: animatedValue,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(height / 2),
                  gradient: gradientColors != null
                      ? LinearGradient(colors: gradientColors!)
                      : LinearGradient(
                          colors: [
                            resolvedColor.withValues(alpha: 0.8),
                            resolvedColor,
                          ],
                        ),
                  boxShadow: [
                    BoxShadow(
                      color: resolvedColor.withValues(alpha: 0.35),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
