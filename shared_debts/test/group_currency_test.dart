import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/utils/currencies.dart';
import 'package:shared_debts/utils/formatters.dart';

void main() {
  group('Currency defaults, formatting & existing groups', () {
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

    test(
      'new groups use creator default currency; changing profile default does not affect existing groups',
      () async {
        final service = GroupService();

        // Profile default starts at LKR
        expect(service.getInitialDefaultCurrency('alice'), 'LKR');
        expect(await service.getDefaultCurrency('alice'), 'LKR');

        // Legacy group without currency field defaults to LKR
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

        // First new group uses creator's initial LKR default
        final firstGroup = await service.createGroup(
          name: 'House Bills',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        expect(firstGroup.effectiveCurrency, 'LKR');

        // Creator changes personal default currency to USD
        await service.setDefaultCurrency(userId: 'alice', currency: 'USD');
        expect(await service.getDefaultCurrency('alice'), 'USD');

        // Bob's personal default is independent and still LKR
        expect(await service.getDefaultCurrency('bob'), 'LKR');

        // Existing groups remain unchanged (still LKR)
        expect(service.getInitialGroup('g_legacy')!.effectiveCurrency, 'LKR');
        expect(service.getInitialGroup(firstGroup.id)!.effectiveCurrency, 'LKR');

        // New group created by Alice now uses USD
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
  });

  group('Creator-only group currency changes & reminders', () {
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

        // Ordinary member (bob) cannot change group currency
        await expectLater(
          () => service.setGroupCurrency(
            groupId: group.id,
            userId: 'bob',
            currency: 'USD',
          ),
          throwsA(predicate((e) => e.toString().contains('creator'))),
        );
        expect(service.getInitialGroup(group.id)!.effectiveCurrency, 'LKR');

        // Unsupported currency rejected even for creator
        await expectLater(
          () => service.setGroupCurrency(
            groupId: group.id,
            userId: 'alice',
            currency: 'FAKE',
          ),
          throwsA(predicate((e) => e.toString().contains('Unsupported'))),
        );

        // Creator changes group currency to EUR -> stored amounts & balances unchanged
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

    test(
      'ReminderService uses each group\'s shared currency (LKR for legacy, updates on creator change)',
      () async {
        final fixedNow = DateTime(2026, 12, 15, 10, 0);
        final scheduler = _FakeNotificationScheduler();
        final reminderService = ReminderService(
          scheduler: scheduler,
          now: () => fixedNow,
        );
        final groupService = GroupService();

        // Group 1: legacy group without currency -> uses LKR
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

        // Group 2: new group created with USD default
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

        // Creator of NYC Trip changes its currency to GBP -> reminder updates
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
  });

  group('Profile default currency & Group Details currency UI', () {
    testWidgets(
      'Profile menu on GroupsScreen sets default currency for new groups without affecting existing groups',
      (tester) async {
        final service = GroupService();
        service.seedLegacyGroupForTest(
          Group.fromMap('g_old', {
            'name': 'Existing Flat',
            'kind': 'shared',
            'creatorId': 'alice',
            'memberIds': ['alice'],
            'memberNames': {'alice': 'Alice'},
          }),
        );

        final auth = _TestAuthService(
          testUser: _FakeUser(
            uid: 'alice',
            displayName: 'Alice',
            photoURL: 'https://example.com/avatar.png',
          ),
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

        // No "Currency not set" or "Choose currency" prompts exist
        expect(find.text('Currency not set'), findsNothing);
        expect(find.text('Choose currency'), findsNothing);
        expect(find.text('LKR'), findsOneWidget);

        // Profile avatar displays user's initial ('A' for Alice)
        expect(
          find.descendant(
            of: find.byType(CircleAvatar),
            matching: find.text('A'),
          ),
          findsOneWidget,
        );

        // Profile menu is visible on GroupsScreen and shows Default currency (LKR)
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        expect(find.text('Default currency (LKR)'), findsOneWidget);

        // Change default currency to USD
        await tester.tap(find.text('Default currency (LKR)'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD — US Dollar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(await service.getDefaultCurrency('alice'), 'USD');

        // Reopen profile menu -> shows Default currency (USD)
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        expect(find.text('Default currency (USD)'), findsOneWidget);

        // Close popup menu by tapping outside
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Create a new group -> uses creator's USD default
        await tester.tap(find.byTooltip('Create a group'));
        await tester.pumpAndSettle();
        expect(find.text('Currency: USD (your default)'), findsOneWidget);

        await tester.enterText(find.byType(TextFormField), 'Euro Vacation');
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();

        // Existing group still shows LKR; new group shows USD
        expect(find.text('Existing Flat'), findsOneWidget);
        expect(find.text('Euro Vacation'), findsOneWidget);
        expect(find.text('LKR'), findsOneWidget);
        expect(find.text('USD'), findsOneWidget);
      },
    );

    testWidgets(
      'Creator changes group currency with confirmation; all members see updated shared currency across all sections and Activity',
      (tester) async {
        final service = GroupService();

        // Seed an existing Trip group with no stored currency -> defaults to LKR
        final legacyTrip = Group.fromMap('g_trip', {
          'name': 'Kandy Trip',
          'kind': 'trip',
          'creatorId': 'alice',
          'memberIds': ['alice', 'bob'],
          'memberNames': {'alice': 'Alice', 'bob': 'Bob'},
        });
        service.seedLegacyGroupForTest(legacyTrip);

        await service.addDebt(
          groupId: legacyTrip.id,
          debtorId: 'bob',
          creditorId: 'alice',
          amount: 100,
          note: 'Train',
          creatorId: 'alice',
        );
        await service.addExpense(
          groupId: legacyTrip.id,
          title: 'Hotel',
          amount: 200,
          paidById: 'alice',
          participantIds: const ['alice', 'bob'],
          creatorId: 'alice',
        );
        final confirmed = await service.requestPayment(
          groupId: legacyTrip.id,
          payerId: 'bob',
          recipientId: 'alice',
          amount: 40,
        );
        await service.confirmPayment(
          groupId: legacyTrip.id,
          paymentId: confirmed.id,
          userId: 'alice',
        );
        await service.requestPayment(
          groupId: legacyTrip.id,
          payerId: 'bob',
          recipientId: 'alice',
          amount: 25,
        );

        // Give Bob a different personal default currency (EUR) to prove group currency is shared
        await service.setDefaultCurrency(userId: 'bob', currency: 'EUR');

        final aliceAuth = _TestAuthService(
          testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
        );

        // 1. Creator Alice opens legacy group -> uses LKR everywhere, no "Currency not set"
        await tester.pumpWidget(
          MaterialApp(
            home: GroupDetailsScreen(
              group: service.getInitialGroup(legacyTrip.id)!,
              groupService: service,
              authService: aliceAuth,
              reminderService: ReminderService(
                scheduler: _FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Choose currency'), findsNothing);
        expect(find.text('Currency not set'), findsNothing);
        expect(find.text('LKR'), findsOneWidget);
        expect(find.bySemanticsLabel('You will receive LKR 160'), findsOneWidget);
        expect(find.bySemanticsLabel('Bob needs to pay LKR 160'), findsOneWidget);
        expect(find.text('Bob needs to pay you — LKR 160'), findsOneWidget);
        expect(find.text('Bob → You: LKR 25'), findsOneWidget);
        expect(find.text('LKR 200'), findsOneWidget);
        expect(find.text('Paid by you · Split 2 ways'), findsOneWidget);
        expect(find.text('You: LKR 100 · Bob: LKR 100'), findsOneWidget);

        // Tap trip expense to view full share breakdown
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hotel'));
        await tester.pumpAndSettle();
        expect(
          find.text('You: LKR 100\nBob: LKR 100'),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.text('Shares'))).pop();
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(find.text('Payment history'), 250);
        expect(find.text('LKR 100'), findsOneWidget);
        expect(find.text('Partial (LKR 60 left)'), findsOneWidget);
        expect(find.text('LKR 40'), findsOneWidget);

        // Scroll back to top and change group currency to USD as creator
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 800));
        await tester.pumpAndSettle();

        await tester.tap(find.text('LKR'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD — US Dollar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        // Confirmation message must clearly state label-only / no conversion
        expect(find.text('Confirm currency change'), findsOneWidget);
        expect(
          find.textContaining('displayed currency label only for all members'),
          findsOneWidget,
        );
        expect(
          find.textContaining('It does not convert or change any stored amounts'),
          findsOneWidget,
        );

        await tester.tap(find.text('Confirm change'));
        await tester.pumpAndSettle();

        // Group Details immediately updates to USD with identical numbers
        expect(find.text('USD'), findsOneWidget);
        expect(find.bySemanticsLabel('You will receive USD 160'), findsOneWidget);
        expect(find.bySemanticsLabel('Bob needs to pay USD 160'), findsOneWidget);
        expect(find.text('Bob needs to pay you — USD 160'), findsOneWidget);
        expect(find.text('Bob → You: USD 25'), findsOneWidget);
        expect(find.text('USD 200'), findsOneWidget);

        // Open Activity history -> shows USD
        await tester.tap(find.text('Activity'));
        await tester.pumpAndSettle();
        expect(find.text('USD 25'), findsOneWidget);
        expect(find.text('USD 40'), findsWidgets);
        expect(find.text('USD 200'), findsOneWidget);

        // 2. Ordinary member Bob opens the same group -> sees USD (shared), NOT his EUR default
        final bobAuth = _TestAuthService(
          testUser: _FakeUser(uid: 'bob', displayName: 'Bob'),
        );
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('bob_group_view'),
            home: GroupDetailsScreen(
              group: service.getInitialGroup(legacyTrip.id)!,
              groupService: service,
              authService: bobAuth,
              reminderService: ReminderService(
                scheduler: _FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('USD'), findsOneWidget);
        expect(find.bySemanticsLabel('Alice will receive USD 160'), findsOneWidget);
        expect(find.bySemanticsLabel('You need to pay USD 160'), findsOneWidget);
        expect(find.text('You need to pay Alice — USD 160'), findsOneWidget);
        expect(find.text('Paid by Alice · Split 2 ways'), findsOneWidget);
        expect(find.text('Alice: USD 100 · You: USD 100'), findsOneWidget);

        // Bob taps USD currency button -> read-only dialog, cannot change it
        await tester.tap(find.text('USD'));
        await tester.pumpAndSettle();

        expect(find.text('Current currency: USD — US Dollar'), findsOneWidget);
        expect(
          find.textContaining('Only the group creator can change it'),
          findsOneWidget,
        );
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
        expect(find.text('Save'), findsNothing);
      },
    );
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
  _FakeUser({required this.uid, this.displayName, this.photoURL});

  @override
  final String uid;

  @override
  final String? displayName;

  @override
  String? get email => null;

  @override
  final String? photoURL;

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
