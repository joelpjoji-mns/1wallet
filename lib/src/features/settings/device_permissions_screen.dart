import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../capture/sms_inbox_reader.dart';
import '../common/route_scaffold.dart';

class DevicePermissionsScreen extends StatefulWidget {
  const DevicePermissionsScreen({super.key});

  @override
  State<DevicePermissionsScreen> createState() =>
      _DevicePermissionsScreenState();
}

class _DevicePermissionsScreenState extends State<DevicePermissionsScreen>
    with WidgetsBindingObserver {
  var _loading = true;
  var _smsAvailable = false;
  var _notificationAvailable = false;
  var _notificationGranted = false;
  var _batteryExempt = false;
  var _cameraStatus = PermissionStatus.denied;
  var _requestingSms = false;
  var _requestingNotifications = false;
  var _requestingBattery = false;
  var _requestingMedia = false;
  AndroidSmsPermissionState _smsState = const AndroidSmsPermissionState(
    read: AndroidSmsPermissionStatus.unavailable,
    receive: AndroidSmsPermissionStatus.unavailable,
    overall: 'unavailable',
  );

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final available = await isAndroidSmsInboxAvailable();
      final state = available
          ? await getAndroidSmsPermissionState()
          : const AndroidSmsPermissionState(
              read: AndroidSmsPermissionStatus.unavailable,
              receive: AndroidSmsPermissionStatus.unavailable,
              overall: 'unavailable',
            );
      final notificationAvailable = _isAndroid && available;
      final notificationGranted = notificationAvailable
          ? await getAndroidNotificationPermissionState()
          : false;
      final batteryExempt = _isAndroid
          ? await getAndroidBatteryOptimizationExempt()
          : false;
      final cameraStatus = kIsWeb
          ? PermissionStatus.granted
          : await Permission.camera.status;
      if (!mounted) return;
      setState(() {
        _smsAvailable = available;
        _smsState = state;
        _notificationAvailable = notificationAvailable;
        _notificationGranted = notificationGranted;
        _batteryExempt = batteryExempt;
        _cameraStatus = cameraStatus;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _smsAvailable = false;
        _notificationAvailable = false;
        _notificationGranted = false;
        _batteryExempt = false;
        _smsState = const AndroidSmsPermissionState(
          read: AndroidSmsPermissionStatus.unavailable,
          receive: AndroidSmsPermissionStatus.unavailable,
          overall: 'unavailable',
        );
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _requestSms() async {
    if (_requestingSms) return;
    setState(() => _requestingSms = true);
    try {
      await requestAndroidSmsPermission();
      await _refresh();
    } finally {
      if (mounted) setState(() => _requestingSms = false);
    }
  }

  Future<void> _requestNotifications() async {
    if (_requestingNotifications) return;
    setState(() => _requestingNotifications = true);
    try {
      await requestAndroidNotificationPermission();
      await _refresh();
    } finally {
      if (mounted) setState(() => _requestingNotifications = false);
    }
  }

  Future<void> _requestBatteryExemption() async {
    if (_requestingBattery) return;
    setState(() => _requestingBattery = true);
    try {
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
      await _refresh();
    } finally {
      if (mounted) setState(() => _requestingBattery = false);
    }
  }

  Future<void> _requestMedia() async {
    if (_requestingMedia) return;
    setState(() => _requestingMedia = true);
    try {
      // Android 13+ removes READ_MEDIA_* in favor of the system Photo Picker;
      // only request Camera (+ Photos on non-Android native platforms).
      await [
        Permission.camera,
        if (!kIsWeb && !_isAndroid) Permission.photos,
      ].request();
      await _refresh();
    } finally {
      if (mounted) setState(() => _requestingMedia = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RouteScaffold(
      title: 'Device permissions',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isAndroid) ...[
            SectionCard(
              title: 'SMS capture',
              subtitle: 'Used for transaction-alert parsing and review queue suggestions.',
              child: _loading
                  ? const AppLoadingState(message: 'Checking SMS availability…')
                  : Column(
                      children: [
                        InfoRow(
                          icon: Icons.sms_outlined,
                          label: 'SMS inbox reader',
                          value: _smsAvailable ? 'Available' : 'Android only',
                          tone: _smsAvailable
                              ? MetricTone.positive
                              : MetricTone.warning,
                        ),
                        InfoRow(
                          icon: Icons.security_outlined,
                          label: 'SMS permission',
                          value: _smsPermissionLabel(_smsState),
                          tone: _smsPermissionTone(_smsState),
                        ),
                        const Gap(AppSpacing.xs),
                        AppActionGroup(
                          children: [
                            FilledButton.icon(
                              onPressed: (!_smsAvailable || _requestingSms)
                                  ? null
                                  : _requestSms,
                              icon: const Icon(Icons.shield_outlined),
                              label: Text(
                                _requestingSms ? 'Requesting…' : 'Allow SMS',
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () => context.push('/auto-capture'),
                              icon: const Icon(Icons.auto_awesome_outlined),
                              label: const Text(
                                'Auto Capture',
                                semanticsLabel: 'Open Auto Capture',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
            const Gap(AppSpacing.sm),
            SectionCard(
              title: 'Notification capture',
              subtitle: 'Used to read bank and payment app notifications for transaction capture.',
              child: _loading
                  ? const AppLoadingState(
                      message: 'Checking notification access…',
                    )
                  : Column(
                      children: [
                        InfoRow(
                          icon: Icons.notifications_outlined,
                          label: 'Notification Access',
                          value: !_notificationAvailable
                              ? 'Android only'
                              : (_notificationGranted
                                    ? 'Granted'
                                    : 'Not granted'),
                          tone: !_notificationAvailable
                              ? MetricTone.warning
                              : (_notificationGranted
                                    ? MetricTone.positive
                                    : MetricTone.warning),
                        ),
                        const Gap(AppSpacing.xs),
                        AppActionGroup(
                          children: [
                            FilledButton.icon(
                              onPressed:
                                  (!_notificationAvailable ||
                                      _requestingNotifications)
                                  ? null
                                  : _requestNotifications,
                              icon: const Icon(Icons.settings_suggest_outlined),
                              label: Text(
                                _requestingNotifications
                                    ? 'Opening…'
                                    : 'Open settings',
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  context.push('/notification-capture'),
                              icon: const Icon(Icons.tune_rounded),
                              label: const Text(
                                'Open alerts',
                                semanticsLabel: 'Open Notification Capture',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
            const Gap(AppSpacing.sm),
          ],
          if (_isAndroid) ...[
            SectionCard(
              title: 'Background activity',
              subtitle: 'Prevents Android battery optimization from stopping bank alert capture or closing 1Wallet in the background. In settings, find 1Wallet in the list and select Unrestricted.',
              child: _loading
                  ? const AppLoadingState(
                      message: 'Checking battery optimization…',
                    )
                  : Column(
                      children: [
                        InfoRow(
                          icon: Icons.battery_saver_rounded,
                          label: 'Unrestricted battery',
                          value: _batteryExempt ? 'Allowed' : 'Restricted',
                          tone: _batteryExempt
                              ? MetricTone.positive
                              : MetricTone.warning,
                        ),
                        const Gap(AppSpacing.xs),
                        AppActionGroup(
                          children: [
                            FilledButton.icon(
                              onPressed: _requestingBattery
                                  ? null
                                  : _requestBatteryExemption,
                              icon: const Icon(Icons.settings_outlined),
                              label: Text(
                                _requestingBattery
                                    ? 'Opening…'
                                    : 'Battery settings',
                                semanticsLabel: 'Open battery settings',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
            const Gap(AppSpacing.sm),
          ],
          SectionCard(
            title: 'Camera and photos',
            subtitle: 'Receipt capture requests camera/photos permission only when you use those flows.',
            child: Column(
              children: [
                InfoRow(
                  icon: Icons.camera_alt_outlined,
                  label: 'Camera',
                  value: switch (_cameraStatus) {
                    PermissionStatus.granted ||
                    PermissionStatus.limited => 'Granted',
                    PermissionStatus.permanentlyDenied => 'Blocked in Settings',
                    PermissionStatus.restricted => 'Restricted',
                    _ => 'Not granted',
                  },
                ),
                InfoRow(
                  icon: Icons.photo_library_outlined,
                  label: 'Photos',
                  value: _isAndroid
                      ? 'System Photo Picker (no permission needed)'
                      : 'Requested on first use',
                ),
                const Gap(AppSpacing.xs),
                AppActionGroup(
                  children: [
                    FilledButton.icon(
                      onPressed: _requestingMedia ? null : _requestMedia,
                      icon: const Icon(Icons.shield_outlined),
                      label: Text(
                        _requestingMedia ? 'Requesting…' : 'Allow media',
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => context.push('/add'),
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Text(
                        'Add record',
                        semanticsLabel: 'Open Add record',
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => context.push('/data-backup'),
                      icon: const Icon(Icons.file_upload_outlined),
                      label: const Text('Data & backup'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.sm),
          SectionCard(
            title: 'Guided setup',
            subtitle: 'Use the setup flow to walk through access and readiness before using automation.',
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: () => context.push('/permissions-setup'),
                icon: const Icon(Icons.checklist_rtl_outlined),
                label: const Text(
                  'Open setup',
                  semanticsLabel: 'Open permissions setup',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _smsPermissionLabel(AndroidSmsPermissionState state) {
  return switch (state.overall) {
    'granted' => 'Granted',
    'partial' => 'Partial',
    'blocked' => 'Blocked',
    'denied' => 'Needed',
    'unavailable' => 'Unavailable',
    _ => 'Needed',
  };
}

MetricTone _smsPermissionTone(AndroidSmsPermissionState state) {
  return switch (state.overall) {
    'granted' => MetricTone.positive,
    'partial' => MetricTone.warning,
    'blocked' => MetricTone.warning,
    'denied' => MetricTone.warning,
    'unavailable' => MetricTone.standard,
    _ => MetricTone.warning,
  };
}
