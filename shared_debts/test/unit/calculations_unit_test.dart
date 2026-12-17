import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/core/utils/currencies.dart';
import 'package:shared_debts/core/utils/firestore_parsers.dart';
import 'package:shared_debts/core/utils/money_utils.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/expenses/models/trip_expense.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/shared/utils/formatters.dart';

import '../helpers/test_fakes.dart';

void main() {
  test('Group model converts to and from map with correct fields', () {
    final now = DateTime.now();
    final group = Group(
      id: 'group_123',
      name: 'Summer Trip',
      kind: GroupKind.trip,
      memberCount: 2,
      creatorId: 'user_abc',
      memberIds: const ['user_abc', 'user_xyz'],
      createdAt: now,
    );

    final map = group.toMap();
    expect(map['name'], 'Summer Trip');
    expect(map['kind'], 'trip');
    expect(map['creatorId'], 'user_abc');
    expect(map['memberIds'], ['user_abc', 'user_xyz']);

    final reconstructed = Group.fromMap('group_123', {
      'name': 'Summer Trip',
      'kind': 'trip',
      'creatorId': 'user_abc',
      'memberIds': ['user_abc', 'user_xyz'],
      'createdAt': now,
    });

    expect(reconstructed.id, 'group_123');
    expect(reconstructed.name, 'Summer Trip');
    expect(reconstructed.kind, GroupKind.trip);
    expect(reconstructed.memberCount, 2);
    expect(reconstructed.creatorId, 'user_abc');
    expect(reconstructed.memberIds, ['user_abc', 'user_xyz']);
    expect(reconstructed.createdAt, now);
  });

  test('Debt model converts to and from map with correct fields', () {
    final now = DateTime.now();
    final debt = Debt(
      id: 'd1',
      groupId: 'g1',
      debtorId: 'u1',
      creditorId: 'u2',
      amount: 45.50,
      note: 'Dinner',
      creatorId: 'u1',
      createdAt: now,
      status: 'open',
    );

    final map = debt.toMap();
    expect(map['groupId'], 'g1');
    expect(map['debtorId'], 'u1');
    expect(map['creditorId'], 'u2');
    expect(map['amount'], 45.50);
    expect(map['note'], 'Dinner');
    expect(map['creatorId'], 'u1');
    expect(map['status'], 'open');

    final reconstructed = Debt.fromMap('d1', {
      'groupId': 'g1',
      'debtorId': 'u1',
      'creditorId': 'u2',
      'amount': 45.50,
      'note': 'Dinner',
      'creatorId': 'u1',
      'createdAt': now,
      'status': 'open',
    });

    expect(reconstructed.id, 'd1');
    expect(reconstructed.groupId, 'g1');
    expect(reconstructed.debtorId, 'u1');
    expect(reconstructed.creditorId, 'u2');
    expect(reconstructed.amount, 45.50);
    expect(reconstructed.note, 'Dinner');
    expect(reconstructed.status, 'open');
  });

  test('Simple debt balance calculation: A owes B 50', () {
    final members = ['A', 'B'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50.0,
        creatorId: 'A',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);

    expect(balances['A'], -50.0);
    expect(balances['B'], 50.0);
  });

  test(
      'Cycle debt balance calculation: A owes B 50, B owes C 50, C owes A 50 (net balance zero for everyone)',
      () {
    final members = ['A', 'B', 'C'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50.0,
        creatorId: 'A',
      ),
      const Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50.0,
        creatorId: 'B',
      ),
      const Debt(
        id: 'd3',
        groupId: 'g1',
        debtorId: 'C',
        creditorId: 'A',
        amount: 50.0,
        creatorId: 'C',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);

    expect(balances['A'], 0.0);
    expect(balances['B'], 0.0);
    expect(balances['C'], 0.0);
  });

  test('Suggested payments minimize transfers for chain debts', () {
    final members = ['A', 'B', 'C'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50,
        creatorId: 'A',
      ),
      const Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50,
        creatorId: 'B',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);
    final suggestions = Debt.calculateSuggestedPayments(balances);

    expect(suggestions.length, 1);
    expect(suggestions.first.payerId, 'A');
    expect(suggestions.first.recipientId, 'C');
    expect(suggestions.first.amount, 50);
  });

  test('Cycle debt results in zero balances and no suggested payments', () {
    final members = ['A', 'B', 'C'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50,
        creatorId: 'A',
      ),
      const Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50,
        creatorId: 'B',
      ),
      const Debt(
        id: 'd3',
        groupId: 'g1',
        debtorId: 'C',
        creditorId: 'A',
        amount: 50,
        creatorId: 'C',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);
    final suggestions = Debt.calculateSuggestedPayments(balances);

    expect(balances['A'], 0.0);
    expect(balances['B'], 0.0);
    expect(balances['C'], 0.0);
    expect(suggestions, isEmpty);
  });

  test('TripExpense splits equally including payer and handles rounding', () {
    final evenShares = TripExpense.calculateEqualShares(
      totalAmount: 300,
      participantIds: ['A', 'B', 'C'],
    );
    expect(evenShares, {'A': 100.0, 'B': 100.0, 'C': 100.0});

    final evenExpense = TripExpense(
      id: 'e1',
      groupId: 'g1',
      title: 'Hotel',
      amount: 300,
      paidById: 'A',
      participantIds: ['A', 'B', 'C'],
      shares: evenShares,
      creatorId: 'A',
    );
    final evenBalances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: [evenExpense],
    );
    expect(evenBalances['A'], 200.0);
    expect(evenBalances['B'], -100.0);
    expect(evenBalances['C'], -100.0);

    final unevenShares = TripExpense.calculateEqualShares(
      totalAmount: 100,
      participantIds: ['A', 'B', 'C'],
    );
    expect(unevenShares['A'], 33.34);
    expect(unevenShares['B'], 33.33);
    expect(unevenShares['C'], 33.33);
    final totalDistributed =
        unevenShares.values.fold<double>(0.0, (acc, v) => acc + v);
    expect(double.parse(totalDistributed.toStringAsFixed(2)), 100.0);

    final unevenExpense = TripExpense(
      id: 'e2',
      groupId: 'g1',
      title: 'Dinner',
      amount: 100,
      paidById: 'A',
      participantIds: ['A', 'B', 'C'],
      shares: unevenShares,
      creatorId: 'A',
    );
    final unevenBalances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: [unevenExpense],
    );
    expect(unevenBalances['A'], 66.66);
    expect(unevenBalances['B'], -33.33);
    expect(unevenBalances['C'], -33.33);
    final netSum = unevenBalances.values.fold<double>(0.0, (s, v) => s + v);
    expect(netSum.abs() < 0.001, isTrue);
  });

  test('Debt.calculateEqualSplit handles even, uneven, and zero-decimal splits',
      () {
    final even = Debt.calculateEqualSplit(
      totalAmount: 900,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'LKR',
    );
    expect(even, {'b': 300.0, 'c': 300.0, 'd': 300.0});

    final unevenLkr = Debt.calculateEqualSplit(
      totalAmount: 100,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'LKR',
    );
    expect(unevenLkr, {'b': 33.34, 'c': 33.33, 'd': 33.33});
    expect(
      unevenLkr.values.fold(0.0, (a, b) => a + b),
      closeTo(100.0, 0.0001),
    );

    final unevenJpy = Debt.calculateEqualSplit(
      totalAmount: 100,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'JPY',
    );
    expect(unevenJpy, {'b': 34.0, 'c': 33.0, 'd': 33.0});
    expect(unevenJpy.values.fold(0.0, (a, b) => a + b), 100.0);

    expect(
      () => Debt.calculateEqualSplit(
        totalAmount: 100.5,
        debtorIds: const ['b', 'c'],
        currency: 'JPY',
      ),
      throwsArgumentError,
    );
    expect(
      () => Debt.calculateEqualSplit(
        totalAmount: 0.01,
        debtorIds: const ['b', 'c', 'd'],
        currency: 'LKR',
      ),
      throwsArgumentError,
    );
  });

  test(
      'GroupService.formatFirestoreError preserves specific error code, stage, and reason',
      () {
    final cacheHintErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message:
            'Failed to get document from server. (However, this document does exist in the local cache. Run again without setting source to SERVER to retrieve the cached document.)',
      ),
      stage: 'checking group',
    );
    expect(cacheHintErr, contains('[unavailable]'));
    expect(cacheHintErr, contains('checking group'));
    expect(cacheHintErr, contains('Retry'));
    expect(cacheHintErr.toLowerCase(), isNot(contains('permission')));
    expect(
      cacheHintErr,
      isNot(contains('Run again without setting source to SERVER')),
    );

    final offlineErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message: 'Failed to get document because the client is offline.',
      ),
      stage: 'checking group',
    );
    expect(offlineErr, contains('[unavailable]'));
    expect(offlineErr, contains('checking group'));
    expect(offlineErr, contains('Retry'));

    final permErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Missing or insufficient permissions.',
      ),
      stage: 'saving debt and activity',
    );
    expect(permErr, contains('[permission-denied]'));
    expect(permErr, contains('saving debt and activity'));
    expect(permErr, contains('Missing or insufficient permissions.'));

    final deadlineErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'deadline-exceeded',
        message: 'Deadline exceeded.',
      ),
      stage: 'saving debt and activity',
    );
    expect(deadlineErr, contains('[deadline-exceeded]'));
    expect(deadlineErr, contains('saving debt and activity'));
  });

  test('defaults to LKR and formats amounts without converting numbers', () {
    expect(defaultCurrency, 'LKR');
    expect(formatAmount(50), 'LKR 50');
    expect(formatAmount(50.5), 'LKR 50.50');
    expect(formatAmount(50, currency: null), 'LKR 50');
    expect(formatAmount(50, currency: 'USD'), 'USD 50');
    expect(formatSignedBalance(120, currency: 'EUR'), '+EUR 120');
    expect(formatSignedBalance(-120.25, currency: 'EUR'), '-EUR 120.25');
    expect(formatSignedBalance(0, currency: 'LKR'), 'LKR 0');
    expect(formatPlainNumber(400), '400');
    expect(formatPlainNumber(400.5), '400.50');
    expect(isSupportedCurrency('LKR'), isTrue);
    expect(isSupportedCurrency('usd'), isTrue);
    expect(isSupportedCurrency('FAKE'), isFalse);
  });

  group('Core & shared helpers unit tests', () {
    test('parseFirestoreTimestamp handles DateTime, Timestamp, and unknown values',
        () {
      final dt = DateTime(2026, 12, 18, 9, 30);
      expect(parseFirestoreTimestamp(dt), dt);
      expect(parseFirestoreTimestamp(Timestamp.fromDate(dt)), dt);
      expect(parseFirestoreTimestamp(null), isNull);
      expect(parseFirestoreTimestamp('invalid'), isNull);
      expect(parseFirestoreTimestamp(12345), isNull);
    });

    test('parseFirestoreStringList and parseFirestoreStringMap normalize safely',
        () {
      expect(parseFirestoreStringList([' a ', 12, null, '  ', 'b']), ['a', 'b']);
      expect(parseFirestoreStringList('not_a_list'), isEmpty);

      expect(
        parseFirestoreStringMap({'u1': ' Ahas ', 2: 'ignored', 'u3': null}),
        {'u1': ' Ahas '},
      );
      expect(
        parseFirestoreStringMap(
          {'u1': ' Ahas ', 'u2': '  '},
          trimNonEmpty: true,
        ),
        {'u1': 'Ahas'},
      );
      expect(parseFirestoreStringMap(null), isEmpty);
    });

    test('roundCurrencyAmount rounds to 2 decimals and clears negative zero',
        () {
      expect(roundCurrencyAmount(33.33333), 33.33);
      expect(roundCurrencyAmount(33.336), 33.34);
      expect(roundCurrencyAmount(-0.0001).isNegative, isFalse);
      expect(roundCurrencyAmount(-0.0001), 0.0);
    });

    test('formatUserInitial and resolveMemberFirstNameFromGroups handle edge cases',
        () {
      expect(
        formatUserInitial(FakeUser(uid: 'u1', displayName: 'ahas gawwa')),
        'A',
      );
      expect(
        formatUserInitial(
          FakeUser(uid: 'u2', displayName: '   ', email: 'nimsara@mail.com'),
        ),
        'N',
      );
      expect(formatUserInitial(FakeUser(uid: 'u3')), 'U');
      expect(formatUserInitial(null), 'U');

      final groups = [
        const Group(
          id: 'g1',
          name: 'Trip',
          kind: GroupKind.trip,
          memberCount: 2,
          creatorId: 'u1',
          memberIds: ['u1', 'u2'],
          memberNames: {'u1': 'Member 1', 'u2': 'Pramod Perera'},
        ),
        const Group(
          id: 'g2',
          name: 'House',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'u1',
          memberIds: ['u1', 'u2'],
          memberNames: {'u1': 'Ahas Gawwa'},
        ),
      ];
      expect(resolveMemberFirstNameFromGroups('u2', groups), 'Pramod');
      expect(resolveMemberFirstNameFromGroups('u1', groups), 'Ahas');
      expect(resolveMemberFirstNameFromGroups('unknown', groups), 'Member');
    });
  });
}
