import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'sms_inbox_reader.dart';

/// Hub for choosing and configuring automatic transaction capture sources:
/// SMS-based capture and notification-based capture.
class AutoCaptureHubScreen extends ConsumerStatefulWidget {
  const AutoCaptureHubScreen({super.key});

  static const openSmsKey = Key('auto-capture-open-sms');
  static const openNotificationsKey = Key('auto-capture-open-notifications');

  @override
  ConsumerState<AutoCaptureHubScreen> createState() =>
      _AutoCaptureHubScreenState();
}

class _AutoCaptureHubScreenState extends ConsumerState<AutoCaptureHubScreen>
    with WidgetsBindingObserver {
  bool _smsAvailable = false;
  bool _smsGranted = false;
  bool _notificationGranted = false;
  bool _checkedNative = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isAndroid) {
      _refreshStatus();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isAndroid) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    final available = await isAndroidSmsInboxAvailable();
    final smsState = available
        ? await getAndroidSmsPermissionState()
        : const AndroidSmsPermissionState(
            read: AndroidSmsPermissionStatus.unavailable,
            receive: AndroidSmsPermissionStatus.unavailable,
            overall: 'unavailable',
          );
    final notificationGranted = available
        ? await getAndroidNotificationPermissionState()
        : false;
    if (!mounted) return;
    setState(() {
      _smsAvailable = available;
      _smsGranted = smsState.overall == 'granted';
      _notificationGranted = notificationGranted;
      _checkedNative = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final prefs = state.preferences;
    final pendingCount = state.captureCandidates
        .where((c) => c.status == 'pending')
        .length;

    return RouteScaffold(
      title: 'Auto Capture',
      actions: [
        HeaderIconButton(
          icon: Icons.bug_report_outlined,
          semanticLabel: 'Capture diagnostics',
          onPressed: () => context.push('/auto-capture/debug'),
        ),
        HeaderIconButton(
          icon: Icons.fact_check_outlined,
          semanticLabel: 'Review queue',
          onPressed: () => context.push('/review'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'SMS Auto-Capture',
            subtitle:
                'Read bank SMS alerts automatically, scan your SMS inbox, and customize SMS trigger and ignore keywords.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(
                  icon: Icons.sms_outlined,
                  label: 'Capture status',
                  value: prefs.smsCaptureEnabled ? 'Enabled' : 'Off',
                  tone: prefs.smsCaptureEnabled
                      ? MetricTone.positive
                      : MetricTone.standard,
                ),
                InfoRow(
                  icon: Icons.security_outlined,
                  label: 'SMS permission',
                  value: !_isAndroid
                      ? 'Android only'
                      : !_checkedNative
                      ? 'Checking…'
                      : !_smsAvailable
                      ? 'Unavailable'
                      : _smsGranted
                      ? 'Granted'
                      : 'Not granted',
                  tone: !_isAndroid
                      ? MetricTone.warning
                      : (_checkedNative && _smsGranted)
                      ? MetricTone.positive
                      : MetricTone.warning,
                ),
                InfoRow(
                  icon: Icons.tune_rounded,
                  label: 'Keyword rules',
                  value:
                      '${prefs.smsTriggerWords.length} triggers · ${prefs.smsIgnoreWords.length} ignores',
                ),
                const SizedBox(height: AppSpacing.sm),
                FilledButton.tonalIcon(
                  key: AutoCaptureHubScreen.openSmsKey,
                  onPressed: () => context.push('/import-sms'),
                  icon: const Icon(Icons.sms_outlined),
                  label: const Text(
                    'Open SMS',
                    semanticsLabel: 'Configure SMS capture',
                  ),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.md),
          SectionCard(
            title: 'Notification Auto-Capture',
            subtitle:
                'Listen to bank and wallet app notifications automatically, choose monitored apps, and inspect active alerts.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(
                  icon: Icons.notifications_active_outlined,
                  label: 'Capture status',
                  value: prefs.notificationCaptureEnabled ? 'Enabled' : 'Off',
                  tone: prefs.notificationCaptureEnabled
                      ? MetricTone.positive
                      : MetricTone.standard,
                ),
                InfoRow(
                  icon: Icons.verified_user_outlined,
                  label: 'Notification Access',
                  value: !_isAndroid
                      ? 'Android only'
                      : !_checkedNative
                      ? 'Checking…'
                      : _notificationGranted
                      ? 'Granted'
                      : 'Not granted',
                  tone: !_isAndroid
                      ? MetricTone.warning
                      : (_checkedNative && _notificationGranted)
                      ? MetricTone.positive
                      : MetricTone.warning,
                ),
                InfoRow(
                  icon: Icons.apps_outlined,
                  label: 'Target apps',
                  value: '${prefs.notificationTargetPackages.length} selected',
                ),
                const SizedBox(height: AppSpacing.sm),
                FilledButton.tonalIcon(
                  key: AutoCaptureHubScreen.openNotificationsKey,
                  onPressed: () => context.push('/notification-capture'),
                  icon: const Icon(Icons.notifications_outlined),
                  label: const Text(
                    'Open alerts',
                    semanticsLabel: 'Configure Notification capture',
                  ),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.md),
          AppGroupedSection(
            header: 'More capture tools',
            children: [
              AppGroupedTile(
                leading: const Icon(Icons.inbox_outlined),
                title: const Text('Review inbox'),
                subtitle: Text(
                  pendingCount == 0
                      ? 'No pending captured transactions to review.'
                      : '$pendingCount captured ${pendingCount == 1 ? 'item' : 'items'} waiting for review.',
                ),
                showChevron: true,
                onTap: () => context.push('/review'),
              ),
              const GlassDivider(),
              AppGroupedTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('Automations'),
                subtitle: const Text(
                  'Automatically tag, categorize, and organize captured entries.',
                ),
                showChevron: true,
                onTap: () => context.push('/workflows'),
              ),
              const GlassDivider(),
              AppGroupedTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Capture diagnostics'),
                subtitle: const Text(
                  'Inspect recent parsing decisions and native queue logs.',
                ),
                showChevron: true,
                onTap: () => context.push('/auto-capture/debug'),
              ),
              const GlassDivider(),
              AppGroupedTile(
                leading: const Icon(Icons.security_outlined),
                title: const Text('Device permissions'),
                subtitle: const Text(
                  'Grant or review SMS and notification access permissions.',
                ),
                showChevron: true,
                onTap: () => context.push('/device-permissions'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
