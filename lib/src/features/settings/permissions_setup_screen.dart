import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../auth/auth_controller.dart';
import '../../design/tokens.dart';
import '../../features/capture/sms_inbox_reader.dart';
import '../../features/launch/brand_widgets.dart';
import '../../features/settings/permission_setup_controller.dart';
import '../../theme/theme_controller.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';

class PermissionsSetupScreen extends ConsumerStatefulWidget {
  const PermissionsSetupScreen({super.key});

  @override
  ConsumerState<PermissionsSetupScreen> createState() =>
      _PermissionsSetupScreenState();
}

class _PermissionsSetupScreenState extends ConsumerState<PermissionsSetupScreen>
    with WidgetsBindingObserver {
  bool _finishing = false;
  bool _notificationAccessGranted = false;
  bool _batteryOptimizationExempt = false;
  bool _smsGranted = false;
  bool _requestingSms = false;
  String? _errorMessage;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isAndroid) {
      _refreshAndroidAccess();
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
      _refreshAndroidAccess();
    }
  }

  Future<void> _refreshAndroidAccess() async {
    final granted = await getAndroidNotificationPermissionState();
    final batteryExempt = await getAndroidBatteryOptimizationExempt();
    final sms = await getAndroidSmsPermissionState();
    if (!mounted) return;
    setState(() {
      _notificationAccessGranted = granted;
      _batteryOptimizationExempt = batteryExempt;
      _smsGranted = sms.overall == 'granted';
    });
  }

  // SMS is a Play-restricted permission: request it only from its own
  // explicit opt-in, never bundled into "Allow access".
  Future<void> _requestSms() async {
    if (_requestingSms) return;
    setState(() => _requestingSms = true);
    try {
      await requestAndroidSmsPermission();
      if (!mounted) return;
      await _refreshAndroidAccess();
    } finally {
      if (mounted) setState(() => _requestingSms = false);
    }
  }

  Future<void> _requestNotificationAccess() async {
    await requestAndroidNotificationPermission();
    if (!mounted) return;
    await _refreshAndroidAccess();
  }

  Future<void> _requestBatteryExemption() async {
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setBool(kBatteryOptimizationPromptShownKey, true);
    } catch (error) {
      debugPrint('Could not persist battery prompt flag: ${error.runtimeType}');
    }
    final opened = await openAndroidBatteryOptimizationSettings();
    if (!opened && mounted) {
      await showAppConfirmDialog(
        context,
        title: 'Open Settings manually',
        message: 'Go to Settings > Apps > 1Wallet > Battery and choose Unrestricted.',
        confirmLabel: 'OK',
        showCancel: false,
        icon: Icons.settings_outlined,
      );
    }
    if (!mounted) return;
    await _refreshAndroidAccess();
  }

  Future<void> _finishSetup({required bool requestPermissions}) async {
    if (_finishing) return;
    final ownerId = ref.read(authControllerProvider).ownerId;
    if (ownerId == null) {
      context.go('/login');
      return;
    }

    setState(() {
      _finishing = true;
      _errorMessage = null;
    });
    var requesting = requestPermissions;
    try {
      if (requestPermissions) {
        final permissions = [
          Permission.notification,
          Permission.camera,
          // Android 13+ uses system Photo Picker / SAF (no READ_MEDIA_* / storage).
          if (!kIsWeb && !_isAndroid) Permission.photos,
        ];
        await permissions.request();
        if (_isAndroid && mounted) {
          final channelAvailable = await isAndroidSmsInboxAvailable().timeout(
            const Duration(milliseconds: 400),
            onTimeout: () => false,
          );
          final notificationGranted = channelAvailable
              ? await getAndroidNotificationPermissionState()
              : false;
          if (mounted) {
            setState(() => _notificationAccessGranted = notificationGranted);
          }
          if (channelAvailable && !notificationGranted && mounted) {
            setState(() => _finishing = false);
            final openSettings = await showAppConfirmDialog(
              context,
              title: 'Allow notification reading?',
              message: 'To auto-capture transactions from bank & payment notifications, allow Notification Access for 1Wallet in Android Settings.',
              confirmLabel: 'Open settings',
              cancelLabel: 'Skip for now',
              icon: Icons.notifications_outlined,
            );
            if (!mounted) return;
            if (openSettings) {
              await requestAndroidNotificationPermission();
              if (mounted) {
                await _refreshAndroidAccess();
              }
              return;
            }
            setState(() => _finishing = true);
          }
        }
      }
      requesting = false;

      if (!mounted) return;
      if (ref.read(authControllerProvider).ownerId != ownerId) {
        context.go('/login');
        return;
      }
      if (_isAndroid) {
        try {
          await ref
              .read(sharedPreferencesProvider)
              .setBool(kBatteryOptimizationPromptShownKey, true);
        } catch (error) {
          debugPrint(
            'Could not persist battery prompt flag: ${error.runtimeType}',
          );
        }
      }
      await ref
          .read(permissionSetupControllerProvider.notifier)
          .setCompleted(ownerId, true);

      if (!mounted) return;
      if (ref.read(authControllerProvider).ownerId != ownerId) {
        context.go('/login');
        return;
      }
      context.go('/');
    } catch (error, stack) {
      debugPrint('Could not finish permission setup: ${error.runtimeType}');
      debugPrintStack(stackTrace: stack);
      if (mounted) {
        setState(() {
          _errorMessage = requesting
              ? 'Could not request permissions. Try again or choose Not now.'
              : 'Could not save setup. Check device storage and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return RouteScaffold(
      title: 'Setup',
      scrollView: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xl,
                vertical: AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StaggeredFadeIn(
                    child: Text(
                      'Almost\nthere.',
                      textAlign: TextAlign.left,
                      style:
                          (MediaQuery.textScalerOf(context).scale(14) > 20
                                  ? theme.textTheme.headlineLarge
                                  : theme.textTheme.displayMedium)
                              ?.copyWith(
                                fontWeight: FontWeight.w900,
                                height: 1.1,
                                letterSpacing: -1,
                              ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  StaggeredFadeIn(
                    delay: const Duration(milliseconds: 100),
                    child: Text(
                      'These permissions are optional. Allow them now or set them up later in Settings.',
                      textAlign: TextAlign.left,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxl),
                  StaggeredFadeIn(
                    delay: const Duration(milliseconds: 200),
                    child: AppPanel(
                      glass: true,
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          if (_isAndroid) ...[
                            _buildPermissionItem(
                              context,
                              icon: Icons.sms_rounded,
                              title: 'Auto-Capture (SMS)',
                              description: 'Automatically track expenses from bank messages.',
                              trailing: _smsGranted
                                  ? Text(
                                      'Granted',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: scheme.positive,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    )
                                  : FilledButton.tonal(
                                      onPressed: _finishing || _requestingSms
                                          ? null
                                          : _requestSms,
                                      style: AppButtonStyles.compact(context),
                                      child: const Text(
                                        'Allow SMS',
                                        semanticsLabel: 'Grant SMS permission',
                                      ),
                                    ),
                            ),
                            Divider(
                              height: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.3,
                              ),
                              indent: 64,
                            ),
                            _buildPermissionItem(
                              context,
                              icon: Icons.notifications_outlined,
                              title: 'Auto-Capture (Notifications)',
                              description: 'Read bank & payment notifications to log transactions automatically.',
                              trailing: _notificationAccessGranted
                                  ? Text(
                                      'Granted',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: scheme.positive,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    )
                                  : FilledButton.tonal(
                                      onPressed: _finishing
                                          ? null
                                          : _requestNotificationAccess,
                                      style: AppButtonStyles.compact(context),
                                      child: const Text('Enable'),
                                    ),
                            ),
                            Divider(
                              height: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.3,
                              ),
                              indent: 64,
                            ),
                            _buildPermissionItem(
                              context,
                              icon: Icons.battery_saver_rounded,
                              title: 'Background activity',
                              description: 'Allow unrestricted battery use so bank alerts and sync keep running reliably.',
                              trailing: _batteryOptimizationExempt
                                  ? Text(
                                      'Allowed',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: scheme.positive,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    )
                                  : FilledButton.tonal(
                                      onPressed: _finishing
                                          ? null
                                          : _requestBatteryExemption,
                                      style: AppButtonStyles.compact(context),
                                      child: const Text('Allow'),
                                    ),
                            ),
                            Divider(
                              height: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.3,
                              ),
                              indent: 64,
                            ),
                          ],
                          _buildPermissionItem(
                            context,
                            icon: Icons.notifications_active_rounded,
                            title: 'Notifications',
                            description:
                                'Get timely reminders for upcoming bills.',
                          ),
                          Divider(
                            height: 1,
                            color: scheme.outlineVariant.withValues(alpha: 0.3),
                            indent: 64,
                          ),
                          _buildPermissionItem(
                            context,
                            icon: Icons.camera_alt_rounded,
                            title: 'Attachments',
                            description: 'Attach receipts and documents to your transactions.',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: StaggeredFadeIn(
              delay: const Duration(milliseconds: 300),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_errorMessage != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _errorMessage!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  FilledButton.icon(
                    onPressed: _finishing
                        ? null
                        : () => _finishSetup(requestPermissions: true),
                    style: AppButtonStyles.cta,
                    icon: _finishing
                        ? const AppInlineSpinner()
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: Text(_finishing ? 'Please wait...' : 'Allow access'),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  TextButton(
                    onPressed: _finishing
                        ? null
                        : () => _finishSetup(requestPermissions: false),
                    style: AppButtonStyles.cta,
                    child: const Text('Not now'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(
                color: scheme.primary.withValues(alpha: 0.3),
                width: 1,
              ),
            ),
            child: Icon(icon, color: scheme.primary, size: 24),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.3,
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  trailing,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
