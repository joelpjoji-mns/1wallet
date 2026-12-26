import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/prototype_sample.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/bottom_island_nav.dart';
import '../accounts/accounts_screen.dart';
import '../calendar/calendar_screen.dart';
import '../capture/auto_capture_hub_screen.dart';
import '../capture/review_queue_screen.dart';
import '../home/home_screen.dart';
import '../home/widgets_manager_screen.dart';
import '../loans/loans_screen.dart';
import '../main/main_shell.dart';
import '../recurring/recurring_screen.dart';
import '../settings/data_backup_screen.dart';
import '../settings/settings_screen.dart';
import '../transactions/add_record_screen.dart';
import '../transactions/transactions_screen.dart';
import '../workflows/workflows_screen.dart';
import 'feature_guide_content.dart';

/// In-memory read-only repository backing live screen previews inside
/// [FeatureGuidePhoneStage]. Never touches disk, backups, or cloud sync.
class _PreviewLedgerRepository extends LedgerRepository {
  const _PreviewLedgerRepository(this._sample);

  final LedgerState _sample;

  @override
  LedgerState? loadSync(SharedPreferences preferences) => _sample;

  @override
  Future<LedgerState?> load() async => _sample;

  @override
  Future<void> save(LedgerState state) async {}

  @override
  Future<void> clear() async {}
}

/// Interactive animated phone viewport shown inside [FeatureGuideDetailScreen].
///
/// Renders the **exact real 1Wallet Flutter screen widget** for each step
/// inside an isolated read-only [ProviderContainer] seeded with sample data,
/// overlays a smooth animated mouse cursor with hover glow and click ripple
/// bursts, reacts live to simulated clicks (e.g. selecting an account filters
/// Home, tapping the menu icon opens the real drawer, tapping History switches
/// tabs, tapping + opens Add record), and pops up a plain-English explanation
/// bubble right beside every clicked control.
class FeatureGuidePhoneStage extends ConsumerStatefulWidget {
  const FeatureGuidePhoneStage({
    required this.step,
    required this.progress,
    required this.isPlaying,
    required this.onTogglePlay,
    this.onPrevious,
    this.onNext,
    super.key,
  });

  final FeatureGuideStepData step;

  /// Continuous step playback progress from 0.0 to 1.0.
  final double progress;
  final bool isPlaying;
  final VoidCallback onTogglePlay;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  ConsumerState<FeatureGuidePhoneStage> createState() =>
      _FeatureGuidePhoneStageState();
}

