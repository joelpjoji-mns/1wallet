import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/ledger_models.dart';
import '../design/tokens.dart';
import '../ledger/ledger_selectors.dart';

import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;
  static const androidSmallIcon = 'ic_notification';
  static const androidLargeIcon = 'ic_notification_large';

  /// Hook other layers (e.g. the app's router/navigator setup) can assign to
  /// receive the `route` payload carried by a tapped notification. This file
  /// intentionally does not depend on the app's navigator/router directly —
  /// wire navigation up wherever a navigator/router is available, e.g.:
  ///
  /// ```dart
  /// NotificationService.onNotificationTapped = (route) {
  ///   rootNavigatorKey.currentState?.context.push(route);
  /// };
  /// ```
  static void Function(String route)? onNotificationTapped;

  /// If a notification is tapped before [onNotificationTapped] has been
  /// wired up (e.g. a cold app launch), the route is stashed here so callers
  /// can consume it once the router/navigator becomes available.
  static String? pendingNotificationRoute;

  static void _handleNotificationTap(String? route) {
    if (route == null || route.trim().isEmpty) return;
    final callback = onNotificationTapped;
    if (callback != null) {
      callback(route);
    } else {
      pendingNotificationRoute = route;
    }
  }

  static Future<void> initialize() async {
    if (kIsWeb || _initialized) return;

    const androidSettings = AndroidInitializationSettings(androidSmallIcon);
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );

    await _notificationsPlugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        _handleNotificationTap(response.payload);
      },
    );

    final launchDetails = await _notificationsPlugin
        .getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      final payload = launchDetails?.notificationResponse?.payload;
      if (payload != null && payload.trim().isNotEmpty) {
        _handleNotificationTap(payload);
      }
    }

    tz.initializeTimeZones();
    try {
      final TimezoneInfo timeZoneInfo =
          await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timeZoneInfo.identifier));
    } catch (error) {
      debugPrint('Local time zone unavailable, using UTC: $error');
    }

    _initialized = true;
  }

  static void checkPendingNotificationLaunch(
    void Function(String route) onRoute,
  ) {
    final route = pendingNotificationRoute;
    if (route != null) {
      pendingNotificationRoute = null;
      onRoute(route);
    }
  }

  static Future<void> requestPermissions() async {
    if (kIsWeb) return;
    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();

    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);

    await _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, badge: true, sound: true);
  }

  static Future<void> showUpdateNotification(String version) async {
    if (kIsWeb) return;
    await initialize();
    await requestPermissions();

    final androidDetails = AndroidNotificationDetails(
      'app_updates',
      'App Updates',
      channelDescription: 'Notifications for new app versions',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.private,
      icon: androidSmallIcon,
      largeIcon: const DrawableResourceAndroidBitmap(androidLargeIcon),
      color: await _notificationAccentColor(),
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    await _notificationsPlugin.show(
      id: 0,
      title: 'Update Available',
      body: 'Version $version is ready to install',
      notificationDetails: notificationDetails,
      payload: '/settings',
    );
  }

  static Future<void> cancelAll() async {
    if (!_initialized) return;
    try {
      await _notificationsPlugin.cancelAll().timeout(
        const Duration(milliseconds: 500),
      );
    } catch (error) {
      debugPrint('Failed to cancel notifications: ${error.runtimeType}');
    }
  }

  /// Reschedules payment reminders. Amounts and labels are left out when
  /// privacy mode or app lock is on, so a locked wallet never shows them in
  /// a heads-up or shade notification.
  static Future<void> syncScheduledNotifications(
    LedgerState state, {
    required bool appLockEnabled,
  }) async {
    if (kIsWeb || !_initialized) return;

    // Clear only previously scheduled payment reminders (ID >= 1000) so active
    // update notifications (ID 0) are preserved.
    final pending = await _notificationsPlugin.pendingNotificationRequests();
    for (final request in pending) {
      if (request.id >= 1000) {
        await _notificationsPlugin.cancel(id: request.id);
      }
    }

    // Respect the "Device notifications" master toggle and the "Scheduled"
    // channel toggle — both gate this entirely native/OS-level reminder
    // flow. The in-app inbox (buildNotificationInbox) is unaffected.
    if (!state.preferences.deviceNotificationsEnabled ||
        !state.preferences.channelScheduledEnabled) {
      return;
    }

    final scheduled = scheduledTransactions(state)
        .where((t) => t.status != 'paused')
        .toList();
    if (scheduled.isEmpty) return;

    await requestPermissions();
    final accentColor = await _notificationAccentColor();

    int idCounter = 1000;
    final now = DateTime.now();
    final hideDetails = state.preferences.privacyModeEnabled || appLockEnabled;

    for (final transaction in scheduled) {
      final targetDate = transaction.occurredAt;
      final today = DateTime(now.year, now.month, now.day);
      final targetDay = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
      );
      final daysUntil = targetDay.difference(today).inDays;
      final encodedRoute = '/recurring/${Uri.encodeComponent(transaction.id)}';
      final label = hideDetails
          ? 'Scheduled payment'
          : (transaction.notes ?? transactionTypeLabel(transaction.type));

      // Calculate 10 AM on the day
      var dayOf = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        10,
      );
      // Construct the day-before date fresh from its own year/month/day
      // components (instead of `dayOf.subtract(Duration(days: 1))`) so DST
      // transitions don't shift the wall-clock hour away from 10:00.
      final dayBeforeDate = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day - 1,
      );
      var dayBefore = DateTime(
        dayBeforeDate.year,
        dayBeforeDate.month,
        dayBeforeDate.day,
        10,
      );

      if (dayBefore.isAfter(now)) {
        await _scheduleTimezoned(
          id: idCounter++,
          title: 'Upcoming: $label',
          body: _dueBody(
            state: state,
            amount: transaction.amount,
            when: 'tomorrow',
            hideDetails: hideDetails,
          ),
          scheduledDate: dayBefore,
          route: encodedRoute,
          accentColor: accentColor,
        );
      } else if (daysUntil == 1) {
        await _scheduleTimezoned(
          id: idCounter++,
          title: 'Upcoming: $label',
          body: _dueBody(
            state: state,
            amount: transaction.amount,
            when: 'tomorrow',
            hideDetails: hideDetails,
          ),
          scheduledDate: now.add(const Duration(seconds: 5)),
          route: encodedRoute,
          accentColor: accentColor,
        );
      }

      if (dayOf.isAfter(now)) {
        await _scheduleTimezoned(
          id: idCounter++,
          title: 'Due Today: $label',
          body: _dueBody(
            state: state,
            amount: transaction.amount,
            when: 'today',
            hideDetails: hideDetails,
          ),
          scheduledDate: dayOf,
          route: encodedRoute,
          accentColor: accentColor,
        );
      } else if (daysUntil == 0) {
        await _scheduleTimezoned(
          id: idCounter++,
          title: 'Due Today: $label',
          body: _dueBody(
            state: state,
            amount: transaction.amount,
            when: 'today',
            hideDetails: hideDetails,
          ),
          scheduledDate: now.add(const Duration(seconds: 5)),
          route: encodedRoute,
          accentColor: accentColor,
        );
      }
    }
  }

  /// Builds a scheduled-payment reminder body. When details are hidden
  /// the exact amount is omitted in favor of a generic message.
  static String _dueBody({
    required LedgerState state,
    required Money amount,
    required String when,
    required bool hideDetails,
  }) {
    if (hideDetails) {
      return 'A scheduled payment is due $when.';
    }
    return '${formatMoney(amount, state.preferences.locale)} is due $when.';
  }

  static Future<void> _scheduleTimezoned({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
    required String route,
    Color? accentColor,
  }) async {
    final resolvedAccent = accentColor ?? await _notificationAccentColor();

    final androidDetails = AndroidNotificationDetails(
      'scheduled_alerts',
      'Scheduled Alerts',
      channelDescription: 'Notifications for upcoming payments',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.private,
      icon: androidSmallIcon,
      largeIcon: const DrawableResourceAndroidBitmap(androidLargeIcon),
      color: resolvedAccent,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );
    final notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
      macOS: darwinDetails,
    );

    final tzDate = tz.TZDateTime.from(scheduledDate, tz.local);

    await _notificationsPlugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tzDate,
      notificationDetails: notificationDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: route,
    );
  }

  static Future<Color> _notificationAccentColor() async {
    final preferences = await SharedPreferences.getInstance();
    final accent = preferences.getString(
      'one_wallet_flutter.accent.preference.v1',
    );
    if (accent != null && accent.length == 7 && accent.startsWith('#')) {
      final intValue = int.tryParse(accent.substring(1), radix: 16);
      if (intValue != null) return Color(intValue | 0xFF000000);
    }
    return AppColors.primary;
  }
}
