import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'feature_guide_content.dart';
import 'feature_guide_stage.dart';

/// Dedicated catalog page listing all beginner-friendly feature guides &
/// workflows, grouped into a step-by-step learning journey.
///
/// Opens from Settings -> "Feature guides & workflows" without pop-ups or
/// spotlight overlays over the user's live wallet data.
class FeatureGuidesScreen extends StatefulWidget {
  const FeatureGuidesScreen({super.key});

  @override
  State<FeatureGuidesScreen> createState() => _FeatureGuidesScreenState();
}

class _FeatureGuidesScreenState extends State<FeatureGuidesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final allGuides = availableFeatureGuideCatalog;
    final filtered = [
      for (final guide in allGuides)
        if (guide.matchesQuery(_query)) guide,
    ];
    final hasQuery = _query.trim().isNotEmpty;
    final totalMinutes =
        (allGuides.fold<int>(0, (sum, g) => sum + g.totalSeconds) / 60).ceil();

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
          if (!hasQuery) ...[
            _GuidesHeroCard(
              guideCount: allGuides.length,
              totalMinutes: totalMinutes,
              onStartTour: () => context.push('/guides/getting-started'),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          PremiumSearchInput(
            hintText: 'Search guides (bills, loans, SMS, backup...)',
            value: _query,
            onChanged: (value) => setState(() => _query = value),
            height: 48,
          ),
          const SizedBox(height: AppSpacing.md),
          if (filtered.isEmpty)
            EmptyState(
              icon: Icons.search_off_rounded,
              title: 'No matching guides',
              body:
                  'Nothing matches "$_query". Try searching for accounts, bills, loans, workflows, or backup.',
              actionLabel: 'Clear search',
              actionIcon: Icons.clear_rounded,
              onAction: () => setState(() => _query = ''),
            )
          else
            for (final group in FeatureGuideGroup.values) ...[
              if (filtered.any((g) => g.group == group)) ...[
                _GuideGroupSection(
                  group: group,
                  guides: filtered.where((g) => g.group == group).toList(),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
            ],
        ],
      ),
    );
  }
}

class _GuidesHeroCard extends StatelessWidget {
  const _GuidesHeroCard({
    required this.guideCount,
    required this.totalMinutes,
    required this.onStartTour,
  });

