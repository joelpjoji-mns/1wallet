import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'discovery_feature_guides.dart';

IconData _iconForGuide(String id) {
  return switch (id) {
    'planned-payments' => Icons.event_repeat_rounded,
    'loans' => Icons.account_balance_outlined,
    'loan-forecast' => Icons.auto_graph_rounded,
    'account-details' => Icons.shield_outlined,
    'review-inbox' => Icons.fact_check_outlined,
    'notification-capture' => Icons.notifications_active_outlined,
    'calendar-days' => Icons.calendar_month_outlined,
    'home-widgets' => Icons.widgets_outlined,
    'personalization' => Icons.tune_rounded,
    _ => Icons.menu_book_outlined,
  };
}

/// Dedicated catalog page listing all inline feature guides & workflows.
///
/// Opens from Settings -> "Feature guides & workflows" without any pop-ups
/// or spotlight overlays over the user's live wallet data.
class FeatureGuidesScreen extends StatelessWidget {
  const FeatureGuidesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final guides = availableDiscoveryFeatureGuides.toList();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return RouteScaffold(
      title: 'Feature guides & workflows',
      scrollView: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xxl,
        ),
        children: [
          SectionCard(
            title: 'Interactive walkthroughs',
            subtitle:
                'Explore every feature step by step on a dedicated page with sample data. Your real wallet is never modified.',
            child: Column(
              children: [
                for (var i = 0; i < guides.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.xs),
                  PremiumRow(
                    icon: _iconForGuide(guides[i].id),
                    title: guides[i].title,
                    subtitle:
                        '${guides[i].steps.length} ${guides[i].steps.length == 1 ? 'step' : 'steps'} • Interactive preview',
                    trailing: Icon(
                      Icons.play_circle_outline_rounded,
                      color: scheme.primary,
                    ),
                    onTap: () => context.push('/guides/${guides[i].id}'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen interactive walkthrough player for a single [DiscoveryFeatureGuide].
///
/// Includes an auto-advancing Play/Pause timer, animated progress bar,
/// isolated live Flutter UI preview cards with sample values, and an
/// "Open in app" button to jump to the real screen when ready.
class FeatureGuideDetailScreen extends StatefulWidget {
  const FeatureGuideDetailScreen({required this.guideId, super.key});

  final String guideId;

  @override
  State<FeatureGuideDetailScreen> createState() =>
      _FeatureGuideDetailScreenState();
}

class _FeatureGuideDetailScreenState extends State<FeatureGuideDetailScreen> {
  static const _stepDuration = Duration(milliseconds: 3800);

  late final DiscoveryFeatureGuide? _guide = discoveryFeatureGuide(
    widget.guideId,
  );
  int _stepIndex = 0;
  bool _isPlaying = true;
  Timer? _autoPlayTimer;

  @override
  void initState() {
    super.initState();
    _scheduleNextStep();
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    super.dispose();
  }

  void _scheduleNextStep() {
    _autoPlayTimer?.cancel();
    final guide = _guide;
    if (!_isPlaying || guide == null || guide.steps.length <= 1) return;
    _autoPlayTimer = Timer(_stepDuration, () {
      if (!mounted) return;
      setState(() {
        _stepIndex = (_stepIndex + 1) % guide.steps.length;
      });
      _scheduleNextStep();
    });
  }

  void _togglePlayback() {
    setState(() => _isPlaying = !_isPlaying);
    if (_isPlaying) {
      _scheduleNextStep();
    } else {
      _autoPlayTimer?.cancel();
    }
  }

  void _goToStep(int index) {
    final guide = _guide;
    if (guide == null) return;
    setState(() {
      _stepIndex = index.clamp(0, guide.steps.length - 1);
    });
    _scheduleNextStep();
  }

  String? _openableRoute(String raw) {
    if (raw.startsWith('@')) return null;
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final guide = _guide;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (guide == null || guide.steps.isEmpty) {
      return RouteScaffold(
        title: 'Feature guide',
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.menu_book_outlined,
                  size: 48,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Guide not found',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                FilledButton(
                  onPressed: () => context.pop(),
                  child: const Text('Back to guides'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final step = guide.steps[_stepIndex];
    final openRoute = _openableRoute(step.route);

    return RouteScaffold(
      title: guide.title,
      scrollView: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xxl,
        ),
        children: [
          // Step progress bar
          Row(
            children: [
              for (var i = 0; i < guide.steps.length; i++) ...[
                Expanded(
                  child: GestureDetector(
                    onTap: () => _goToStep(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 260),
                      height: 4,
                      decoration: BoxDecoration(
                        color: i <= _stepIndex
                            ? scheme.primary
                            : scheme.outlineVariant.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                    ),
                  ),
                ),
                if (i < guide.steps.length - 1) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.md),

          // Sample phone preview card
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.03, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: _SampleScreenPreview(
              key: ValueKey('${guide.id}-$_stepIndex'),
              guideId: guide.id,
              stepIndex: _stepIndex,
              step: step,
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Narration card
          SectionCard(
            title:
                'Step ${_stepIndex + 1} of ${guide.steps.length} · ${step.title}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (guide.steps.length > 1) ...[
                      IconButton.outlined(
                        tooltip: 'Previous step',
                        onPressed: _stepIndex > 0
                            ? () => _goToStep(_stepIndex - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _togglePlayback,
                        icon: Icon(
                          _isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(_isPlaying ? 'Pause' : 'Play'),
                      ),
                      IconButton.outlined(
                        tooltip: 'Next step',
                        onPressed: _stepIndex < guide.steps.length - 1
                            ? () => _goToStep(_stepIndex + 1)
                            : () => _goToStep(0),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                    if (openRoute != null)
                      AppActionButton(
                        prominent: true,
                        icon: Icons.open_in_new_rounded,
                        label: 'Open in app',
                        onPressed: () => context.push(openRoute),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SampleScreenPreview extends StatelessWidget {
  const _SampleScreenPreview({
    required this.guideId,
    required this.stepIndex,
    required this.step,
    super.key,
  });

  final String guideId;
  final int stepIndex;
  final DiscoveryFeatureStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: AppSurfaces.panel(context).copyWith(
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.25),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  'SAMPLE PREVIEW',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const Spacer(),
              Icon(_iconForGuide(guideId), size: 18, color: scheme.primary),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ..._buildSampleRows(context),
        ],
      ),
    );
  }

  List<Widget> _buildSampleRows(BuildContext context) {
    return switch (guideId) {
      'planned-payments' => const [
        _SamplePreviewRow(
          icon: Icons.home_outlined,
          title: 'Monthly Rent',
          subtitle: 'Every month · 1st · Auto-post',
          meta: '₹24,000',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.wifi_rounded,
          title: 'Fiber Broadband',
          subtitle: 'Every month · 12th · Manual',
          meta: '₹1,199',
        ),
      ],
      'loans' => const [
        _SamplePreviewRow(
          icon: Icons.directions_car_outlined,
          title: 'Car Loan',
          subtitle: 'Remaining: ₹4,20,000 · 8.9% APR',
          meta: 'EMI ₹14,500',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.check_circle_outline_rounded,
          title: 'Linked account',
          subtitle: 'Primary Checking (auto-debit on 5th)',
          meta: 'Active',
        ),
      ],
      'loan-forecast' => const [
        _SamplePreviewRow(
          icon: Icons.trending_down_rounded,
          title: 'Extra ₹5,000 / month',
          subtitle: 'Payoff accelerated by 9 months',
          meta: 'Save ₹38,400',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.savings_outlined,
          title: 'Emergency buffer kept',
          subtitle: 'Liquid cash floor protected',
          meta: '₹1,00,000',
        ),
      ],
      'account-details' => const [
        _SamplePreviewRow(
          icon: Icons.account_balance_outlined,
          title: 'Primary Checking',
          subtitle: 'Ending ••4821 · INR',
          meta: '₹1,42,350',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.lock_outline_rounded,
          title: 'Encrypted credentials',
          subtitle: 'Stored with AES-256 on device',
          meta: 'Protected',
        ),
      ],
      'review-inbox' => const [
        _SamplePreviewRow(
          icon: Icons.sms_outlined,
          title: 'Swiggy · Detected',
          subtitle: 'Matched to Card ••4821 · Food',
          meta: '₹640',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.notifications_none_rounded,
          title: 'Bill due in 3 days',
          subtitle: 'Credit card statement reminder',
          meta: 'Alert',
        ),
      ],
      'notification-capture' => const [
        _SamplePreviewRow(
          icon: Icons.notifications_active_outlined,
          title: 'Bank & SMS alert capture',
          subtitle: 'Queued privately on-device for review',
          meta: 'On-device',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.verified_user_outlined,
          title: 'OTP & promo filtering',
          subtitle: 'Ignores one-time codes and raw text logs',
          meta: 'Protected',
        ),
      ],
      'calendar-days' => const [
        _SamplePreviewRow(
          icon: Icons.today_rounded,
          title: '24 Dec · Projected end balance',
          subtitle: '2 posted · 1 scheduled plan',
          meta: '₹1,18,350',
        ),
      ],
      'home-widgets' => const [
        _SamplePreviewRow(
          icon: Icons.pie_chart_outline_rounded,
          title: 'Monthly cash flow',
          subtitle: 'Income vs expense summary card',
          meta: 'Shown',
        ),
        SizedBox(height: AppSpacing.xs),
        _SamplePreviewRow(
          icon: Icons.account_balance_wallet_outlined,
          title: 'Net worth overview',
          subtitle: 'Assets minus liabilities',
          meta: 'Shown',
        ),
      ],
      _ => const [
        _SamplePreviewRow(
          icon: Icons.shield_outlined,
          title: 'Privacy & encrypted backup',
          subtitle: 'App lock, biometric unlock & AES-256',
          meta: 'Enabled',
        ),
      ],
    };
  }
}

class _SamplePreviewRow extends StatelessWidget {
  const _SamplePreviewRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.meta,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String meta;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        children: [
          Icon(icon, color: scheme.primary, size: 22),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            meta,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}
