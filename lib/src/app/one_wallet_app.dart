import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:dynamic_color/dynamic_color.dart';

import '../routing/app_router.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';

import '../auth/auth_controller.dart';
import '../cloud_sync/cloud_sync_controller.dart';
import '../data/ledger_providers.dart';
import '../features/capture/sms_inbox_reader.dart';
import '../offline_mode/offline_mode_controller.dart';
import '../widgets/app_kit.dart';
import '../services/notification_service.dart';
import '../services/native_widget_sync_service.dart';
import '../services/native_widget_snapshot.dart';
import '../services/native_widget_appearance.dart';
import '../startup/startup_state.dart';
import '../security/app_lock.dart';
import '../features/updates/play_store_update_service.dart';
import '../features/updates/play_update_sheet.dart';

@visibleForTesting
String? sanitizeInternalRoute(String route) {
  final trimmed = route.trim();
  if (trimmed.isEmpty || trimmed.length > 512) return null;
  var decoded = trimmed;
  for (var pass = 0; pass < 10; pass++) {
    if (!decoded.contains('%')) break;
    try {
      final next = Uri.decodeFull(decoded);
      if (next == decoded) break;
      decoded = next;
    } catch (_) {
      return null;
    }
  }
  // Reject residual percent-encoding that keeps expanding or malformed escapes.
  if (decoded.contains('%')) {
    try {
      if (Uri.decodeFull(decoded) != decoded) return null;
    } catch (_) {
      return null;
    }
  }
  for (final candidate in [trimmed, decoded]) {
    if (!candidate.startsWith('/') ||
        candidate.startsWith('//') ||
        candidate.contains('://') ||
        candidate.contains('..') ||
        candidate.contains(r'\') ||
        candidate.runes.any((r) => r < 0x20 || r == 0x7f)) {
      return null;
    }
  }
  final parsed = Uri.tryParse(decoded);
  if (parsed == null) return null;
  if (parsed.path.contains('//')) return null;
  if (parsed.path.split('/').any((s) => s == '.' || s == '..')) return null;
  final collapsed = parsed.path.replaceAll(RegExp(r'/+'), '/');
  final normalizedPath = Uri(path: collapsed)
      .normalizePath()
      .path
      .toLowerCase();
  if (RegExp(r'^/account/[^/]+/secure(?:/|$)').hasMatch(normalizedPath) ||
      normalizedPath == '/account-deletion' ||
      normalizedPath.startsWith('/account-deletion/')) {
    return null;
  }
  return trimmed;
}

class OneWalletApp extends ConsumerStatefulWidget {
  const OneWalletApp({super.key});

  @override
  ConsumerState<OneWalletApp> createState() => _OneWalletAppState();
}

class _OneWalletAppState extends ConsumerState<OneWalletApp> {
  late final AppLifecycleListener _listener;
  late final void Function() _cancelSmsRoute;
  late final void Function(String) _notificationRouteHandler;

  String? _pendingSmsRoute;
  String? _pendingNotificationRoute;
  bool _processingSpooledForRoute = false;
  Future<void>? _activeSpoolDrain;
  Map<String, Object>? _nativeAppearance;
  String? _nativeAppearanceSignature;
  bool? _lastSecureWindowEnabled;
  bool? _lastPrivacyModeEnabled;
  bool _batteryPromptCheckedThisSession = false;

  Future<void> _maybePromptBatteryOptimizationOnce() async {
    if (_batteryPromptCheckedThisSession ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !mounted) {
      return;
    }
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains(
      'Test',
    );
    if (isTest) return;
    final startup = ref.read(startupStateProvider);
    if (startup.isPending || startup.destination != StartupDestination.home) {
      return;
    }
    if (ref.read(appLockProvider).locked ||
        ref.read(playStoreUpdateProvider).promptPending ||
        ref.read(playStoreUpdateProvider).status ==
            PlayStoreUpdateStatus.checking ||
        ref.read(playStoreUpdateProvider).isBusy ||
        ref.read(offlineModeControllerProvider).stage !=
            OfflineUpgradeStage.idle ||
        _pendingSmsRoute != null ||
        _pendingNotificationRoute != null ||
        _processingSpooledForRoute) {
      return;
    }
    final router = ref.read(appRouterProvider);
    final currentPath = router.routerDelegate.currentConfiguration.uri.path;
    if (currentPath.isNotEmpty && currentPath != '/') {
      return;
    }
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(kBatteryOptimizationPromptShownKey) ?? false) {
      _batteryPromptCheckedThisSession = true;
      return;
    }
    final dialogContext = router.routerDelegate.navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) return;
    _batteryPromptCheckedThisSession = true;
    final exempt = await getAndroidBatteryOptimizationExempt();
    if (!mounted || !dialogContext.mounted) return;
    if (exempt) {
      await prefs.setBool(kBatteryOptimizationPromptShownKey, true);
      return;
    }
    final postAwaitPath = router.routerDelegate.currentConfiguration.uri.path;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if ((lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        ref.read(appLockProvider).locked ||
        ref.read(playStoreUpdateProvider).promptPending ||
        ref.read(playStoreUpdateProvider).status ==
            PlayStoreUpdateStatus.checking ||
        ref.read(playStoreUpdateProvider).isBusy ||
        ref.read(offlineModeControllerProvider).stage !=
            OfflineUpgradeStage.idle ||
        _pendingSmsRoute != null ||
        _pendingNotificationRoute != null ||
        _processingSpooledForRoute ||
        (postAwaitPath.isNotEmpty && postAwaitPath != '/')) {
      _batteryPromptCheckedThisSession = false;
      return;
    }
    // Mark shown BEFORE opening the dialog so declining, backing out, or
    // killing the app never re-prompts on subsequent launches.
    await prefs.setBool(kBatteryOptimizationPromptShownKey, true);
    if (!dialogContext.mounted) return;
    final openSettings = await showAppConfirmDialog(
      dialogContext,
      title: 'Allow background activity?',
      message:
          'To keep bank alert capture and sync running reliably without Android '
          'stopping 1Wallet in the background, find 1Wallet in the list and '
          'set battery use to Unrestricted. You will only be asked this once.',
      confirmLabel: 'Open settings',
      cancelLabel: 'Not now',
      icon: Icons.battery_saver_rounded,
    );
    if (openSettings) {
      final opened = await openAndroidBatteryOptimizationSettings();
      if (!opened && dialogContext.mounted) {
        await showAppConfirmDialog(
          dialogContext,
          title: 'Open Settings manually',
          message:
              'Could not open battery settings directly. Go to Settings > Apps > '
              '1Wallet > Battery and choose Unrestricted.',
          confirmLabel: 'OK',
          showCancel: false,
          icon: Icons.settings_outlined,
        );
      }
    }
  }

  void _syncNativeWidgets() {
    final startup = ref.read(startupStateProvider);
    final lockEnabled = ref.read(appLockProvider).enabled;
    final ledger = ref.read(ledgerProvider);
    final privacyMode = ledger.preferences.privacyModeEnabled;
    final secureEnabled = lockEnabled || privacyMode;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final ledgerReady = ref.read(ledgerLoadStateProvider).isReady;
      if (ledgerReady && _lastPrivacyModeEnabled != privacyMode) {
        _lastPrivacyModeEnabled = privacyMode;
        unawaited(
          ref
              .read(sharedPreferencesProvider)
              .setBool('one_wallet.device.privacy_mode.v1', privacyMode)
              .then((saved) {
                if (!saved && _lastPrivacyModeEnabled == privacyMode) {
                  _lastPrivacyModeEnabled = null;
                }
              })
              .catchError((Object error) {
                debugPrint('privacy_mode persist failed: ${error.runtimeType}');
                if (_lastPrivacyModeEnabled == privacyMode) {
                  _lastPrivacyModeEnabled = null;
                }
              }),
        );
      }
      final shouldSecure = ledgerReady ? secureEnabled : lockEnabled;
      if ((ledgerReady || lockEnabled) &&
          _lastSecureWindowEnabled != shouldSecure) {
        _lastSecureWindowEnabled = shouldSecure;
        unawaited(
          const MethodChannel('com.joelpjoji.one.wallet/sms')
              .invokeMethod<void>('setSecureWindow', {'enabled': shouldSecure})
              .catchError((Object error) {
                debugPrint('setSecureWindow failed: ${error.runtimeType}');
                if (_lastSecureWindowEnabled == shouldSecure) {
                  _lastSecureWindowEnabled = null;
                }
              }),
        );
      }
    }
    final availability = lockEnabled
        ? NativeWidgetAvailability.private
        : startup.isRecoverableError
        ? NativeWidgetAvailability.error
        : startup.isPending
        ? NativeWidgetAvailability.loading
        : startup.destination == StartupDestination.home
        ? NativeWidgetAvailability.ready
        : startup.destination == StartupDestination.login ||
              startup.destination == StartupDestination.deletion
        ? NativeWidgetAvailability.signedOut
        : NativeWidgetAvailability.loading;
    NativeWidgetSyncService.syncWidgets(
      ref.read(ledgerProvider),
      availability: availability,
      appearance: _nativeAppearance,
    );
  }

  @override
  void initState() {
    super.initState();
    _notificationRouteHandler = (route) {
      if (mounted) {
        _pendingNotificationRoute = route;
        _tryPushPendingRoute();
      }
    };
    NotificationService.onNotificationTapped = _notificationRouteHandler;
    NotificationService.checkPendingNotificationLaunch((route) {
      if (mounted) {
        _pendingNotificationRoute = route;
        _tryPushPendingRoute();
      }
    });

    _listener = AppLifecycleListener(onStateChange: _onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _syncNativeWidgets();
      final route = await getInitialSmsRoute();
      if (!mounted) return;
      if (route != null && mounted) {
        _pendingSmsRoute = route;
        _tryPushPendingRoute();
      }
      NotificationService.checkPendingNotificationLaunch((route) {
        if (mounted) {
          _pendingNotificationRoute = route;
          _tryPushPendingRoute();
        }
      });
      if (!ref.read(authControllerProvider).isLocalOnly) {
        await ref
            .read(cloudSyncControllerProvider.notifier)
            .checkAndTriggerSync();
      }
      if (mounted) {
        _syncNativeWidgets();
        unawaited(_maybePromptBatteryOptimizationOnce());
      }
    });
    _cancelSmsRoute = listenForSmsRoute(
      (route) {
        if (mounted) {
          _pendingSmsRoute = route;
          _tryPushPendingRoute();
        }
      },
      onCaptureDismissed: (candidateId, owner) {
        if (mounted) {
          ref
              .read(ledgerProvider.notifier)
              .dismissCaptureFromSystemNotification(
                candidateId,
                expectedOwner: owner,
              );
        }
      },
    );
  }

  void _tryPushPendingRoute() {
    if (!mounted) return;
    final startup = ref.read(startupStateProvider);
    if (startup.isPending ||
        startup.destination != StartupDestination.home ||
        ref.read(appLockProvider).locked) {
      return;
    }

    final String? rawRoute;
    if (_pendingNotificationRoute != null) {
      rawRoute = _pendingNotificationRoute;
      _pendingNotificationRoute = null;
    } else if (_pendingSmsRoute != null) {
      rawRoute = _pendingSmsRoute;
      _pendingSmsRoute = null;
    } else {
      rawRoute = null;
    }
    final route = rawRoute == null ? null : sanitizeInternalRoute(rawRoute);
    if (route != null) {
      final parsedRoute = Uri.tryParse(route);
      final isCaptureRoute =
          route == '/review' ||
          route == '/auto-capture' ||
          route.startsWith('/import-sms') ||
          route.startsWith('/capture') ||
          (parsedRoute != null &&
              parsedRoute.path == '/add' &&
              parsedRoute.queryParameters.containsKey('captureCandidateId'));
      if (isCaptureRoute) {
        // Process any spooled notifications/SMS first so the review queue is
        // populated *before* we navigate to it.
        _processPendingSpoolThenPush(route);
      } else {
        _pushRoute(route);
      }
    }
  }

  Future<void> _pushRoute(String route) async {
    if (!mounted) return;
    final trimmed = sanitizeInternalRoute(route);
    if (trimmed == null) return;
    final startup = ref.read(startupStateProvider);
    final lock = ref.read(appLockProvider);
    if (startup.isPending ||
        startup.destination != StartupDestination.home ||
        lock.locked) {
      _pendingNotificationRoute = trimmed;
      return;
    }
    final router = ref.read(appRouterProvider);
    final currentLoc = router.routerDelegate.currentConfiguration.uri
        .toString();
    if (currentLoc != trimmed) {
      if (trimmed == '/' || trimmed.startsWith('/?tab=')) {
        router.go(trimmed);
      } else {
        await router.push(trimmed);
      }
    }
  }

  Future<void> _processPendingSpoolThenPush(String route) async {
    var targetRoute = route;
    if (_activeSpoolDrain != null) {
      await _activeSpoolDrain;
    }
    if (_activeSpoolDrain == null) {
      _processingSpooledForRoute = true;
      final drain = () async {
        try {
          final ledger = ref.read(ledgerProvider.notifier);
          await ledger.processSpooledSms();
          await ledger.processSpooledNotifications();
        } catch (_) {
          // Ignore spool errors so route navigation is never dropped
        } finally {
          _processingSpooledForRoute = false;
          _activeSpoolDrain = null;
        }
      }();
      _activeSpoolDrain = drain;
      await drain;
    }
    final parsed = Uri.tryParse(targetRoute);
    final candidateId = parsed?.queryParameters['captureCandidateId'];
    if (parsed?.path == '/add' &&
        candidateId != null &&
        candidateId.isNotEmpty) {
      final isPending = ref
          .read(ledgerProvider)
          .captureCandidates
          .any((c) => c.id == candidateId && c.status == 'pending');
      if (!isPending) {
        targetRoute = '/review';
      }
    }
    await _pushRoute(targetRoute);
  }

  @override
  void dispose() {
    _cancelSmsRoute();
    if (identical(
      NotificationService.onNotificationTapped,
      _notificationRouteHandler,
    )) {
      NotificationService.onNotificationTapped = null;
    }
    _listener.dispose();
    super.dispose();
  }

  void _onStateChanged(AppLifecycleState state) {
    if (ref.read(ledgerProvider.notifier).isDeletionPending) return;
    if (state == AppLifecycleState.resumed) {
      ref.read(ledgerProvider.notifier).resumeSpoolPolling();
      // If there's a pending navigation route (e.g. tapping the auto-capture
      // notification), _processPendingSpoolThenPush already handles spool
      // processing + navigation atomically. Only fire background processing
      // here when there is no pending route, to avoid double-processing.
      if (_pendingSmsRoute == null && _pendingNotificationRoute == null) {
        unawaited(
          ref.read(ledgerProvider.notifier).processSpooledSms().catchError((
            Object error,
          ) {
            debugPrint('Resume SMS spool processing failed: $error');
            return 0;
          }),
        );
        unawaited(
          ref
              .read(ledgerProvider.notifier)
              .processSpooledNotifications()
              .catchError((Object error) {
                debugPrint(
                  'Resume notification spool processing failed: $error',
                );
                return 0;
              }),
        );
      }
      if (!ref.read(authControllerProvider).isLocalOnly) {
        ref
            .read(cloudSyncControllerProvider.notifier)
            .checkAndTriggerSync(fromResume: true);
      }
      // Coming back to a backgrounded app on a new day counts as an open.
      final startup = ref.read(startupStateProvider);
      if (!startup.isPending &&
          startup.destination == StartupDestination.home) {
        _syncNativeWidgets();
        if (!ref.read(appLockProvider).locked) {
          ref.read(playStoreUpdateProvider.notifier).checkOnAppOpen();
          unawaited(_maybePromptBatteryOptimizationOnce());
        }
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      if (ref.read(appLockProvider).enabled) {
        rootScaffoldMessengerKey.currentState?.clearSnackBars();
      }
      ref.read(ledgerProvider.notifier).pauseSpoolPolling();
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        unawaited(
          ref.read(ledgerProvider.notifier).flushPendingWrites().catchError((
            Object error,
          ) {
            debugPrint('Pause ledger flush failed: $error');
          }),
        );
        PaintingBinding.instance.imageCache.clearLiveImages();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeControllerProvider);
    ref.listen(startupStateProvider, (prev, next) {
      _syncNativeWidgets();
      if (!next.isPending && next.destination == StartupDestination.home) {
        _tryPushPendingRoute();
        if (!ref.read(appLockProvider).locked) {
          ref.read(playStoreUpdateProvider.notifier).checkOnAppOpen();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_maybePromptBatteryOptimizationOnce());
          });
        }
      }
    });

    ref.listen(ledgerProvider, (prev, next) {
      // Skip rebuilding Android RemoteViews on purely cosmetic optics edits
      // while preserving immediate sync on privacyModeEnabled and data changes.
      if (prev != null &&
          identical(prev.accounts, next.accounts) &&
          identical(prev.transactions, next.transactions) &&
          identical(prev.categories, next.categories) &&
          identical(prev.captureCandidates, next.captureCandidates) &&
          identical(prev.exchangeRates, next.exchangeRates) &&
          prev.preferences.displayCurrency ==
              next.preferences.displayCurrency &&
          prev.preferences.baseCurrency == next.preferences.baseCurrency &&
          prev.preferences.locale == next.preferences.locale &&
          prev.preferences.privacyModeEnabled ==
              next.preferences.privacyModeEnabled &&
          prev.preferences.startDayOfMonth ==
              next.preferences.startDayOfMonth) {
        return;
      }
      _syncNativeWidgets();
    });

    ref.listen(appLockProvider, (prev, next) {
      if (prev?.enabled != next.enabled) _syncNativeWidgets();
      if (next.locked && !(prev?.locked ?? false)) {
        rootScaffoldMessengerKey.currentState?.clearSnackBars();
      }
      if ((prev?.locked ?? false) && !next.locked) {
        _tryPushPendingRoute();
        final startup = ref.read(startupStateProvider);
        if (!startup.isPending &&
            startup.destination == StartupDestination.home) {
          ref.read(playStoreUpdateProvider.notifier).checkOnAppOpen();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybePromptBatteryOptimizationOnce());
        });
      }
    });

    ref.listen(playStoreUpdateProvider, (prev, next) {
      if ((prev?.promptPending ?? false) && !next.promptPending) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybePromptBatteryOptimizationOnce());
        });
      }
    });

    final router = ref.watch(appRouterProvider);
    final glass = ref.watch(
      ledgerProvider.select(
        (state) => (
          blur: state.preferences.glassBlurLevel,
          progressiveBlur: state.preferences.glassProgressiveBlurStrength,
          fill: state.preferences.glassBackgroundOpacity,
          specular: state.preferences.glassSpecularOpacity,
          saturation: state.preferences.glassSpecularSaturation,
          refraction: state.preferences.glassRefractionLevel,
          interaction: state.preferences.glassInteractionStrength,
        ),
      ),
    );
    final blur = (glass.blur + glass.progressiveBlur * 8).clamp(0.0, 35.0);
    final fill = glass.fill.clamp(0.0, 0.85);
    final interaction = glass.interaction.clamp(0.0, 1.0);

    final scaledContrast = themeState.surfaceContrast * 0.30;
    final darkSurfaceGrey = Color.lerp(
      const Color(0xFF000000),
      const Color(0xFF383A44),
      scaledContrast,
    )!;
    final darkGlassAlpha =
        (fill * 0.75 * (0.45 + scaledContrast * 0.55).clamp(0.45, 1.5)).clamp(
          0.0,
          0.65,
        );
    final effectiveDarkGlassColor = darkSurfaceGrey.withValues(
      alpha: darkGlassAlpha,
    );

    final specular = glass.specular.clamp(0.0, 1.0);
    final refraction = glass.refraction.clamp(0.0, 2.0);
    final lightGlassColor = Colors.white.withValues(
      alpha: (fill * 0.85).clamp(0.0, 0.72),
    );

    return LiquidGlassWidgets.wrap(
      theme: GlassThemeData(
        light: GlassThemeVariant(
          settings: GlassThemeSettings(
            thickness: 8 + refraction * 6,
            blur: blur,
            glassColor: lightGlassColor,
            // Keep master visibility at 1.0: liquid_glass_widgets multiplies
            // child text/icon opacity by `visibility`, so binding specular rim
            // opacity here washed out all Light-mode glass cards (0.45 default).
            visibility: 1.0,
            saturation: 1.0,
            refractiveIndex: 1.0 + refraction * 0.15,
            lightIntensity: 0.04 + specular * 0.12,
            ambientStrength: 0.02,
            fresnelStrength: 0.04 + specular * 0.25,
            edgeAbsorption: 0.02 + specular * 0.08,
            chromaticAberration: 0.0,
          ),
          quality: GlassQuality.standard,
        ),
        dark: GlassThemeVariant(
          settings: GlassThemeSettings(
            thickness: 14 + refraction * 8,
            blur: blur,
            glassColor: effectiveDarkGlassColor,
            visibility: 1.0,
            saturation: glass.saturation.clamp(0.0, 2.0),
            refractiveIndex: 1.0 + refraction * 0.22,
            lightIntensity: 0.06 + specular * 0.14,
            ambientStrength: 0.06,
            fresnelStrength: 0.05 + specular * 0.45,
            edgeAbsorption: 0.14,
            chromaticAberration: 0.01,
          ),
          quality: GlassQuality.standard,
        ),
        interaction: GlassInteractionSettings(
          stretch: 0.55 * interaction,
          interactionScale: 1.0 + 0.14 * interaction,
          resistance: 0.06 - 0.035 * interaction,
        ),
      ),
      brightnessResolver: (context) {
        if (themeState.themeMode == ThemeMode.light) return Brightness.light;
        if (themeState.themeMode == ThemeMode.dark) return Brightness.dark;
        try {
          return MediaQuery.platformBrightnessOf(context);
        } catch (_) {
          return WidgetsBinding.instance.platformDispatcher.platformBrightness;
        }
      },
      child: DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) {
          final lightTheme = AppTheme.light(
            systemColorScheme: themeState.useSystemColor ? lightDynamic : null,
            customAccentColor: themeState.customAccentColor,
            colorIntensity: themeState.colorIntensity,
            useSystemColor: themeState.useSystemColor,
            surfaceContrast: themeState.surfaceContrast,
            outlineThickness: themeState.outlineThickness,
            outlineOpacity: themeState.outlineOpacity,
            islandOutlineThickness: themeState.islandOutlineThickness,
            islandOutlineOpacity: themeState.islandOutlineOpacity,
            fabOutlineThickness: themeState.fabOutlineThickness,
            fabOutlineOpacity: themeState.fabOutlineOpacity,
          );
          final darkTheme = AppTheme.amoled(
            systemColorScheme: themeState.useSystemColor ? darkDynamic : null,
            customAccentColor: themeState.customAccentColor,
            colorIntensity: themeState.colorIntensity,
            useSystemColor: themeState.useSystemColor,
            surfaceContrast: themeState.surfaceContrast,
            outlineThickness: themeState.outlineThickness,
            outlineOpacity: themeState.outlineOpacity,
            islandOutlineThickness: themeState.islandOutlineThickness,
            islandOutlineOpacity: themeState.islandOutlineOpacity,
            fabOutlineThickness: themeState.fabOutlineThickness,
            fabOutlineOpacity: themeState.fabOutlineOpacity,
          );
          final appearance = buildNativeWidgetAppearance(
            light: lightTheme,
            dark: darkTheme,
            themeMode: themeState.themeMode,
          );
          final signature = jsonEncode(appearance);
          if (_nativeAppearanceSignature != signature) {
            _nativeAppearance = appearance;
            _nativeAppearanceSignature = signature;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _syncNativeWidgets();
            });
          }
          return MaterialApp.router(
            title: '1Wallet',
            scaffoldMessengerKey: rootScaffoldMessengerKey,
            debugShowCheckedModeBanner: false,
            routerConfig: router,
            theme: lightTheme,
            darkTheme: darkTheme,
            themeMode: themeState.themeMode,
            builder: (context, child) {
              if (child == null) return const SizedBox.shrink();
              final isTest = WidgetsBinding.instance.runtimeType
                  .toString()
                  .contains('Test');
              final appLock = AppLockGate(
                child: PlayUpdatePromptHost(child: child),
              );
              final isDark =
                  themeState.themeMode == ThemeMode.dark ||
                  (themeState.themeMode == ThemeMode.system &&
                      (MediaQuery.maybePlatformBrightnessOf(context) ??
                              WidgetsBinding
                                  .instance
                                  .platformDispatcher
                                  .platformBrightness) ==
                          Brightness.dark);
              if (isTest) {
                return appLock;
              }
              final glassFinish = ref.watch(glassFinishProvider);
              return g1455.GlassHost(
                content: g1455.GlassContentDeclaration.undeclared,
                finish: glassFinish,
                appearance: isDark ? Brightness.dark : Brightness.light,
                backdrop: isDark
                    ? const Color(0xFF000000)
                    : const Color(0xFFF8FAFC),
                richBackdrop: false,
                child: appLock,
              );
            },
          );
        },
      ),
    );
  }
}
