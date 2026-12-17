import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';
import 'package:shared_debts/features/notifications/models/reminder_settings.dart';

import '../helpers/test_fakes.dart';

void main() {
  test('ReminderService uses 14-day default and avoids duplicates', () async {
    final fixedNow = DateTime(2026, 11, 27, 10, 0);
    final scheduler = FakeNotificationScheduler();
    final reminderService = ReminderService(
      scheduler: scheduler,
      now: () => fixedNow,
    );
    final groupService = GroupService();

    final group = await groupService.createGroup(
      name: 'Trip',
      kind: GroupKind.trip,
      creatorId: 'user_a',
    );
    final token = await groupService.createInvitation(
      groupId: group.id,
      creatorId: 'user_a',
    );
    await groupService.joinGroupWithToken(token, 'user_b');

    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100,
      creatorId: 'user_a',
    );

    final settings = await groupService.getReminderSettings('user_a');
    expect(settings.enabled, isTrue);
    expect(settings.intervalDays, 14);

    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);
    final entry = scheduler.scheduled.values.first;
    expect(entry.scheduledAt, fixedNow.add(const Duration(days: 14)));
    expect(entry.body, contains('100'));

    final countBefore = scheduler.scheduleCalls;
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduleCalls, countBefore);

    await reminderService.refreshAllGroups(
      userId: 'user_b',
      groupService: groupService,
    );
    expect(scheduler.scheduleCalls, countBefore);
  });

  test('ReminderService supports custom interval, off, and cancels when settled',
      () async {
    final fixedNow = DateTime(2026, 11, 27, 10, 0);
    final scheduler = FakeNotificationScheduler();
    final reminderService = ReminderService(
      scheduler: scheduler,
      now: () => fixedNow,
    );
    final groupService = GroupService();

    final group = await groupService.createGroup(
      name: 'Roommates',
      kind: GroupKind.shared,
      creatorId: 'user_a',
    );
    final token = await groupService.createInvitation(
      groupId: group.id,
      creatorId: 'user_a',
    );
    await groupService.joinGroupWithToken(token, 'user_b');

    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 200,
      creatorId: 'user_a',
    );

    await groupService.saveReminderSettings(
      userId: 'user_a',
      settings: const ReminderSettings(enabled: true, intervalDays: 5),
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);
    expect(
      scheduler.scheduled.values.first.scheduledAt,
      fixedNow.add(const Duration(days: 5)),
    );

    final payment = await groupService.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 200,
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);

    await groupService.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled, isEmpty);

    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 50,
      creatorId: 'user_a',
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);

    await groupService.saveReminderSettings(
      userId: 'user_a',
      settings: const ReminderSettings(enabled: false, intervalDays: 5),
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled, isEmpty);
  });

  test(
    'ReminderService uses each group\'s shared currency (LKR for legacy, updates on creator change)',
    () async {
      final fixedNow = DateTime(2026, 12, 15, 10, 0);
      final scheduler = FakeNotificationScheduler();
      final reminderService = ReminderService(
        scheduler: scheduler,
        now: () => fixedNow,
      );
      final groupService = GroupService();

      final legacy = Group.fromMap('g_legacy', {
        'name': 'Old Flat',
        'kind': 'shared',
        'creatorId': 'u_b',
        'memberIds': ['u_b', 'u_a'],
      });
      groupService.seedLegacyGroupForTest(legacy);
      await groupService.addDebt(
        groupId: legacy.id,
        debtorId: 'u_a',
        creditorId: 'u_b',
        amount: 500,
        creatorId: 'u_a',
      );

      await groupService.setDefaultCurrency(userId: 'u_a', currency: 'USD');
      final trip = await groupService.createGroup(
        name: 'NYC Trip',
        kind: GroupKind.trip,
        creatorId: 'u_a',
      );
      final tok = await groupService.createInvitation(
        groupId: trip.id,
        creatorId: 'u_a',
      );
      await groupService.joinGroupWithToken(tok, 'u_b');
      await groupService.addDebt(
        groupId: trip.id,
        debtorId: 'u_a',
        creditorId: 'u_b',
        amount: 120,
        creatorId: 'u_a',
      );

      await reminderService.refreshAllGroups(
        userId: 'u_a',
        groupService: groupService,
      );

      final legacyNotifId = ReminderService.notificationIdForGroup(legacy.id);
      final tripNotifId = ReminderService.notificationIdForGroup(trip.id);
      expect(scheduler.scheduled[legacyNotifId]!.body, contains('LKR 500'));
      expect(scheduler.scheduled[tripNotifId]!.body, contains('USD 120'));

      await groupService.setGroupCurrency(
        groupId: trip.id,
        userId: 'u_a',
        currency: 'GBP',
      );
      await reminderService.refreshAllGroups(
        userId: 'u_a',
        groupService: groupService,
      );
      expect(scheduler.scheduled[legacyNotifId]!.body, contains('LKR 500'));
      expect(scheduler.scheduled[tripNotifId]!.body, contains('GBP 120'));
    },
  );
}