class _FeatureGuidePhoneStageState
    extends ConsumerState<FeatureGuidePhoneStage> {
  static const _virtualSize = Size(390, 660);
  late final LedgerState _sample = prototypeSample(DateTime.now());
  late final _PreviewLedgerRepository _repo = _PreviewLedgerRepository(_sample);
  ProviderContainer? _previewContainer;
  String? _lastAppliedAccountFilter;
  final _stageKey = GlobalKey();
  final _fabKey = GlobalKey();
  final _navBarKey = GlobalKey();
  Offset? _measuredFabNorm;
  Offset? _measuredHistoryNorm;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_previewContainer == null) {
      final prefs = ref.read(sharedPreferencesProvider);
      _previewContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ledgerRepositoryProvider.overrideWithValue(_repo),
          ledgerProvider.overrideWith(
            (ref) => LedgerController(
              _repo,
              initialState: _sample,
              preloadedFromPrefs: true,
              isPreview: true,
            ),
          ),
          isReadOnlyWebProvider.overrideWithValue(true),
        ],
      );
    }
  }

  @override
  void dispose() {
    _previewContainer?.dispose();
    super.dispose();
  }

  void _noop() {}
  void _noopTab(int _) {}

  /// Measures exact live normalized positions of the real floating `+` FAB
  /// and `History` tab inside the real [BottomIslandNavBar] so the cursor hits
  /// dead center every single time (never random spots).
  void _measureRealTargets() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stageBox =
          _stageKey.currentContext?.findRenderObject() as RenderBox?;
      if (stageBox == null || !stageBox.hasSize) return;
      final stageSize = stageBox.size;
      if (stageSize.width <= 0 || stageSize.height <= 0) return;

      Offset? nextFab;
      final fabBox = _fabKey.currentContext?.findRenderObject() as RenderBox?;
      if (fabBox != null && fabBox.hasSize && fabBox.attached) {
        final center = fabBox.localToGlobal(fabBox.size.center(Offset.zero));
        final local = stageBox.globalToLocal(center);
        nextFab = Offset(
          (local.dx / stageSize.width).clamp(0.05, 0.95),
          (local.dy / stageSize.height).clamp(0.05, 0.95),
        );
      }

      Offset? nextHistory;
      final navBox =
          _navBarKey.currentContext?.findRenderObject() as RenderBox?;
      if (navBox != null && navBox.hasSize && navBox.attached) {
        // History is tab 1 of 4 equal slots along the bottom pill (height
        // AppSizes.bottomBar from the bottom of the action+island container).
        final barWidth = navBox.size.width;
        final historyCenter = Offset(
          barWidth * (1.5 / 4.0),
          navBox.size.height - (AppSizes.bottomBar / 2),
        );
        final global = navBox.localToGlobal(historyCenter);
        final local = stageBox.globalToLocal(global);
        nextHistory = Offset(
          (local.dx / stageSize.width).clamp(0.05, 0.95),
          (local.dy / stageSize.height).clamp(0.05, 0.95),
        );
      }

      if (nextFab != _measuredFabNorm || nextHistory != _measuredHistoryNorm) {
        setState(() {
          _measuredFabNorm = nextFab ?? _measuredFabNorm;
          _measuredHistoryNorm = nextHistory ?? _measuredHistoryNorm;
        });
      }
    });
  }

  /// Interactive cursor targets, live UI reactions, and plain-English tooltip
  /// explanations for every walkthrough scene.
  List<FeatureGuideCursorCue> _cuesForScene(FeatureGuideScene scene) {
    if (widget.step.cues.isNotEmpty) return widget.step.cues;
    return switch (scene) {
      FeatureGuideScene.homeOverview => const [
        FeatureGuideCursorCue(
          x: 0.42,
          y: 0.25,
          label: 'Total Balance',
          detail: 'Combined total of your accounts, converted to your display currency.',
        ),
        FeatureGuideCursorCue(
          x: 0.20,
          y: 0.49,
          label: 'Account selected!',
          detail: 'Everything on Home now filters to Everyday Bank. Tap again to show all.',
          selectsAccountId: 'demo-bank',
        ),
      ],
      FeatureGuideScene.bottomNavSpotlight => [
        FeatureGuideCursorCue(
          x: _measuredHistoryNorm?.dx ?? 0.375,
          y: _measuredHistoryNorm?.dy ?? 0.93,
          label: 'History tab',
          detail: 'Opens every past expense, income, and transfer with search & filters.',
          switchToTab: 1,
        ),
        FeatureGuideCursorCue(
          x: _measuredFabNorm?.dx ?? 0.87,
          y: _measuredFabNorm?.dy ?? 0.79,
          label: '+ Add button',
          detail:
              'Sits above the island bar and opens Add record from anywhere.',
          opensAddRecord: true,
        ),
      ],
      FeatureGuideScene.drawerMenu => const [
        FeatureGuideCursorCue(
          x: 0.08,
          y: 0.055,
          label: '☰ Menu button',
          detail: 'Tap top-left (or swipe right) to open Quick Access & Tools.',
          opensDrawer: true,
        ),
        FeatureGuideCursorCue(
          x: 0.36,
          y: 0.56,
          label: 'Quick Access & Tools',
          detail: 'Jump to Review, Planned payments, Loans, Auto Capture, Automations & Settings.',
          opensDrawer: true,
        ),
      ],
      FeatureGuideScene.addRecordTypes => const [
        FeatureGuideCursorCue(
          x: 0.22,
          y: 0.16,
          label: 'Record type',
          detail: 'Pick Expense (out), Income (in), or Transfer (between your own accounts).',
        ),
        FeatureGuideCursorCue(
          x: 0.72,
          y: 0.16,
          label: 'Transfer',
          detail: 'Moves money between two accounts without inflating spending totals.',
        ),
      ],
      FeatureGuideScene.addRecordForm => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.34,
          label: 'Keypad & Details',
          detail: 'Enter the amount on Keypad, then add merchant, tags, or notes in Details.',
        ),
        FeatureGuideCursorCue(
          x: 0.90,
          y: 0.055,
          label: '✓ Save button',
          detail: 'Nothing changes in your wallet until you tap this checkmark to save.',
        ),
      ],
      FeatureGuideScene.addRecordSaved => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.18,
          label: 'Search & filters',
          detail: 'Find any saved transaction instantly by merchant, account, category, or date.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.44,
          label: 'Saved record',
          detail: 'Tap any row to edit details, attach receipts, or delete if needed.',
        ),
      ],
      FeatureGuideScene.accountsOverview => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.14,
          label: 'Search accounts',
          detail: 'Quickly filter your accounts by name, bank, wallet type, or group.',
        ),
        FeatureGuideCursorCue(
          x: 0.89,
          y: 0.52,
          label: 'Drag handle (=)',
          detail: 'Hold and drag up or down to arrange accounts in the order you prefer.',
        ),
      ],
      FeatureGuideScene.accountSettings => const [
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.48,
          label: 'Tap any account',
          detail: 'Opens currency, opening balance, visibility, and Secure Details settings.',
        ),
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.62,
          label: 'Balance & reporting',
          detail: 'Choose whether this account is included in Home net totals.',
        ),
      ],
      FeatureGuideScene.secureCredentials => const [
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.50,
          label: 'Secure Details',
          detail: 'Bank & card numbers stay encrypted with AES-256 directly on your device.',
        ),
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.64,
          label: 'Last 4 digits saved',
          detail: 'Saving records only the final 4 digits locally so SMS alerts match automatically.',
        ),
      ],
      FeatureGuideScene.suffixMatching => const [
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.50,
          label: 'Suffix match',
          detail: 'Bank alerts containing "XX1042" automatically suggest Everyday Bank.',
        ),
        FeatureGuideCursorCue(
          x: 0.45,
          y: 0.62,
          label: 'Safe confirmation',
          detail: 'Nothing posts until you verify and tap Approve inside Review & Inbox.',
        ),
      ],
      FeatureGuideScene.calendarMonth => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.22,
          label: 'Month Net',
          detail: 'Combines already-posted money with upcoming scheduled bills for the month.',
        ),
        FeatureGuideCursorCue(
          x: 0.54,
          y: 0.48,
          label: 'Tap any date',
          detail: 'Opens that day’s sheet with posted transactions and scheduled items.',
        ),
      ],
      FeatureGuideScene.calendarDaySheet => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.46,
          label: 'Day breakdown',
          detail: 'Shows posted entries and upcoming plans side by side for that day.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.62,
          label: 'End-of-day balance',
          detail: 'Projects what your balance will be after scheduled payments finish.',
        ),
      ],
      FeatureGuideScene.plannedList => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.34,
          label: 'Scheduled plan',
          detail: 'Forecasts recurring rent, EMIs, or bills without pretending you already paid.',
        ),
        FeatureGuideCursorCue(
          x: 0.88,
          y: 0.055,
          label: '+ New recurring',
          detail: 'Create a new weekly, monthly, yearly, or custom plan.',
        ),
      ],
      FeatureGuideScene.plannedForm => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.30,
          label: 'Recurring rule',
          detail: 'Pick Type, amount, account, next due date, and how often it repeats.',
        ),
        FeatureGuideCursorCue(
          x: 0.88,
          y: 0.055,
          label: '✓ Save plan',
          detail: 'Once saved, future occurrences appear on Calendar and Home automatically.',
        ),
      ],
      FeatureGuideScene.plannedPosted => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.34,
          label: 'Past payments',
          detail: 'Every posted bill lives safely in History — even if you delete the schedule.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.54,
          label: 'Adjust or skip',
          detail: 'Edit a single real amount or skip one month without breaking the plan.',
        ),
      ],
      FeatureGuideScene.loansList => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.32,
          label: 'Loan control center',
          detail: 'See remaining balance, interest rate, paid progress, and next scheduled EMI.',
        ),
        FeatureGuideCursorCue(
          x: 0.88,
          y: 0.055,
          label: '+ Add loan',
          detail:
              'Add a new loan or overdraft and optionally schedule its EMI.',
        ),
      ],
      FeatureGuideScene.loanForm => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.36,
          label: 'Repayment schedule',
          detail: 'Linking an EMI connects this loan directly to Planned payments & Calendar.',
        ),
        FeatureGuideCursorCue(
          x: 0.88,
          y: 0.055,
          label: '✓ Save loan',
          detail: 'Tracks every repayment and reduces remaining balance automatically.',
        ),
      ],
      FeatureGuideScene.loanForecastChart => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.32,
          label: 'Emergency cash floor',
          detail: 'Protects your liquid savings before suggesting extra loan repayments.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.56,
          label: 'Payoff projection',
          detail: 'Compare normal EMIs with extra monthly payments to estimate interest saved.',
        ),
      ],
      FeatureGuideScene.reviewParseFlow ||
      FeatureGuideScene.reviewApprove => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.34,
          label: 'Detected bank alert',
          detail: '1Wallet reads the amount, merchant & account digits privately on-device.',
        ),
        FeatureGuideCursorCue(
          x: 0.72,
          y: 0.48,
          label: 'Approve or Dismiss',
          detail: 'Approve adds a real transaction. Dismiss skips it without touching balances.',
        ),
      ],
      FeatureGuideScene.reviewAlerts => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.30,
          label: 'Bill & due reminders',
          detail: 'Card due dates and upcoming plans appear here so nothing slips past you.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.52,
          label: 'Alerts never post money',
          detail: 'Reading a reminder just informs you — your ledger stays unchanged.',
        ),
      ],
      FeatureGuideScene.capturePermissions => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.30,
          label: 'SMS Auto-Capture',
          detail: 'Optional Android access that parses bank texts locally and ignores OTPs.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.50,
          label: 'Notification Capture',
          detail: 'Choose only the banking apps you want to listen to — reviewed before posting.',
        ),
      ],
      FeatureGuideScene.workflowOverview ||
      FeatureGuideScene.workflowBuilder ||
      FeatureGuideScene.workflowPreview => const [
        FeatureGuideCursorCue(
          x: 0.83,
          y: 0.46,
          label: 'Rule ON/OFF switch',
          detail: 'Toggle any automation on or off — active rules run on every new record.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.76,
          label: 'Start from a template',
          detail: 'Tap Organize, Spot patterns, or Tax & reports presets to build a rule fast.',
        ),
      ],
      FeatureGuideScene.widgetsCustomize => const [
        FeatureGuideCursorCue(
          x: 0.82,
          y: 0.28,
          label: 'Show or hide cards',
          detail: 'Turn dashboard widgets on or off without ever affecting your transactions.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.46,
          label: 'Reorder your Home',
          detail: 'Put the cards you check most often right at the top.',
        ),
      ],
      FeatureGuideScene.privacyLockBackup => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.30,
          label: 'Encrypted snapshot',
          detail: 'Export password-protected AES-256 backups to keep your wallet safe.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.52,
          label: 'Restore anytime',
          detail:
              'Keep your backup password safe — only you can decrypt the file.',
        ),
      ],
      FeatureGuideScene.appearanceCurrency => const [
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.28,
          label: 'Personalize 1Wallet',
          detail: 'Switch between Light, Dark & AMOLED themes, Glass effect, and currencies.',
        ),
        FeatureGuideCursorCue(
          x: 0.50,
          y: 0.54,
          label: 'Biometric lock & guides',
          detail: 'Lock your wallet with fingerprint/PIN and revisit these guides anytime.',
        ),
      ],
    };
  }

  /// Syncs the isolated preview container's selected account filter with the
  /// active cursor cue so clicking an account tile genuinely filters Home.
  void _syncPreviewState(String? targetAccountId) {
    final container = _previewContainer;
    if (container == null || targetAccountId == _lastAppliedAccountFilter) {
      return;
    }
    _lastAppliedAccountFilter = targetAccountId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _previewContainer == null) return;
      _previewContainer!.read(homeSelectedAccountProvider.notifier).state =
          targetAccountId;
    });
  }

  Widget _buildRealScreen({
    required FeatureGuideScene scene,
    required bool drawerOpen,
    required int? switchedTab,
    required bool addRecordOpen,
  }) {
    if (addRecordOpen) {
      return const AddRecordScreen(initialType: 'expense');
    }
    if (switchedTab == 1) {
      return TransactionsScreen(onMenuPressed: _noop);
    }
    if (switchedTab == 2) {
      return CalendarScreen(onMenuPressed: _noop);
    }
    if (switchedTab == 3) {
      return AccountsScreen(onMenuPressed: _noop);
    }

    final base = switch (scene) {
      FeatureGuideScene.homeOverview ||
      FeatureGuideScene.bottomNavSpotlight ||
      FeatureGuideScene.drawerMenu => HomeScreen(
        onMenuPressed: _noop,
        onTabSelected: _noopTab,
      ),
      FeatureGuideScene.addRecordTypes => const AddRecordScreen(
        initialType: 'expense',
      ),
      FeatureGuideScene.addRecordForm => const AddRecordScreen(
        initialType: 'expense',
        initialAmountMinor: 45000,
      ),
      FeatureGuideScene.addRecordSaved => TransactionsScreen(
        onMenuPressed: _noop,
      ),
      FeatureGuideScene.accountsOverview ||
      FeatureGuideScene.accountSettings ||
      FeatureGuideScene.secureCredentials ||
      FeatureGuideScene.suffixMatching => AccountsScreen(onMenuPressed: _noop),
      FeatureGuideScene.plannedList ||
      FeatureGuideScene.plannedPosted => RecurringScreen(
        mode: scene == FeatureGuideScene.plannedPosted ? 'past' : 'overview',
      ),
      FeatureGuideScene.plannedForm => const RecurringScreen(mode: 'new'),
      FeatureGuideScene.calendarMonth || FeatureGuideScene.calendarDaySheet =>
        CalendarScreen(onMenuPressed: _noop),
      FeatureGuideScene.loansList => const LoansScreen(mode: 'overview'),
      FeatureGuideScene.loanForm => const LoansScreen(mode: 'new'),
      FeatureGuideScene.loanForecastChart => const LoansScreen(
        mode: 'forecast',
      ),
      FeatureGuideScene.reviewParseFlow ||
      FeatureGuideScene.reviewApprove ||
      FeatureGuideScene.reviewAlerts => const ReviewQueueScreen(),
      FeatureGuideScene.capturePermissions => const AutoCaptureHubScreen(),
      FeatureGuideScene.workflowOverview ||
      FeatureGuideScene.workflowBuilder ||
      FeatureGuideScene.workflowPreview => const WorkflowsScreen(),
      FeatureGuideScene.widgetsCustomize => const WidgetsManagerScreen(),
      FeatureGuideScene.privacyLockBackup => const DataBackupScreen(),
      FeatureGuideScene.appearanceCurrency => const SettingsScreen(),
    };

    if (scene != FeatureGuideScene.drawerMenu) return base;

    // Animated real AppMainDrawer sliding smoothly in after clicking ☰
    return Stack(
      fit: StackFit.expand,
      children: [
        base,
        IgnorePointer(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 280),
            opacity: drawerOpen ? 0.45 : 0.0,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
        AnimatedSlide(
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
          offset: drawerOpen ? Offset.zero : const Offset(-1.02, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 300,
              child: AppMainDrawer(selectedIndex: 0, onTabSelected: _noopTab),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final cues = _cuesForScene(widget.step.scene);
    final progress = disableMotion ? 0.36 : widget.progress;

    // Determine active cursor cue, click phase, tooltip visibility, and live UI reactions
    final bool hasSecond = cues.length > 1;
    final bool clickedFirst =
        progress >= 0.30 && (!hasSecond || progress < 0.50);
    final bool clickedSecond = hasSecond && progress >= 0.72;
    final FeatureGuideCursorCue? activeTooltipCue = clickedSecond
        ? cues[1]
        : clickedFirst
        ? cues[0]
        : null;

    // Live UI state reactions driven by simulated clicks
    final bool drawerOpen =
        widget.step.scene == FeatureGuideScene.drawerMenu &&
        (disableMotion || progress >= 0.32);
    final String? selectedAccount = clickedSecond
        ? cues[1].selectsAccountId
        : clickedFirst
        ? cues[0].selectsAccountId
        : null;
    final int? switchedTab = (clickedFirst && cues[0].switchToTab != null)
        ? cues[0].switchToTab
        : null;
    final bool addRecordOpen = clickedSecond && cues[1].opensAddRecord;

    _syncPreviewState(selectedAccount);

    final showBottomNav =
        (widget.step.highlightTab != null || widget.step.highlightFab) &&
        !drawerOpen &&
        !addRecordOpen;
    final effectiveActiveTab = switchedTab ?? widget.step.highlightTab ?? 0;

    if (showBottomNav &&
        widget.step.scene == FeatureGuideScene.bottomNavSpotlight) {
      _measureRealTargets();
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? scheme.surfaceContainerLowest
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.78),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.52 : 0.12),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Subtle live-demo phone status bar
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xxs + 2,
            ),
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.48),
            child: Row(
              children: [
                Text(
                  '9:41',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  Icons.circle_rounded,
                  size: 6,
                  color: widget.isPlaying
                      ? scheme.primary
                      : scheme.onSurfaceVariant.withValues(alpha: 0.5),
                ),
                const SizedBox(width: AppSpacing.xxs),
                Expanded(
                  child: Text(
                    widget.isPlaying ? 'LIVE DEMO · SAMPLE DATA' : 'PAUSED',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: widget.isPlaying
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Icon(
                  Icons.wifi_rounded,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),

          // Live exact Flutter screen viewport with cursor, ripples & tooltip bubble
          AspectRatio(
            aspectRatio: _virtualSize.width / _virtualSize.height,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity < -180 && widget.onNext != null) {
                  widget.onNext!();
                } else if (velocity > 180 && widget.onPrevious != null) {
                  widget.onPrevious!();
                }
              },
              onTapUp: (details) {
                final box = context.findRenderObject() as RenderBox?;
                final width = box?.size.width ?? 300;
                final dx = details.localPosition.dx;
                if (dx < width * 0.25 && widget.onPrevious != null) {
                  widget.onPrevious!();
                } else if (dx > width * 0.75 && widget.onNext != null) {
                  widget.onNext!();
                } else {
                  widget.onTogglePlay();
                }
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    key: _stageKey,
                    fit: StackFit.expand,
                    children: [
                      // Real 1Wallet screen rendered from isolated sample state
                      IgnorePointer(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: _virtualSize.width,
                            height: _virtualSize.height,
                            child: MediaQuery(
                              data: MediaQuery.of(context).copyWith(
                                size: _virtualSize,
                                padding: EdgeInsets.zero,
                                viewPadding: EdgeInsets.zero,
                                viewInsets: EdgeInsets.zero,
                                textScaler: TextScaler.noScaling,
                              ),
                              child: UncontrolledProviderScope(
                                container: _previewContainer!,
                                child: Material(
                                  color: scheme.surface,
                                  child: ClipRect(
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        _buildRealScreen(
                                          scene: widget.step.scene,
                                          drawerOpen: drawerOpen,
                                          switchedTab: switchedTab,
                                          addRecordOpen: addRecordOpen,
                                        ),
                                        if (showBottomNav)
                                          Positioned(
                                            left: 0,
                                            right: 0,
                                            bottom: AppSpacing.xxs,
                                            child: KeyedSubtree(
                                              key: _navBarKey,
                                              child: BottomIslandNavBar(
                                                items: const [
                                                  IslandTabItem(
                                                    title: 'Home',
                                                    icon: Icons.home_outlined,
                                                    activeIcon:
                                                        Icons.home_rounded,
                                                  ),
                                                  IslandTabItem(
                                                    title: 'History',
                                                    icon: Icons
                                                        .receipt_long_outlined,
                                                    activeIcon: Icons
                                                        .receipt_long_rounded,
                                                    pageIndex: 1,
                                                  ),
                                                  IslandTabItem(
                                                    title: 'Calendar',
                                                    icon: Icons
                                                        .calendar_month_outlined,
                                                    activeIcon: Icons
                                                        .calendar_month_rounded,
                                                    pageIndex: 2,
                                                  ),
                                                  IslandTabItem(
                                                    title: 'Accounts',
                                                    icon: Icons.wallet_outlined,
                                                    activeIcon:
                                                        Icons.wallet_rounded,
                                                    pageIndex: 3,
                                                  ),
                                                ],
                                                selectedIndex:
                                                    effectiveActiveTab,
                                                onSelected: _noopTab,
                                                compactAction: false,
                                                action: KeyedSubtree(
                                                  key: _fabKey,
                                                  child:
                                                      IslandFloatingActionButton(
                                                        icon: Icons.add_rounded,
                                                        tooltip:
                                                            effectiveActiveTab ==
                                                                3
                                                            ? 'Add account'
                                                            : 'Add record',
                                                        onPressed: _noop,
                                                      ),
                                                ),
                                              ),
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

                      // Animated mouse pointer, hover glow, and click ripple burst
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _AnimatedCursorPainter(
                            cues: cues,
                            progress: progress,
                            color: scheme.primary,
                            isDark: isDark,
                            reduceMotion: disableMotion,
                          ),
                        ),
                      ),

                      // Floating plain-English explanation bubble right next to clicked target
                      if (activeTooltipCue != null)
                        _FloatingCueTooltip(
                          cue: activeTooltipCue,
                          containerSize: constraints.biggest,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),

          // Dedicated callout footer strip so it never covers the live UI or cursor
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh.withValues(alpha: 0.55),
              border: Border(
                top: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.30),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.touch_app_outlined, size: 15, color: scheme.primary),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    activeTooltipCue?.label ?? widget.step.calloutLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  'Tap sides to skip',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Positioned floating explanation bubble that appears right next to the
/// clicked control, automatically choosing above or below so it stays inside
/// the preview frame and never obscures the pointer tip.
class _FloatingCueTooltip extends StatelessWidget {
  const _FloatingCueTooltip({required this.cue, required this.containerSize});

  final FeatureGuideCursorCue cue;
  final Size containerSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxBubbleWidth = math.min(240.0, containerSize.width - 24);
    final targetY = cue.y * containerSize.height;
    final showAbove = targetY > containerSize.height * 0.58;

    return Positioned(
      left: AppSpacing.sm,
      right: AppSpacing.sm,
      top: showAbove
          ? math.max(AppSpacing.sm, targetY - 96)
          : math.min(
              math.max(AppSpacing.sm, containerSize.height - 96),
              targetY + 26,
            ),
      child: IgnorePointer(
        child: Align(
          alignment: cue.x < 0.38
              ? Alignment.centerLeft
              : cue.x > 0.62
              ? Alignment.centerRight
              : Alignment.center,
          child: Container(
            constraints: BoxConstraints(maxWidth: maxBubbleWidth),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: scheme.primary.withValues(alpha: 0.72),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.32),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.xxs),
                    Flexible(
                      child: Text(
                        cue.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxxs),
                Text(
                  cue.detail,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints a smooth animated mouse cursor that glides between [cues], shows a
/// glowing hover ring around the tip, dips slightly on click, and emits an
/// expanding double-ring ripple burst when clicking.
class _AnimatedCursorPainter extends CustomPainter {
  const _AnimatedCursorPainter({
    required this.cues,
    required this.progress,
    required this.color,
    required this.isDark,
    required this.reduceMotion,
  });

  final List<FeatureGuideCursorCue> cues;
  final double progress;
  final Color color;
  final bool isDark;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    if (cues.isEmpty) return;
    final p0 = Offset(cues[0].x * size.width, cues[0].y * size.height);
    final p1 = cues.length > 1
        ? Offset(cues[1].x * size.width, cues[1].y * size.height)
        : p0;
    final start = Offset(size.width * 0.50, size.height * 0.62);

    Offset cursorPos;
    double hoverAlpha = 0.0;
    double rippleT = -1.0;
    Offset rippleOrigin = p0;
    double cursorScale = 1.0;

    if (reduceMotion) {
      cursorPos = p0;
      hoverAlpha = 0.85;
    } else if (progress < 0.20) {
      final t = Curves.easeInOutCubic.transform(progress / 0.20);
      cursorPos = Offset.lerp(start, p0, t)!;
    } else if (progress < 0.30) {
      cursorPos = p0;
      hoverAlpha = ((progress - 0.20) / 0.10).clamp(0.0, 1.0);
    } else if (progress < 0.44) {
      cursorPos = p0;
      rippleOrigin = p0;
      rippleT = (progress - 0.30) / 0.14;
      hoverAlpha = 1.0 - rippleT * 0.3;
      cursorScale = 1.0 - math.sin(rippleT * math.pi) * 0.16;
    } else if (progress < 0.50) {
      cursorPos = p0;
      hoverAlpha = 0.65;
    } else if (progress < 0.64) {
      final t = Curves.easeInOutCubic.transform((progress - 0.50) / 0.14);
      cursorPos = Offset.lerp(p0, p1, t)!;
      hoverAlpha = (1.0 - t) * 0.35;
    } else if (progress < 0.72) {
      cursorPos = p1;
      hoverAlpha = ((progress - 0.64) / 0.08).clamp(0.0, 1.0);
    } else if (progress < 0.88) {
      cursorPos = p1;
      rippleOrigin = p1;
      rippleT = (progress - 0.72) / 0.16;
      hoverAlpha = 1.0 - rippleT * 0.3;
      cursorScale = 1.0 - math.sin(rippleT * math.pi) * 0.16;
    } else {
      cursorPos = p1;
      hoverAlpha = 0.70;
    }

    // 1. Hover halo glow right beneath the pointer tip
    if (hoverAlpha > 0) {
      canvas.drawCircle(
        cursorPos,
        20,
        Paint()..color = color.withValues(alpha: 0.22 * hoverAlpha),
      );
      canvas.drawCircle(
        cursorPos,
        13,
        Paint()
          ..color = color.withValues(alpha: 0.78 * hoverAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    // 2. Click ripple burst (dual expanding rings + soft flash fill)
    if (rippleT >= 0 && rippleT <= 1) {
      final eased = Curves.easeOutCubic.transform(rippleT);
      final fade = (1.0 - rippleT).clamp(0.0, 1.0);
      canvas.drawCircle(
        rippleOrigin,
        6 + eased * 26,
        Paint()..color = color.withValues(alpha: 0.32 * fade),
      );
      canvas.drawCircle(
        rippleOrigin,
        10 + eased * 36,
        Paint()
          ..color = color.withValues(alpha: 0.90 * fade)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8 * fade + 0.6,
      );
      canvas.drawCircle(
        rippleOrigin,
        4 + eased * 20,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.82 * fade)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }

    // 3. Crisp vector mouse cursor arrow anchored at its exact tip
    canvas.save();
    canvas.translate(cursorPos.dx, cursorPos.dy);
    canvas.scale(cursorScale, cursorScale);

    final arrow = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 22)
      ..lineTo(5.6, 17.2)
      ..lineTo(9.8, 25.0)
      ..lineTo(13.2, 23.2)
      ..lineTo(9.0, 15.6)
      ..lineTo(15.6, 15.2)
      ..close();

    canvas.save();
    canvas.translate(1.5, 2.2);
    canvas.drawPath(
      arrow,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.restore();

    canvas.drawPath(arrow, Paint()..color = Colors.white);
    canvas.drawPath(
      arrow,
      Paint()
        ..color = Colors.black.withValues(alpha: isDark ? 0.88 : 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_AnimatedCursorPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.isDark != isDark ||
      oldDelegate.reduceMotion != reduceMotion;
}
