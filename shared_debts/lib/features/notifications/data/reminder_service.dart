import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../../core/utils/currencies.dart';
import '../../../shared/utils/formatters.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../groups/data/group_service.dart';
import '../../groups/models/group.dart';
import '../../payments/models/payment.dart';
import '../models/reminder_settings.dart';

/// Abstraction over local notifications to allow clean unit and widget testing.
abstract class NotificationScheduler {
  Future<void> initialize();
  Future<bool> requestPermission();
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  });
  Future<void> cancelReminder(int id);
  Future<void> cancelAll();
}

/// Production implementation backed by [FlutterLocalNotificationsPlugin].
class FlutterNotificationScheduler implements NotificationScheduler {
  FlutterNotificationScheduler({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _timeZonesInitialized = false;

  void _ensureTimeZonesInitialized() {
    if (_timeZonesInitialized) return;
    tz_data.initializeTimeZones();
    _timeZonesInitialized = true;
  }

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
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

    await _plugin.initialize(initSettings);
    _initialized = true;
  }

  @override
  Future<bool> requestPermission() async {
    await initialize();
    if (kIsWeb) return false;

    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestNotificationsPermission();
      return granted ?? true;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final granted = await ios?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      return granted ?? false;
    }

    return true;
  }

  @override
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {
    await initialize();
    if (kIsWeb) return;
    _ensureTimeZonesInitialized();

    const androidDetails = AndroidNotificationDetails(
      'payment_reminders',
      'Payment Reminders',
      channelDescription:
          'Personal reminders for your remaining unpaid group balances',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    const details = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(),
    );

    await _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(scheduledAt, tz.local),
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancelReminder(int id) async {
    await initialize();
    if (kIsWeb) return;
    await _plugin.cancel(id);
  }

  @override
  Future<void> cancelAll() async {
    await initialize();
    if (kIsWeb) return;
    await _plugin.cancelAll();
  }
}

class _ScheduledSignature {
  const _ScheduledSignature({
    required this.owedAmount,
    required this.intervalDays,
    this.currency,
  });

  final double owedAmount;
  final int intervalDays;
  final String? currency;

  @override
  bool operator ==(Object other) =>
      other is _ScheduledSignature &&
      (other.owedAmount - owedAmount).abs() < 0.005 &&
      other.intervalDays == intervalDays &&
      other.currency == currency;

  @override
  int get hashCode =>
      Object.hash(owedAmount.toStringAsFixed(2), intervalDays, currency);
}

/// Manages personal payment reminders for the signed-in member.
class ReminderService {
  ReminderService({
    NotificationScheduler? scheduler,
    DateTime Function()? now,
  })  : _scheduler = scheduler ?? FlutterNotificationScheduler(),
        _now = now ?? DateTime.now;

  final NotificationScheduler _scheduler;
  final DateTime Function() _now;
  final Map<String, _ScheduledSignature> _scheduledSignatures = {};

  bool _permissionCheckedThisSession = false;
  bool _hasPermission = true;

  bool get hasPermission => _hasPermission;

  static int notificationIdForGroup(String groupId) {
    return groupId.hashCode & 0x7FFFFFFF;
  }

  Future<bool> requestPermission() async {
    try {
      _hasPermission = await _scheduler.requestPermission();
      _permissionCheckedThisSession = true;
      return _hasPermission;
    } catch (e) {
      debugPrint('ReminderService: Permission request error: $e');
      return false;
    }
  }

