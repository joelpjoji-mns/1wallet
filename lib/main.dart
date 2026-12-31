import 'dart:async';
import 'dart:ui';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;
import 'package:intl/date_symbol_data_local.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app/one_wallet_app.dart';
import 'src/config/firebase_env.dart';
import 'src/services/notification_service.dart';
import 'src/theme/theme_controller.dart';

Future<void> _safeWarmup(String label, Future<void> Function() task) async {
  try {
    await task();
  } catch (error, stack) {
    debugPrint('Startup warmup failed ($label): $error');
    debugPrintStack(stackTrace: stack);
  }
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError: ${details.exceptionAsString()}');
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    debugPrint('Uncaught platform error: $error');
    debugPrintStack(stackTrace: stack);
    return true;
  };
  // Bound decoded image memory so One UI / Android is less likely to evict the app.
  PaintingBinding.instance.imageCache
    ..maximumSize = 100
    ..maximumSizeBytes = 64 << 20;

  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  FlutterNativeSplash.preserve(widgetsBinding: binding);
  final glassWarmup = _safeWarmup(
    'liquid_glass',
    LiquidGlassWidgets.initialize,
  );
  final g1455Warmup = _safeWarmup('g1455', g1455.GlassHost.precache);
  final sharedPreferencesWarmup = SharedPreferences.getInstance();
  final dateFormattingWarmup = _safeWarmup(
    'intl',
    () => initializeDateFormatting(),
  );
  unawaited(_safeWarmup('notifications', NotificationService.initialize));
  await FirebaseEnv.load();
  FirebaseEnv.assertProductionReady();
  final firebaseOptions = FirebaseEnv.firebaseOptions;
  if (firebaseOptions != null) {
    try {
      await Firebase.initializeApp(options: firebaseOptions);
    } on FirebaseException catch (error) {
      // The default app may already be initialized natively or by a previous
      // engine; any other Firebase failure must be visible.
      if (error.code != 'duplicate-app') {
        debugPrint('Firebase initialization failed: ${error.code}');
      }
    } catch (error) {
      debugPrint('Firebase initialization failed: $error');
    }
    if (FirebaseEnv.useFirebaseEmulator) {
      await FirebaseAuth.instance.useAuthEmulator(
        FirebaseEnv.firebaseEmulatorHost,
        FirebaseEnv.firebaseAuthEmulatorPort,
      );
      FirebaseFirestore.instance.useFirestoreEmulator(
        FirebaseEnv.firebaseEmulatorHost,
        FirebaseEnv.firebaseFirestoreEmulatorPort,
      );
    }
  }
  final prefs = await sharedPreferencesWarmup;
  final firebaseApiKey = FirebaseEnv.firebaseOptions?.apiKey;
  final firebaseProjectId = FirebaseEnv.firebaseOptions?.projectId;
  if (firebaseApiKey != null) {
    unawaited(prefs.setString('firebase_api_key', firebaseApiKey));
  }
  if (firebaseProjectId != null) {
    unawaited(prefs.setString('firebase_project_id', firebaseProjectId));
  }
  await Future.wait([dateFormattingWarmup, glassWarmup, g1455Warmup]);
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const OneWalletApp(),
    ),
  );
  FlutterNativeSplash.remove();
}
