import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/models/group_activity.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/notifications/models/reminder_settings.dart';

void main() {
  test(
    'GroupService stores creator as first member and saves fields',
    () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Office Lunch',
        kind: GroupKind.shared,
        creatorId: 'test_creator_123',
      );

      expect(group.name, 'Office Lunch');
      expect(group.kind, GroupKind.shared);
      expect(group.creatorId, 'test_creator_123');
      expect(group.memberIds, ['test_creator_123']);
      expect(group.memberCount, 1);
      expect(group.createdAt, isNotNull);

      final streamFuture = service.streamGroups('test_creator_123').first;
      final groups = await streamFuture;
      expect(groups.length, 1);
      expect(groups.first.id, group.id);
    },
  );

  test('Valid invitation creation and reusable 24h joining flow', () async {
    var currentTime = DateTime.utc(2026, 12, 18, 10, 0);
    final service = GroupService(now: () => currentTime);
    final group = await service.createGroup(
      name: 'Road Trip',
      kind: GroupKind.trip,
      creatorId: 'user_1',
      creatorName: 'Alice',
    );

    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(token, isNotEmpty);
    expect(token.length, 12);

    await service.joinGroupWithToken(token, 'user_2', userName: 'Bob');

    final user2Groups = await service.streamGroups('user_2').first;
    expect(user2Groups.length, 1);
    expect(user2Groups.first.name, 'Road Trip');
    expect(user2Groups.first.memberCount, 2);
    expect(user2Groups.first.memberIds, containsAll(['user_1', 'user_2']));

    // Token remains reusable during its 24-hour window.
    currentTime = currentTime.add(const Duration(hours: 23, minutes: 59));
    await service.joinGroupWithToken(token, 'user_3', userName: 'Carol');

    final updatedGroup = service.getInitialGroup(group.id)!;
    expect(updatedGroup.memberCount, 3);
    expect(updatedGroup.memberIds, containsAll(['user_1', 'user_2', 'user_3']));

    final activities =
        await service.fetchActivitiesOnce(group.id, userId: 'user_1');
    final joins = activities
        .where((a) => a.type == GroupActivityType.memberJoined)
        .toList();
    expect(joins.length, 2);
    expect(joins.map((a) => a.actorId), containsAll(['user_2', 'user_3']));

    // After 24 hours the same token is rejected with an expiry message.
    currentTime = currentTime.add(const Duration(minutes: 2));
    await expectLater(
      () => service.joinGroupWithToken(token, 'user_4', userName: 'Dave'),
      throwsA(
        predicate((e) => e.toString().toLowerCase().contains('expired')),
      ),
    );

    // A group member can create a fresh token after expiry.
    final freshToken = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    await service.joinGroupWithToken(freshToken, 'user_4', userName: 'Dave');
    expect(service.getInitialGroup(group.id)!.memberCount, 4);

    // Tokens missing an expiry timestamp are rejected.
    service.seedInvitationForTest(
      token: 'LEGACY_NO_EXP',
      groupId: group.id,
      creatorId: 'user_1',
      createdAt: currentTime,
      expiresAt: null,
    );
    await expectLater(
      () => service.joinGroupWithToken('LEGACY_NO_EXP', 'user_5'),
      throwsA(
        predicate((e) => e.toString().toLowerCase().contains('expiry')),
      ),
    );
  });

  test('Joining with an invalid token fails', () async {
    final service = GroupService();
    expect(
      () => service.joinGroupWithToken('NON_EXISTENT_TOKEN_123', 'user_2'),
      throwsA(predicate((e) => e.toString().contains('Invalid invitation'))),
    );
  });

  test('Unauthorized invitation attempts are rejected', () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Secret Project',
      kind: GroupKind.shared,
      creatorId: 'user_1',
    );

    expect(
      () => service.createInvitation(
        groupId: group.id,
        creatorId: 'user_intruder',
      ),
      throwsA(predicate((e) => e.toString().contains('not a member'))),
    );

    final validToken = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(
      () => service.joinGroupWithToken(validToken, ''),
      throwsA(predicate((e) => e.toString().contains('User must be signed in'))),
    );

    expect(
      () => service.joinGroupWithToken(validToken, 'user_1'),
      throwsA(predicate((e) => e.toString().contains('already a member'))),
    );

    final token2 = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(
      () => service.revokeInvitation(token: token2, userId: 'unrelated_user'),
      throwsA(predicate((e) => e.toString().contains('Unauthorized'))),
    );

    await service.revokeInvitation(token: token2, userId: 'user_1');
    expect(
      () => service.joinGroupWithToken(token2, 'new_user'),
      throwsA(predicate((e) => e.toString().contains('Invalid invitation'))),
    );
  });

  test('GroupService addDebt and streamDebts with validation', () async {
    final service = GroupService();

    expect(
      () => service.addDebt(
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 0,
        creatorId: 'A',
      ),
      throwsA(predicate((e) => e.toString().contains('positive'))),
    );

    expect(
      () => service.addDebt(
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'A',
        amount: 50,
        creatorId: 'A',
      ),
      throwsA(predicate((e) => e.toString().contains('different'))),
    );

    final debt = await service.addDebt(
      groupId: 'g1',
      debtorId: 'A',
      creditorId: 'B',
      amount: 75.0,
      note: 'Groceries',
      creatorId: 'A',
    );

    expect(debt.id, isNotEmpty);
    expect(debt.amount, 75.0);
    expect(debt.note, 'Groceries');
    expect(debt.status, 'open');

    final debts = await service.streamDebts('g1').first;
    expect(debts.length, 1);
    expect(debts.first.id, debt.id);
  });

  test('Pending payment does not change balances; only recipient can confirm',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Trip',
      kind: GroupKind.trip,
      creatorId: 'user_a',
    );
    final token =
        await service.createInvitation(groupId: group.id, creatorId: 'user_a');
    await service.joinGroupWithToken(token, 'user_b');

    final debt = await service.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100.0,
      creatorId: 'user_a',
    );

    final payment = await service.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 100.0,
    );

    var payments = service.getInitialPayments(group.id)!;
    var balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], -100.0);
    expect(balances['user_b'], 100.0);

    await expectLater(
      () => service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_a',
      ),
      throwsException,
    );

    await expectLater(
      () => service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_c',
      ),
      throwsException,
    );

    await expectLater(
      () => service.cancelPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_b',
      ),
      throwsException,
    );

    await service.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );

    payments = service.getInitialPayments(group.id)!;
    balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], 0.0);
    expect(balances['user_b'], 0.0);
    expect(Debt.calculateSuggestedPayments(balances), isEmpty);
  });

  test('Partial payment leaves remaining amount open', () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'House',
      kind: GroupKind.shared,
      creatorId: 'user_a',
    );
    final token =
        await service.createInvitation(groupId: group.id, creatorId: 'user_a');
    await service.joinGroupWithToken(token, 'user_b');

    final debt = await service.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100.0,
      creatorId: 'user_a',
    );

    final payment = await service.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 40.0,
    );
    await service.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );

    final payments = service.getInitialPayments(group.id)!;
    final balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], -60.0);
    expect(balances['user_b'], 60.0);

    final remaining = Debt.calculateRemainingDebtAmounts([debt], payments);
    expect(remaining[debt.id], 60.0);

    final suggestions = Debt.calculateSuggestedPayments(balances);
    expect(suggestions.length, 1);
    expect(suggestions.first.amount, 60.0);
  });

  test('TripExpense with subset of members updates only selected balances',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Mountain Trip',
      kind: GroupKind.trip,
      creatorId: 'A',
    );
    final t1 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t1, 'B');
    final t2 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t2, 'C');

    await service.addExpense(
      groupId: group.id,
      title: 'Fuel',
      amount: 100,
      paidById: 'A',
      participantIds: ['A', 'B'],
      creatorId: 'A',
    );

    final expenses = service.getInitialExpenses(group.id)!;
    final balances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: expenses,
    );
    expect(balances['A'], 50.0);
    expect(balances['B'], -50.0);
    expect(balances['C'], 0.0);

    final suggestions = Debt.calculateSuggestedPayments(balances);
    expect(suggestions.length, 1);
    expect(suggestions.first.payerId, 'B');
    expect(suggestions.first.recipientId, 'A');
    expect(suggestions.first.amount, 50.0);
  });

  test('GroupService.addDebts creates split debts atomically with activities',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Friends',
      kind: GroupKind.shared,
      creatorId: 'alice',
      creatorName: 'Alice',
      currency: 'LKR',
    );
    for (final entry in const [
      ('bob', 'Bob'),
      ('carol', 'Carol'),
      ('dave', 'Dave'),
    ]) {
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(token, entry.$1, userName: entry.$2);
    }

    await expectLater(
      () => service.addDebts(
        groupId: group.id,
        creditorId: 'alice',
        debtorIds: const ['bob', 'outsider'],
        totalAmount: 200,
        currency: 'LKR',
        note: 'Should fail',
        creatorId: 'alice',
      ),
      throwsException,
    );
    expect(service.getInitialDebts(group.id), isEmpty);

    await expectLater(
      () => service.addDebts(
        groupId: group.id,
        creditorId: 'alice',
        debtorIds: const ['bob', 'alice'],
        totalAmount: 200,
        currency: 'LKR',
        creatorId: 'alice',
      ),
      throwsException,
    );
    expect(service.getInitialDebts(group.id), isEmpty);

    final created = await service.addDebts(
      groupId: group.id,
      creditorId: 'alice',
      debtorIds: const ['bob', 'carol', 'dave'],
      totalAmount: 100,
      currency: 'LKR',
      note: 'Dinner',
      creatorId: 'alice',
    );
    expect(created.length, 3);
    expect(created.map((d) => d.amount).toList(), [33.34, 33.33, 33.33]);
    expect(created.every((d) => d.creditorId == 'alice'), isTrue);
    expect(created.every((d) => d.note == 'Dinner'), isTrue);

    final storedDebts = service.getInitialDebts(group.id)!;
    expect(storedDebts.length, 3);
    final activities =
        service.getInitialActivities(group.id, userId: 'alice')!;
    final debtActivities = activities
        .where((a) => a.type == GroupActivityType.debtAdded)
        .toList();
    expect(debtActivities.length, 3);
  });

  group('GroupService activity recording & access control', () {
    test('records all 6 supported activity types alongside valid actions',
        () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.trip,
        creatorId: 'uid_nimsara_999',
        creatorName: 'Nimsara',
      );

      expect(
        await service.fetchActivitiesOnce(group.id, userId: 'uid_nimsara_999'),
        isEmpty,
      );

      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'uid_nimsara_999',
      );
      await service.joinGroupWithToken(
        token,
        'uid_kasun_888',
        userName: 'Kasun',
      );

      await service.addDebt(
        groupId: group.id,
        debtorId: 'uid_kasun_888',
        creditorId: 'uid_nimsara_999',
        amount: 120,
        note: 'Train tickets',
        creatorId: 'uid_nimsara_999',
      );

      await service.addExpense(
        groupId: group.id,
        title: 'Cabins',
        amount: 300,
        paidById: 'uid_nimsara_999',
        participantIds: const ['uid_nimsara_999', 'uid_kasun_888'],
        creatorId: 'uid_nimsara_999',
      );

      final p1 = await service.requestPayment(
        groupId: group.id,
        payerId: 'uid_kasun_888',
        recipientId: 'uid_nimsara_999',
        amount: 100,
      );
      await service.confirmPayment(
        groupId: group.id,
        paymentId: p1.id,
        userId: 'uid_nimsara_999',
      );

      final p2 = await service.requestPayment(
        groupId: group.id,
        payerId: 'uid_kasun_888',
        recipientId: 'uid_nimsara_999',
        amount: 50,
      );
      await service.cancelPayment(
        groupId: group.id,
        paymentId: p2.id,
        userId: 'uid_kasun_888',
      );

      final activities = await service.fetchActivitiesOnce(
        group.id,
        userId: 'uid_nimsara_999',
      );

      expect(activities.length, 7);
      final types = activities.map((a) => a.type).toSet();
      expect(
        types,
        containsAll(const [
          GroupActivityType.memberJoined,
          GroupActivityType.debtAdded,
          GroupActivityType.expenseAdded,
          GroupActivityType.paymentRequested,
          GroupActivityType.paymentConfirmed,
          GroupActivityType.paymentCancelled,
        ]),
      );
    });

    test('failed or unauthorized actions do not create activity records',
        () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'House Bills',
        kind: GroupKind.shared,
        creatorId: 'user_a',
        creatorName: 'Alice',
      );
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'user_a',
      );
      await service.joinGroupWithToken(token, 'user_b', userName: 'Bob');

      final initialCount =
          (await service.fetchActivitiesOnce(group.id, userId: 'user_a')).length;
      expect(initialCount, 1);

      await expectLater(
        () => service.addDebt(
          groupId: group.id,
          debtorId: 'user_a',
          creditorId: 'user_b',
          amount: -10,
          creatorId: 'user_a',
        ),
        throwsException,
      );

      await expectLater(
        () => service.addDebt(
          groupId: group.id,
          debtorId: 'user_a',
          creditorId: 'user_b',
          amount: 20,
          creatorId: 'intruder_uid',
        ),
        throwsException,
      );

      await expectLater(
        () => service.addExpense(
          groupId: group.id,
          title: 'Hotel',
          amount: 100,
          paidById: 'user_a',
          participantIds: const ['user_a', 'user_b'],
          creatorId: 'user_a',
        ),
        throwsException,
      );

      await expectLater(
        () => service.joinGroupWithToken('INVALID_TOKEN', 'user_c'),
        throwsException,
      );

      final payment = await service.requestPayment(
        groupId: group.id,
        payerId: 'user_a',
        recipientId: 'user_b',
        amount: 50,
      );
      expect(
        (await service.fetchActivitiesOnce(group.id, userId: 'user_a')).length,
        2,
      );

      await expectLater(
        () => service.confirmPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'user_a',
        ),
        throwsException,
      );

      await expectLater(
        () => service.cancelPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'user_b',
        ),
        throwsException,
      );

      expect(
        (await service.fetchActivitiesOnce(group.id, userId: 'user_a')).length,
        2,
      );
    });

    test('non-members cannot read group activity history', () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Private Group',
        kind: GroupKind.shared,
        creatorId: 'member_1',
      );

      await expectLater(
        () => service.fetchActivitiesOnce(group.id, userId: 'outsider_99'),
        throwsA(predicate((e) => e.toString().contains('Permission denied'))),
      );

      await expectLater(
        service.streamActivities(group.id, userId: 'outsider_99').first,
        throwsA(predicate((e) => e.toString().contains('Permission denied'))),
      );
    });
  });

  group('GroupService.deleteGroup', () {
    test(
        'allows only creator to delete group and all related records while preserving other groups and personal settings',
        () async {
      final service = GroupService();

      await service.setDefaultCurrency(userId: 'alice', currency: 'EUR');
      await service.saveReminderSettings(
        userId: 'alice',
        settings: const ReminderSettings(enabled: true, intervalDays: 7),
      );

      final g1 = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.trip,
        creatorId: 'alice',
        creatorName: 'Alice',
        currency: 'LKR',
      );
      final joinToken = await service.createInvitation(
        groupId: g1.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(joinToken, 'bob', userName: 'Bob');
      final unusedInvite = await service.createInvitation(
        groupId: g1.id,
        creatorId: 'bob',
      );

      await service.addDebt(
        groupId: g1.id,
        debtorId: 'bob',
        creditorId: 'alice',
        amount: 300,
        note: 'Train',
        creatorId: 'alice',
      );
      await service.addExpense(
        groupId: g1.id,
        title: 'Hotel',
        amount: 1000,
        paidById: 'alice',
        participantIds: const ['alice', 'bob'],
        creatorId: 'alice',
      );
      await service.requestPayment(
        groupId: g1.id,
        payerId: 'bob',
        recipientId: 'alice',
        amount: 100,
      );

      final g2 = await service.createGroup(
        name: 'House Bills',
        kind: GroupKind.shared,
        creatorId: 'alice',
        creatorName: 'Alice',
      );

      await expectLater(
        () => service.deleteGroup(groupId: g1.id, userId: 'bob'),
        throwsException,
      );
      await expectLater(
        () => service.deleteGroup(groupId: g1.id, userId: 'outsider'),
        throwsException,
      );
      expect(service.getInitialGroup(g1.id), isNotNull);
      expect(service.getInitialDebts(g1.id), isNotEmpty);

      await service.deleteGroup(groupId: g1.id, userId: 'alice');

      expect(service.getInitialGroup(g1.id), isNull);
      expect(service.getInitialDebts(g1.id), isEmpty);
      expect(service.getInitialPayments(g1.id), isEmpty);
      expect(service.getInitialExpenses(g1.id), isEmpty);
      await expectLater(
        () => service.joinGroupWithToken(unusedInvite, 'charlie'),
        throwsException,
      );

      expect(service.getInitialGroup(g2.id), isNotNull);
      expect(await service.getDefaultCurrency('alice'), 'EUR');
      final reminder = await service.getReminderSettings('alice');
      expect(reminder.enabled, isTrue);
      expect(reminder.intervalDays, 7);
    });
  });

  group('GroupService currency defaults & creator-only changes', () {
    test(
      'new groups use creator default currency; changing profile default does not affect existing groups',
      () async {
        final service = GroupService();

        expect(service.getInitialDefaultCurrency('alice'), 'LKR');
        expect(await service.getDefaultCurrency('alice'), 'LKR');

        final legacyGroup = Group.fromMap('g_legacy', {
          'name': 'Legacy Trip',
          'kind': 'trip',
          'creatorId': 'alice',
          'memberIds': ['alice', 'bob'],
          'memberNames': {'alice': 'Alice', 'bob': 'Bob'},
        });
        expect(legacyGroup.currency, isNull);
        expect(legacyGroup.effectiveCurrency, 'LKR');
        service.seedLegacyGroupForTest(legacyGroup);

        final firstGroup = await service.createGroup(
          name: 'House Bills',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        expect(firstGroup.effectiveCurrency, 'LKR');

        await service.setDefaultCurrency(userId: 'alice', currency: 'USD');
        expect(await service.getDefaultCurrency('alice'), 'USD');

        expect(await service.getDefaultCurrency('bob'), 'LKR');

        expect(service.getInitialGroup('g_legacy')!.effectiveCurrency, 'LKR');
        expect(service.getInitialGroup(firstGroup.id)!.effectiveCurrency, 'LKR');

        final secondGroup = await service.createGroup(
          name: 'US Road Trip',
          kind: GroupKind.trip,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        expect(secondGroup.currency, 'USD');
        expect(secondGroup.effectiveCurrency, 'USD');
      },
    );

    test(
      'only group creator can change group currency and stored numbers never change',
      () async {
        final service = GroupService();
        final group = await service.createGroup(
          name: 'Shared House',
          kind: GroupKind.trip,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        final tok = await service.createInvitation(
          groupId: group.id,
          creatorId: 'alice',
        );
        await service.joinGroupWithToken(tok, 'bob', userName: 'Bob');

        await service.addDebt(
          groupId: group.id,
          debtorId: 'bob',
          creditorId: 'alice',
          amount: 100,
          creatorId: 'alice',
        );
        await service.addExpense(
          groupId: group.id,
          title: 'Hotel',
          amount: 300,
          paidById: 'alice',
          participantIds: const ['alice', 'bob'],
          creatorId: 'alice',
        );
        final payment = await service.requestPayment(
          groupId: group.id,
          payerId: 'bob',
          recipientId: 'alice',
          amount: 50,
        );
        await service.confirmPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'alice',
        );

        final beforeBalances = Debt.calculateBalances(
          const ['alice', 'bob'],
          service.getInitialDebts(group.id)!,
          payments: service.getInitialPayments(group.id)!,
          expenses: service.getInitialExpenses(group.id)!,
        );

        await expectLater(
          () => service.setGroupCurrency(
            groupId: group.id,
            userId: 'bob',
            currency: 'USD',
          ),
          throwsA(predicate((e) => e.toString().contains('creator'))),
        );
        expect(service.getInitialGroup(group.id)!.effectiveCurrency, 'LKR');

        await expectLater(
          () => service.setGroupCurrency(
            groupId: group.id,
            userId: 'alice',
            currency: 'FAKE',
          ),
          throwsA(predicate((e) => e.toString().contains('Unsupported'))),
        );

        await service.setGroupCurrency(
          groupId: group.id,
          userId: 'alice',
          currency: 'EUR',
        );
        expect(service.getInitialGroup(group.id)!.effectiveCurrency, 'EUR');
        expect(service.getInitialDebts(group.id)!.first.amount, 100);
        expect(service.getInitialExpenses(group.id)!.first.amount, 300);
        expect(service.getInitialPayments(group.id)!.first.amount, 50);

        final afterBalances = Debt.calculateBalances(
          const ['alice', 'bob'],
          service.getInitialDebts(group.id)!,
          payments: service.getInitialPayments(group.id)!,
          expenses: service.getInitialExpenses(group.id)!,
        );
        expect(afterBalances, beforeBalances);
        expect(afterBalances['alice'], 200.0);
        expect(afterBalances['bob'], -200.0);
      },
    );
  });

  group('SharedStreamCache', () {
    test(
      'shares a single upstream subscription and replays latest value to late listeners',
      () async {
        final cache = SharedStreamCache();
        int sourceBuilds = 0;
        int upstreamCancels = 0;
        final source = StreamController<List<String>>(
          onCancel: () => upstreamCancels++,
        );

        Stream<List<String>> subscribe() => cache.sharedStream<List<String>>(
              'debts:g1',
              () {
                sourceBuilds++;
                return source.stream;
              },
            );

        expect(cache.getLatest<List<String>>('debts:g1'), isNull);

        final received1 = <List<String>>[];
        final sub1 = subscribe().listen(received1.add);
        expect(sourceBuilds, 1);
        expect(cache.activeEntryCount, 1);

        source.add(const ['d1', 'd2']);
        await Future<void>.delayed(Duration.zero);
        expect(received1, [
          ['d1', 'd2'],
        ]);
        expect(cache.getLatest<List<String>>('debts:g1'), ['d1', 'd2']);

        final received2 = <List<String>>[];
        final sub2 = subscribe().listen(received2.add);
        await Future<void>.delayed(Duration.zero);
        expect(sourceBuilds, 1);
        expect(received2, [
          ['d1', 'd2'],
        ]);

        source.add(const ['d1', 'd2', 'd3']);
        await Future<void>.delayed(Duration.zero);
        expect(received1.last, ['d1', 'd2', 'd3']);
        expect(received2.last, ['d1', 'd2', 'd3']);

        await sub1.cancel();
        expect(upstreamCancels, 0);
        expect(cache.activeEntryCount, 1);

        await sub2.cancel();
        expect(upstreamCancels, 1);
        expect(cache.activeEntryCount, 0);
        expect(cache.getLatest<List<String>>('debts:g1'), isNull);
      },
    );

    test(
      'propagates errors to all active subscribers and evicts entry for fresh retry',
      () async {
        final cache = SharedStreamCache();
        int sourceBuilds = 0;
        final firstSource = StreamController<String>();
        final secondSource = StreamController<String>();

        Stream<String> subscribe() => cache.sharedStream<String>('key:1', () {
              sourceBuilds++;
              return sourceBuilds == 1 ? firstSource.stream : secondSource.stream;
            });

        final errors1 = <Object>[];
        final errors2 = <Object>[];
        final sub1 = subscribe().listen((_) {}, onError: errors1.add);
        final sub2 = subscribe().listen((_) {}, onError: errors2.add);
        expect(sourceBuilds, 1);

        firstSource.addError(StateError('permission-denied'));
        await Future<void>.delayed(Duration.zero);

        expect(errors1.single, isA<StateError>());
        expect(errors2.single, isA<StateError>());
        expect(cache.activeEntryCount, 0);
        expect(cache.getLatest<String>('key:1'), isNull);

        await sub1.cancel();
        await sub2.cancel();

        final retryValues = <String>[];
        final retrySub = subscribe().listen(retryValues.add);
        expect(sourceBuilds, 2);
        secondSource.add('ok');
        await Future<void>.delayed(Duration.zero);
        expect(retryValues, ['ok']);

        await retrySub.cancel();
        await firstSource.close();
        await secondSource.close();
      },
    );

    test('clear() cancels active upstream and wipes cached values', () async {
      final cache = SharedStreamCache();
      int upstreamCancels = 0;
      final source = StreamController<int>(
        onCancel: () => upstreamCancels++,
      );

      final doneCompleter = Completer<void>();
      final sub = cache.sharedStream<int>('group:g1', () => source.stream).listen(
            (_) {},
            onDone: () {
              if (!doneCompleter.isCompleted) doneCompleter.complete();
            },
          );

      source.add(42);
      await Future<void>.delayed(Duration.zero);
      expect(cache.getLatest<int>('group:g1'), 42);
      expect(cache.activeEntryCount, 1);

      cache.clear();
      await doneCompleter.future;

      expect(upstreamCancels, 1);
      expect(cache.activeEntryCount, 0);
      expect(cache.getLatest<int>('group:g1'), isNull);

      await sub.cancel();
      await source.close();
    });
  });

  group('GroupService.deleteDebt', () {
    test(
      'debt creator or group creator can delete an open debt and cancel linked pending payments',
      () async {
        final service = GroupService();
        final group = await service.createGroup(
          name: 'Trip',
          kind: GroupKind.trip,
          creatorId: 'creator_uid',
          creatorName: 'Alice',
          currency: 'LKR',
        );
        final token = await service.createInvitation(
          groupId: group.id,
          creatorId: 'creator_uid',
        );
        await service.joinGroupWithToken(token, 'bob_uid', userName: 'Bob');
        await service.joinGroupWithToken(token, 'carol_uid', userName: 'Carol');

        final bobDebt = await service.addDebt(
          groupId: group.id,
          debtorId: 'carol_uid',
          creditorId: 'bob_uid',
          amount: 500,
          note: 'Taxi',
          creatorId: 'bob_uid',
        );
        final linkedPending = await service.requestPayment(
          groupId: group.id,
          payerId: 'carol_uid',
          recipientId: 'bob_uid',
          amount: 500,
          debtId: bobDebt.id,
        );
        final unrelatedDebt = await service.addDebt(
          groupId: group.id,
          debtorId: 'bob_uid',
          creditorId: 'creator_uid',
          amount: 300,
          note: 'Lunch',
          creatorId: 'creator_uid',
        );

        // Non-creator member (Carol) cannot delete Bob's debt.
        await expectLater(
          () => service.deleteDebt(
            groupId: group.id,
            debtId: bobDebt.id,
            userId: 'carol_uid',
          ),
          throwsA(predicate((e) => e.toString().contains('creator'))),
        );
        expect(service.getInitialDebts(group.id)!.length, 2);

        // Debt creator (Bob) deletes his own open debt.
        await service.deleteDebt(
          groupId: group.id,
          debtId: bobDebt.id,
          userId: 'bob_uid',
        );
        expect(
          service.getInitialDebts(group.id)!.map((d) => d.id),
          [unrelatedDebt.id],
        );
        final cancelledPayment = service
            .getInitialPayments(group.id)!
            .firstWhere((p) => p.id == linkedPending.id);
        expect(cancelledPayment.status, 'cancelled');
        expect(cancelledPayment.cancelledForDebtId, bobDebt.id);

        // Group creator (Alice) can delete another member's open debt.
        final carolDebt = await service.addDebt(
          groupId: group.id,
          debtorId: 'bob_uid',
          creditorId: 'carol_uid',
          amount: 150,
          note: 'Snacks',
          creatorId: 'carol_uid',
        );
        await service.deleteDebt(
          groupId: group.id,
          debtId: carolDebt.id,
          userId: 'creator_uid',
        );
        expect(
          service.getInitialDebts(group.id)!.any((d) => d.id == carolDebt.id),
          isFalse,
        );
      },
    );

    test(
      'blocks deleting debts with confirmed payment history or settled/offset status',
      () async {
        final service = GroupService();
        final group = await service.createGroup(
          name: 'House',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Alice',
          currency: 'LKR',
        );
        final token = await service.createInvitation(
          groupId: group.id,
          creatorId: 'alice',
        );
        await service.joinGroupWithToken(token, 'bob', userName: 'Bob');

        final debt = await service.addDebt(
          groupId: group.id,
          debtorId: 'bob',
          creditorId: 'alice',
          amount: 400,
          note: 'Rent',
          creatorId: 'alice',
        );
        final payment = await service.requestPayment(
          groupId: group.id,
          payerId: 'bob',
          recipientId: 'alice',
          amount: 100,
          debtId: debt.id,
        );
        await service.confirmPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'alice',
        );

        final updatedDebt = service
            .getInitialDebts(group.id)!
            .firstWhere((d) => d.id == debt.id);
        expect(updatedDebt.hasConfirmedPayment, isTrue);

        // Even the group creator cannot delete a debt with confirmed payment history.
        await expectLater(
          () => service.deleteDebt(
            groupId: group.id,
            debtId: debt.id,
            userId: 'alice',
          ),
          throwsA(
            predicate((e) => e.toString().contains('confirmed payment history')),
          ),
        );

        // Debt and confirmed payment remain intact.
        expect(
          service.getInitialDebts(group.id)!.any((d) => d.id == debt.id),
          isTrue,
        );
        expect(
          service
              .getInitialPayments(group.id)!
              .firstWhere((p) => p.id == payment.id)
              .isConfirmed,
          isTrue,
        );
      },
    );
  });
}
