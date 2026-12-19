import 'dart:async';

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

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  FlutterNativeSplash.preserve(widgetsBinding: binding);
  final glassWarmup = LiquidGlassWidgets.initialize();
  final g1455Warmup = g1455.GlassHost.precache();
  final sharedPreferencesWarmup = SharedPreferences.getInstance();
  final dateFormattingWarmup = initializeDateFormatting();
  unawaited(NotificationService.initialize());
  await FirebaseEnv.load();
  FirebaseEnv.assertProductionReady();
  final firebaseOptions = FirebaseEnv.firebaseOptions;
  if (firebaseOptions != null) {
    try {
      await Firebase.initializeApp(options: firebaseOptions);
    } catch (_) {
      // Default Firebase app already initialized natively or in previous session.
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