  final int guideCount;
  final int totalMinutes;
  final VoidCallback onStartTour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppPanel(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Icon(Icons.explore_outlined, color: scheme.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'New to 1Wallet?',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxxs),
                    Text(
                      'Short visual walkthroughs show what each feature does, where to find it, and what to tap — using sample screens only.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              _HeroMetaChip(
                icon: Icons.menu_book_outlined,
                label: '$guideCount guides',
              ),
              _HeroMetaChip(
                icon: Icons.schedule_rounded,
                label: '~$totalMinutes min total',
              ),
              const _HeroMetaChip(
                icon: Icons.shield_outlined,
                label: 'Safe sample data',
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          FilledButton(
            style: AppButtonStyles.cta,
            onPressed: onStartTour,
            child: AppButtonLabel(
              icon: Icons.play_arrow_rounded,
              label: 'Start guide',
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMetaChip extends StatelessWidget {
  const _HeroMetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: AppSpacing.xxs),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideGroupSection extends StatelessWidget {
  const _GuideGroupSection({required this.group, required this.guides});

  final FeatureGuideGroup group;
  final List<FeatureGuideEntry> guides;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppGroupedSection(
          header: group.title,
          children: [
            for (var i = 0; i < guides.length; i++) ...[
              if (i > 0) const GlassDivider(),
              _GuideCatalogTile(guide: guides[i]),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xs,
            AppSpacing.xxs,
            AppSpacing.xs,
            0,
          ),
          child: Text(
            group.subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _GuideCatalogTile extends StatelessWidget {
  const _GuideCatalogTile({required this.guide});

  final FeatureGuideEntry guide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stepWord = guide.steps.length == 1 ? 'step' : 'steps';
    final duration = formatGuideDuration(guide.totalSeconds);

    return AppGroupedTile(
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Icon(guide.icon, size: 20, color: scheme.primary),
      ),
      title: Text(
        guide.title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppSpacing.xxxs),
          Text(
            guide.summary,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '${guide.steps.length} $stepWord · $duration · ${guide.whereLabel}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      trailing: Tooltip(
        message: 'Play guide',
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.primary.withValues(alpha: 0.14),
          ),
          child: Icon(
            Icons.play_arrow_rounded,
            size: 20,
            color: scheme.primary,
          ),
        ),
      ),
      onTap: () => context.push('/guides/${guide.id}'),
    );
  }
}

/// Interactive step-by-step walkthrough player for a single guide.
///
/// Features story-style continuous progress segments, an animated mock phone
/// screen showing *where* things live in the app, plain-English explanations,
/// a numbered "What to do" checklist, direct "Open this screen" launch, and a
/// clickable step list so new users can watch or browse at their own pace.
class FeatureGuideDetailScreen extends StatefulWidget {
  const FeatureGuideDetailScreen({required this.guideId, super.key});

  final String guideId;

  @override
  State<FeatureGuideDetailScreen> createState() =>
      _FeatureGuideDetailScreenState();
}

class _FeatureGuideDetailScreenState extends State<FeatureGuideDetailScreen>
    with SingleTickerProviderStateMixin {
  late final FeatureGuideEntry? _guide = featureGuideEntryById(widget.guideId);
  late final AnimationController _progressController;
  int _stepIndex = 0;
  bool _isPlaying = false;
  bool _initializedPlayback = false;
  bool _completedAll = false;
  final Set<int> _visitedSteps = {0};

  @override
  void initState() {
    super.initState();
    final initialSeconds = _guide?.steps.first.durationSeconds ?? 6;
    _progressController =
        AnimationController(
          vsync: this,
          duration: Duration(seconds: initialSeconds),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && _isPlaying && mounted) {
            _handleStepCompleted();
          }
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedPlayback) {
      _initializedPlayback = true;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final guide = _guide;
      if (!reduceMotion && guide != null && guide.steps.length > 1) {
        _isPlaying = true;
        _progressController.forward(from: 0);
      } else {
        _isPlaying = false;
        _progressController.value = 1;
      }
    }
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  void _handleStepCompleted() {
    final guide = _guide;
    if (guide == null) return;
    if (_stepIndex + 1 < guide.steps.length) {
      _goToStep(_stepIndex + 1, autoPlay: true);
    } else {
      setState(() {
        _isPlaying = false;
        _completedAll = true;
      });
    }
  }

  void _togglePlayback() {
    final guide = _guide;
    if (guide == null || guide.steps.isEmpty) return;
    if (_completedAll) {
      _goToStep(0, autoPlay: true);
      return;
    }
    setState(() => _isPlaying = !_isPlaying);
    if (_isPlaying) {
      if (_progressController.value >= 1) {
        _progressController.forward(from: 0);
      } else {
        _progressController.forward();
      }
    } else {
      _progressController.stop();
    }
  }

  void _goToStep(int index, {bool? autoPlay}) {
    final guide = _guide;
    if (guide == null || guide.steps.isEmpty) return;
    final clamped = index.clamp(0, guide.steps.length - 1);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final shouldPlay = !reduceMotion && (autoPlay ?? _isPlaying);
    setState(() {
      _stepIndex = clamped;
      _visitedSteps.add(clamped);
      _completedAll = false;
      _isPlaying = shouldPlay;
    });
    _progressController.duration = Duration(
      seconds: guide.steps[clamped].durationSeconds,
    );
    if (shouldPlay) {
      _progressController.forward(from: 0);
    } else {
      _progressController.stop();
      _progressController.value = 1;
    }
  }

  String _previewLabelForGuide(String id) {
    return switch (id) {
      'notification-capture' => 'Android bank alert capture',
      _ => 'Sample walkthrough',
    };
  }

  @override
  Widget build(BuildContext context) {
    final guide = _guide;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (guide == null || guide.steps.isEmpty) {
      return RouteScaffold(
        title: 'Feature guide',
        child: EmptyState(
          icon: Icons.menu_book_outlined,
          title: 'Guide not found',
          body: 'This walkthrough is no longer available. Browse all guides to pick another one.',
          actionLabel: 'Back to guides',
          actionIcon: Icons.arrow_back_rounded,
          onAction: () => context.pop(),
        ),
      );
    }

    final step = guide.steps[_stepIndex];
    final nextGuide = nextFeatureGuideAfter(guide.id);
    final canGoBack = _stepIndex > 0;
    final canGoNext = _stepIndex < guide.steps.length - 1;

    return RouteScaffold(
      title: guide.title,
      scrollView: ListView(
        // The step bar's 48dp tap targets supply the top spacing.
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.xxl,
        ),
        children: [
          // Story-style continuous segmented progress bar
          AnimatedBuilder(
            animation: _progressController,
            builder: (context, _) {
              return Row(
                children: [
                  for (var i = 0; i < guide.steps.length; i++) ...[
                    Expanded(
                      child: Semantics(
                        container: true,
                        button: true,
                        selected: i == _stepIndex,
                        label: 'Step ${i + 1} of ${guide.steps.length}',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _goToStep(i),
                          // 4dp bar centred in a 48dp tap target.
                          child: SizedBox(
                            height: kMinInteractiveDimension,
                            child: Center(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                                child: SizedBox(
                                  height: 4,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ColoredBox(
                                        color: scheme.outlineVariant.withValues(
                                          alpha: 0.38,
                                        ),
                                      ),
                                      FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: i < _stepIndex
                                            ? 1.0
                                            : i == _stepIndex
                                            ? _progressController.value
                                            : 0.0,
                                        child: ColoredBox(
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (i < guide.steps.length - 1) const SizedBox(width: 6),
                  ],
                ],
              );
            },
          ),

          // Step meta line
          Row(
            children: [
              Text(
                'Step ${_stepIndex + 1} of ${guide.steps.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '· ${_previewLabelForGuide(guide.id)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                formatGuideDuration(step.durationSeconds),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),

          // Animated mock phone stage (swipe or tap left/right to step)
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 280),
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
            child: AnimatedBuilder(
              key: ValueKey('${guide.id}-$_stepIndex'),
              animation: _progressController,
              builder: (context, _) => FeatureGuidePhoneStage(
                step: step,
                progress: _progressController.value,
                isPlaying: _isPlaying,
                onTogglePlay: _togglePlayback,
                onPrevious: canGoBack ? () => _goToStep(_stepIndex - 1) : null,
                onNext: () => _goToStep(canGoNext ? _stepIndex + 1 : 0),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs + 2),

          // Sleek compact video transport bar
          AppPanel(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs + 2,
              vertical: AppSpacing.xxs + 2,
            ),
            child: Row(
              children: [
                IconButton.outlined(
                  style: AppButtonStyles.compactIcon,
                  tooltip: 'Previous step',
                  onPressed: canGoBack ? () => _goToStep(_stepIndex - 1) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: FilledButton.tonal(
                    style: AppButtonStyles.compact(context),
                    onPressed: _togglePlayback,
                    child: AppButtonLabel(
                      icon: _completedAll
                          ? Icons.replay_rounded
                          : _isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      label: _completedAll
                          ? 'Replay'
                          : _isPlaying
                          ? 'Pause'
                          : 'Play',
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton.outlined(
                  style: AppButtonStyles.compactIcon,
                  tooltip: canGoNext ? 'Next step' : 'Restart guide',
                  onPressed: () => _goToStep(canGoNext ? _stepIndex + 1 : 0),
                  icon: Icon(
                    canGoNext
                        ? Icons.chevron_right_rounded
                        : Icons.replay_rounded,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Detailed beginner-friendly explanation card
          SectionCard(
            title: step.title,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Visual step-by-step breadcrumb path chips
                Wrap(
                  spacing: AppSpacing.xxs,
                  runSpacing: AppSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.place_outlined, size: 15, color: scheme.primary),
                    for (var i = 0; i < step.whereSteps.length; i++) ...[
                      if (i > 0)
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.xxxs + 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Text(
                          step.whereSteps[i],
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                // Plain-English explanation
                Text(
                  step.explanation,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),

                // Concrete checklist
                Text(
                  'What to do',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                for (var i = 0; i < step.whatToDo.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: scheme.primary.withValues(alpha: 0.14),
                          ),
                          child: Text(
                            '${i + 1}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            step.whatToDo[i],
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Optional beginner safety tip
                if (step.tip != null) ...[
                  const SizedBox(height: AppSpacing.xxs),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.48,
                      ),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lightbulb_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            step.tip!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (step.openRoute != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        _progressController.stop();
                        setState(() => _isPlaying = false);
                        context.push(step.openRoute!);
                      },
                      child: AppButtonLabel(
                        icon: Icons.open_in_new_rounded,
                        label: step.openLabel,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Step list for jumping freely
          if (guide.steps.length > 1) ...[
            const SizedBox(height: AppSpacing.md),
            AppGroupedSection(
              header: 'In this guide',
              children: [
                for (var i = 0; i < guide.steps.length; i++) ...[
                  if (i > 0) const GlassDivider(),
                  AppGroupedTile(
                    leading: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i == _stepIndex
                            ? scheme.primary
                            : _visitedSteps.contains(i)
                            ? scheme.primary.withValues(alpha: 0.16)
                            : scheme.surfaceContainerHighest,
                      ),
                      child: i != _stepIndex && _visitedSteps.contains(i)
                          ? Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: scheme.primary,
                            )
                          : Text(
                              '${i + 1}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: i == _stepIndex
                                    ? scheme.onPrimary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                    title: Text(
                      guide.steps[i].title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: i == _stepIndex
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      guide.steps[i].whereToGo,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Text(
                      formatGuideDuration(guide.steps[i].durationSeconds),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    onTap: () => _goToStep(i),
                  ),
                ],
              ],
            ),
          ],

          // Next guide suggestion
          if (nextGuide != null) ...[
            const SizedBox(height: AppSpacing.md),
            AppGroupedSection(
              header: 'Up next',
              children: [_GuideCatalogTile(guide: nextGuide)],
            ),
          ],
        ],
      ),
    );
  }
}