  /// Refreshes the reminder for a single [group] for [userId].
  ///
  /// - Cancels the reminder if reminders are turned off or [userId] has no
  ///   remaining unpaid balance (settled or only owed money).
  /// - Avoids duplicate scheduling when the outstanding balance and interval
  ///   have not changed.
  Future<bool> refreshForGroup({
    required Group group,
    required String userId,
    required List<Debt> debts,
    required List<Payment> payments,
    List<TripExpense> expenses = const [],
    required ReminderSettings settings,
    String? currency,
    bool requestPermissionIfNeeded = false,
    Map<String, double>? precomputedBalances,
  }) async {
    if (userId.trim().isEmpty || userId == 'guest_user') {
      return true;
    }

    final notifId = notificationIdForGroup(group.id);
    final balances = precomputedBalances ??
        Debt.calculateBalances(
          group.memberIds,
          debts,
          payments: payments,
          expenses: expenses,
        );
    final balance = balances[userId] ?? 0.0;
    final owedAmount = balance < -0.005 ? -balance : 0.0;

    if (!settings.enabled || owedAmount <= 0.005) {
      _scheduledSignatures.remove(group.id);
      try {
        await _scheduler.cancelReminder(notifId);
      } catch (e) {
        debugPrint('ReminderService: Error cancelling reminder: $e');
      }
      return true;
    }

    final resolvedCurrency =
        normalizeCurrencyCode(currency) ?? group.effectiveCurrency;
    final signature = _ScheduledSignature(
      owedAmount: owedAmount,
      intervalDays: settings.intervalDays,
      currency: resolvedCurrency,
    );

    if (_scheduledSignatures[group.id] == signature) {
      return _hasPermission;
    }

    if (requestPermissionIfNeeded && !_permissionCheckedThisSession) {
      final granted = await requestPermission();
      if (!granted) {
        return false;
      }
    }

    final scheduledAt = _now().add(Duration(days: settings.intervalDays));
    try {
      await _scheduler.cancelReminder(notifId);
      await _scheduler.scheduleReminder(
        id: notifId,
        title: 'Payment reminder: ${group.name}',
        body:
            'You have a remaining unpaid balance of ${formatAmount(owedAmount, currency: resolvedCurrency)}.',
        scheduledAt: scheduledAt,
      );
      _scheduledSignatures[group.id] = signature;
    } catch (e) {
      debugPrint('ReminderService: Error scheduling reminder: $e');
    }

    return _hasPermission;
  }

  /// Refreshes all group reminders for [userId] using their saved settings.
  Future<bool> refreshAllGroups({
    required String userId,
    required GroupService groupService,
    bool requestPermissionIfNeeded = false,
  }) async {
    if (userId.trim().isEmpty || userId == 'guest_user') {
      return true;
    }

    try {
      final settings = await groupService.getReminderSettings(userId);
      if (!settings.enabled) {
        _scheduledSignatures.clear();
        await _scheduler.cancelAll();
        return true;
      }

      final groups = await groupService.fetchGroupsOnce(userId);
      var permissionOk = true;
      const batchSize = 4;
      for (int i = 0; i < groups.length; i += batchSize) {
        final end =
            (i + batchSize < groups.length) ? i + batchSize : groups.length;
        final batch = groups.sublist(i, end);
        final fetchedBatch = await Future.wait([
          for (final group in batch)
            () async {
              final debtsFuture = groupService.fetchDebtsOnce(group.id);
              final paymentsFuture = groupService.fetchPaymentsOnce(group.id);
              final expensesFuture = group.kind == GroupKind.trip
                  ? groupService.fetchExpensesOnce(group.id)
                  : Future.value(const <TripExpense>[]);
              final debts = await debtsFuture;
              final payments = await paymentsFuture;
              final expenses = await expensesFuture;
              return (
                group: group,
                debts: debts,
                payments: payments,
                expenses: expenses,
              );
            }(),
        ]);

        for (final item in fetchedBatch) {
          final ok = await refreshForGroup(
            group: item.group,
            userId: userId,
            debts: item.debts,
            payments: item.payments,
            expenses: item.expenses,
            settings: settings,
            currency: item.group.effectiveCurrency,
            requestPermissionIfNeeded: requestPermissionIfNeeded,
          );
          if (!ok) permissionOk = false;
        }
      }
      return permissionOk;
    } catch (e) {
      debugPrint('ReminderService: Error refreshing all groups: $e');
      return _hasPermission;
    }
  }

  Future<void> cancelForGroup(String groupId) async {
    if (groupId.trim().isEmpty) return;
    _scheduledSignatures.remove(groupId);
    try {
      await _scheduler.cancelReminder(notificationIdForGroup(groupId));
    } catch (e) {
      debugPrint('ReminderService: Error cancelling reminder for deleted group: $e');
    }
  }

  Future<void> clearOnSignOut() async {
    _scheduledSignatures.clear();
    _permissionCheckedThisSession = false;
    try {
      await _scheduler.cancelAll();
    } catch (e) {
      debugPrint('ReminderService: Error clearing reminders on sign-out: $e');
    }
  }
}
