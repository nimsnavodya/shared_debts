import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/trip_expense.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/utils/currencies.dart';
import 'package:shared_debts/utils/formatters.dart';

void main() {
  group('Currency model, formatting & calculations', () {
    test('Group.fromMap preserves currency and does not guess when missing', () {
      final legacy = Group.fromMap('g_old', {
        'name': 'Old Trip',
        'kind': 'trip',
        'creatorId': 'u1',
        'memberIds': ['u1'],
      });
      expect(legacy.currency, isNull);
      expect(legacy.hasCurrency, isFalse);
      expect(legacy.toMap().containsKey('currency'), isFalse);

      final withCurrency = Group.fromMap('g_new', {
        'name': 'Europe Trip',
        'kind': 'trip',
        'creatorId': 'u1',
        'memberIds': ['u1'],
        'currency': 'eur',
      });
      expect(withCurrency.currency, 'EUR');
      expect(withCurrency.hasCurrency, isTrue);
      expect(withCurrency.toMap()['currency'], 'EUR');
    });

    test('formatAmount formats with currency without converting values', () {
      expect(formatAmount(50, currency: 'USD'), 'USD 50');
      expect(formatAmount(50.5, currency: 'LKR'), 'LKR 50.50');
      expect(formatAmount(50, currency: null), '50');
      expect(formatSignedBalance(120, currency: 'EUR'), '+EUR 120');
      expect(formatSignedBalance(-120.25, currency: 'EUR'), '-EUR 120.25');
      expect(formatSignedBalance(0, currency: 'EUR'), 'EUR 0');
      expect(isSupportedCurrency('USD'), isTrue);
      expect(isSupportedCurrency('lkr'), isTrue);
      expect(isSupportedCurrency('FAKE'), isFalse);
    });

    test('Calculations remain exact and unchanged after setting currency', () async {
      final service = GroupService();
      // Legacy group without currency
      final legacyGroup = await service.createGroup(
        name: 'Legacy Trip',
        kind: GroupKind.trip,
        creatorId: 'alice',
        creatorName: 'Alice',
      );
      final tok = await service.createInvitation(
        groupId: legacyGroup.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(tok, 'bob', userName: 'Bob');

      await service.addDebt(
        groupId: legacyGroup.id,
        debtorId: 'bob',
        creditorId: 'alice',
        amount: 100,
        creatorId: 'alice',
      );
      await service.addExpense(
        groupId: legacyGroup.id,
        title: 'Hotel',
        amount: 300,
        paidById: 'alice',
        participantIds: const ['alice', 'bob'],
        creatorId: 'alice',
      );
      final p = await service.requestPayment(
        groupId: legacyGroup.id,
        payerId: 'bob',
        recipientId: 'alice',
        amount: 50,
      );
      await service.confirmPayment(
        groupId: legacyGroup.id,
        paymentId: p.id,
        userId: 'alice',
      );

      final beforeBalances = Debt.calculateBalances(
        const ['alice', 'bob'],
        service.getInitialDebts(legacyGroup.id)!,
        payments: service.getInitialPayments(legacyGroup.id)!,
        expenses: service.getInitialExpenses(legacyGroup.id)!,
      );

      // Creator sets missing currency -> stored amounts & calculations stay identical
      await service.setGroupCurrency(
        groupId: legacyGroup.id,
        userId: 'alice',
        currency: 'USD',
      );

      final updatedGroup = service.getInitialGroup(legacyGroup.id)!;
      expect(updatedGroup.currency, 'USD');

      final debtsAfter = service.getInitialDebts(legacyGroup.id)!;
      final expensesAfter = service.getInitialExpenses(legacyGroup.id)!;
      final paymentsAfter = service.getInitialPayments(legacyGroup.id)!;

      expect(debtsAfter.first.amount, 100);
      expect(expensesAfter.first.amount, 300);
      expect(paymentsAfter.first.amount, 50);

      final afterBalances = Debt.calculateBalances(
        const ['alice', 'bob'],
        debtsAfter,
        payments: paymentsAfter,
        expenses: expensesAfter,
      );
      expect(afterBalances, beforeBalances);
      expect(afterBalances['alice'], 200.0);
      expect(afterBalances['bob'], -200.0);
    });
  });

  group('GroupService currency access control', () {
    test('only creator can set missing currency, and nobody can change it once set', () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Roommates',
        kind: GroupKind.shared,
        creatorId: 'alice',
      );
      final tok = await service.createInvitation(
        groupId: group.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(tok, 'bob');

      // Ordinary member cannot set missing currency
      await expectLater(
        () => service.setGroupCurrency(
          groupId: group.id,
          userId: 'bob',
          currency: 'USD',
        ),
        throwsA(predicate((e) => e.toString().contains('creator'))),
      );

      // Unsupported currency rejected
      await expectLater(
        () => service.setGroupCurrency(
          groupId: group.id,
          userId: 'alice',
          currency: 'INVALID',
        ),
        throwsA(predicate((e) => e.toString().contains('Unsupported'))),
      );

      // Creator sets missing currency -> succeeds
      await service.setGroupCurrency(
        groupId: group.id,
        userId: 'alice',
        currency: 'GBP',
      );
      expect(service.getInitialGroup(group.id)!.currency, 'GBP');

      // Once set, ordinary member cannot change it
      await expectLater(
        () => service.setGroupCurrency(
          groupId: group.id,
          userId: 'bob',
          currency: 'USD',
        ),
        throwsException,
      );

      // Once set, creator also cannot change it
      await expectLater(
        () => service.setGroupCurrency(
          groupId: group.id,
          userId: 'alice',
          currency: 'USD',
        ),
        throwsA(predicate((e) => e.toString().contains('already been set'))),
      );
      expect(service.getInitialGroup(group.id)!.currency, 'GBP');
    });

    test('ReminderService includes group currency in reminder body', () async {
      final fixedNow = DateTime(2026, 12, 15, 10, 0);
      final scheduler = _FakeNotificationScheduler();
      final reminderService = ReminderService(
        scheduler: scheduler,
        now: () => fixedNow,
      );
      final groupService = GroupService();
      final group = await groupService.createGroup(
        name: 'Tokyo Trip',
        kind: GroupKind.trip,
        creatorId: 'u_a',
        currency: 'JPY',
      );
      final tok = await groupService.createInvitation(
        groupId: group.id,
        creatorId: 'u_a',
      );
      await groupService.joinGroupWithToken(tok, 'u_b');
      await groupService.addDebt(
        groupId: group.id,
        debtorId: 'u_a',
        creditorId: 'u_b',
        amount: 5000,
        creatorId: 'u_a',
      );

      await reminderService.refreshAllGroups(
        userId: 'u_a',
        groupService: groupService,
      );
      expect(scheduler.scheduled.length, 1);
      expect(scheduler.scheduled.values.first.body, contains('JPY 5000'));
    });
  });

  group('Currency UI: creation, display across screens, and legacy prompt', () {
    testWidgets('Creator chooses currency when creating a group on GroupsScreen',
        (tester) async {
      final service = GroupService();
      final auth = _TestAuthService(
        testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GroupsScreen(
            authService: auth,
            groupService: service,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create group'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), 'NYC Trip');
      await tester.tap(find.text('Trip'));
      await tester.pumpAndSettle();

      // Open currency dropdown and pick USD
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USD — US Dollar').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(find.text('NYC Trip'), findsOneWidget);
      expect(find.text('USD'), findsOneWidget);
      expect(service.getInitialGroups('alice')!.first.currency, 'USD');
    });

    testWidgets(
        'Amounts show group currency across balances, debts, expenses, payments, and activity',
        (tester) async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Euro Trip',
        kind: GroupKind.trip,
        creatorId: 'alice',
        creatorName: 'Alice',
        currency: 'EUR',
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
        note: 'Train',
        creatorId: 'alice',
      );
      await service.addExpense(
        groupId: group.id,
        title: 'Hotel',
        amount: 200,
        paidById: 'alice',
        participantIds: const ['alice', 'bob'],
        creatorId: 'alice',
      );
      final confirmed = await service.requestPayment(
        groupId: group.id,
        payerId: 'bob',
        recipientId: 'alice',
        amount: 40,
      );
      await service.confirmPayment(
        groupId: group.id,
        paymentId: confirmed.id,
        userId: 'alice',
      );
      await service.requestPayment(
        groupId: group.id,
        payerId: 'bob',
        recipientId: 'alice',
        amount: 25,
      );

      final auth = _TestAuthService(
        testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
      );
      final latestGroup = service.getInitialGroup(group.id)!;

      await tester.pumpWidget(
        MaterialApp(
          home: GroupDetailsScreen(
            group: latestGroup,
            groupService: service,
            authService: auth,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // AppBar subtitle shows currency
      expect(find.text('Trip · 2 members · EUR'), findsOneWidget);
      // Balances
      expect(find.text('+EUR 160'), findsOneWidget);
      expect(find.text('-EUR 160'), findsOneWidget);
      expect(find.text('is owed EUR 160'), findsOneWidget);
      expect(find.text('owes EUR 160'), findsOneWidget);
      // Suggested payments
      expect(find.text('Bob pays Alice (You) — EUR 160'), findsOneWidget);
      // Pending payment request
      expect(find.text('Bob → Alice (You): EUR 25'), findsOneWidget);
      // Trip expense & shares
      expect(find.text('EUR 200'), findsOneWidget);
      expect(
        find.text('Alice (You): EUR 100 · Bob: EUR 100'),
        findsOneWidget,
      );

      // Scroll to debts & payment history
      await tester.scrollUntilVisible(find.text('Payment history'), 250);
      expect(find.text('EUR 100'), findsOneWidget);
      expect(find.text('Partial (EUR 60 left)'), findsOneWidget);
      expect(find.text('EUR 40'), findsOneWidget);

      // Scroll back up and open Activity history
      await tester.scrollUntilVisible(
        find.text('Activity'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();

      expect(find.text('Euro Trip · EUR'), findsOneWidget);
      expect(find.text('EUR 25'), findsOneWidget);
      expect(find.text('EUR 40'), findsWidgets);
      expect(find.text('EUR 200'), findsOneWidget);
    });

    testWidgets(
        'Existing group without currency prompts creator, hides button from ordinary member, and preserves stored amounts',
        (tester) async {
      final service = GroupService();
      // Legacy group with no currency set
      final group = await service.createGroup(
        name: 'Old Shared House',
        kind: GroupKind.shared,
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
        amount: 75,
        note: 'Water bill',
        creatorId: 'alice',
      );

      // 1. Ordinary member (Bob) sees read-only notice, NOT Choose currency button
      final bobAuth = _TestAuthService(
        testUser: _FakeUser(uid: 'bob', displayName: 'Bob'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GroupDetailsScreen(
            group: service.getInitialGroup(group.id)!,
            groupService: service,
            authService: bobAuth,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Ask the group creator to choose a currency'),
        findsOneWidget,
      );
      expect(find.text('Choose currency'), findsNothing);
      // Unconverted plain amount shown (no guessed currency)
      expect(find.text('-75'), findsOneWidget);

      // 2. Creator (Alice) sees prompt and sets currency to LKR
      final aliceAuth = _TestAuthService(
        testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GroupDetailsScreen(
            group: service.getInitialGroup(group.id)!,
            groupService: service,
            authService: aliceAuth,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Currency not set'), findsOneWidget);
      expect(find.text('Choose currency'), findsOneWidget);

      await tester.tap(find.text('Choose currency'));
      await tester.pumpAndSettle();

      // Open currency dropdown inside dialog and choose LKR
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('LKR — Sri Lankan Rupee').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save currency'));
      await tester.pumpAndSettle();

      // Banner disappears, currency appears, stored amount stays 75
      expect(find.text('Currency not set'), findsNothing);
      expect(find.text('Choose currency'), findsNothing);
      expect(find.text('+LKR 75'), findsOneWidget);
      expect(find.text('-LKR 75'), findsOneWidget);
      expect(find.text('LKR 75'), findsOneWidget);
      expect(service.getInitialDebts(group.id)!.first.amount, 75);
    });
  });
}

class _TestAuthService extends AuthService {
  _TestAuthService({this.testUser});

  final User? testUser;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges => Stream.value(testUser);
}

class _FakeUser implements User {
  _FakeUser({required this.uid, this.displayName});

  @override
  final String uid;

  @override
  final String? displayName;

  @override
  String? get email => null;

  @override
  String? get photoURL => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationScheduler implements NotificationScheduler {
  final Map<int, ({String title, String body, DateTime scheduledAt})>
      scheduled = {};

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {
    scheduled[id] = (title: title, body: body, scheduledAt: scheduledAt);
  }

  @override
  Future<void> cancelReminder(int id) async {
    scheduled.remove(id);
  }

  @override
  Future<void> cancelAll() async {
    scheduled.clear();
  }
}
