import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/payment.dart';
import 'package:shared_debts/models/trip_expense.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/screens/personal_debts_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/utils/personal_debts_calculator.dart';

class _TestAuthService extends AuthService {
  _TestAuthService({this.testUser});

  final User? testUser;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges => Stream.value(testUser);
}

class _FakeUser implements User {
  _FakeUser({required this.uid, this.displayName, this.email});

  @override
  final String uid;

  @override
  final String? displayName;

  @override
  final String? email;

  @override
  String? get photoURL => null;

  @override
  List<UserInfo> get providerData => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationScheduler implements NotificationScheduler {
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
  }) async {}

  @override
  Future<void> cancelReminder(int id) async {}

  @override
  Future<void> cancelAll() async {}
}

class _CustomGroupsStreamService extends GroupService {
  _CustomGroupsStreamService({required this.groupsStreamFactory});

  final Stream<List<Group>> Function() groupsStreamFactory;

  @override
  List<Group>? getInitialGroups(String userId) => null;

  @override
  Stream<List<Group>> streamGroups(String userId) => groupsStreamFactory();
}

void main() {
  group('PersonalDebtsCalculator unit tests', () {
    test(
        'matches people strictly by member ID, deduplicates across groups, excludes signed-in user, and uses first names',
        () {
      final groups = [
        const Group(
          id: 'g1',
          name: 'Trip 1',
          kind: GroupKind.trip,
          memberCount: 2,
          creatorId: 'uid_me',
          memberIds: ['uid_me', 'uid_pramod_1'],
          memberNames: {
            'uid_me': 'Ahas Gawwa',
            'uid_pramod_1': 'Pramod Perera',
          },
          currency: 'LKR',
        ),
        const Group(
          id: 'g2',
          name: 'House',
          kind: GroupKind.shared,
          memberCount: 3,
          creatorId: 'uid_me',
          memberIds: ['uid_me', 'uid_pramod_1', 'uid_pramod_2'],
          memberNames: {
            // uid_pramod_1 has no name here -> resolved from g1
            // uid_pramod_2 has the same first name but DIFFERENT UID -> separate entry!
            'uid_pramod_2': 'Pramod Silva',
          },
          currency: 'LKR',
        ),
        const Group(
          id: 'g3',
          name: 'Unrelated Group',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'uid_other',
          memberIds: ['uid_other', 'uid_stranger'],
          memberNames: {'uid_stranger': 'Stranger'},
        ),
      ];

      final people = buildSharedPeopleList(
        currentUserId: 'uid_me',
        groups: groups,
      );

      // Signed-in user and members of non-shared groups must not appear
      expect(people.any((p) => p.memberId == 'uid_me'), isFalse);
      expect(people.any((p) => p.memberId == 'uid_stranger'), isFalse);
      expect(people.length, 2);

      final pramod1 = people.firstWhere((p) => p.memberId == 'uid_pramod_1');
      final pramod2 = people.firstWhere((p) => p.memberId == 'uid_pramod_2');
      expect(pramod1.firstName, 'Pramod');
      expect(pramod1.sharedGroupCount, 2);
      expect(pramod2.firstName, 'Pramod');
      expect(pramod2.sharedGroupCount, 1);
    });

    test(
        'calculates separate per-currency totals, offsets opposite LKR debts cleanly, and preserves EUR separately',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Kandy Trip',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod Perera'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'Office Lunch',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_pramod',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );
      const g3 = Group(
        id: 'g3',
        name: 'Berlin Trip',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'EUR',
      );

      final report = calculatePersonalPersonReport(
        currentUserId: 'uid_me',
        otherUserId: 'uid_pramod',
        allGroups: const [g1, g2, g3],
        debtsByGroup: {
          'g1': [
            Debt(
              id: 'd1',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 1000,
              note: 'Fuel',
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 10),
            ),
          ],
          'g2': [
            Debt(
              id: 'd2',
              groupId: 'g2',
              debtorId: 'uid_pramod',
              creditorId: 'uid_me',
              amount: 400,
              note: 'Rice',
              creatorId: 'uid_me',
              createdAt: DateTime(2026, 12, 11),
            ),
          ],
          'g3': [
            Debt(
              id: 'd3',
              groupId: 'g3',
              debtorId: 'uid_pramod',
              creditorId: 'uid_me',
              amount: 50,
              note: 'Train',
              creatorId: 'uid_me',
              createdAt: DateTime(2026, 12, 12),
            ),
          ],
        },
        paymentsByGroup: const {},
        expensesByGroup: const {},
      );

      expect(report.currencyBalances.length, 2);

      final lkr = report.currencyBalances.firstWhere((c) => c.currency == 'LKR');
      expect(lkr.youNeedToPay, 1000.0);
      expect(lkr.otherNeedsToPayYou, 400.0);
      expect(lkr.netAmount, 600.0);
      expect(lkr.hasOppositeDebts, isTrue);

      final eur = report.currencyBalances.firstWhere((c) => c.currency == 'EUR');
      expect(eur.youNeedToPay, 0.0);
      expect(eur.otherNeedsToPayYou, 50.0);
      expect(eur.netAmount, -50.0);
      expect(eur.hasOppositeDebts, isFalse);

      expect(report.groupBreakdowns.length, 3);
      expect(report.hasAnyOppositeOffsetting, isTrue);

      final g1Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g1');
      final g2Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g2');
      final g3Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g3');
      expect(g1Breakdown.netAmount, 1000.0);
      expect(g1Breakdown.isZeroNet, isFalse);
      expect(g2Breakdown.netAmount, -400.0);
      expect(g2Breakdown.isZeroNet, isFalse);
      expect(g3Breakdown.netAmount, -50.0);
      expect(g3Breakdown.isZeroNet, isFalse);
    });

    test(
        'counts only remaining unpaid amount for partially paid debts/expenses and never double-counts settled records or payments',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Shared House',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'Beach Trip',
        kind: GroupKind.trip,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );

      final report = calculatePersonalPersonReport(
        currentUserId: 'uid_me',
        otherUserId: 'uid_pramod',
        allGroups: const [g1, g2],
        debtsByGroup: {
          'g1': [
            // Older debt fully paid by confirmed payment of 350 -> settled (0 left)
            Debt(
              id: 'd_settled',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 200,
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 1),
            ),
            // Newer debt partially paid by leftover 150 -> 850 remaining
            Debt(
              id: 'd_partial',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 1000,
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 2),
            ),
          ],
          'g2': const [],
        },
        paymentsByGroup: {
          'g1': [
            Payment(
              id: 'p_conf',
              groupId: 'g1',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 350,
              status: 'confirmed',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 3),
            ),
            // Pending payment must NOT reduce unpaid balance
            Payment(
              id: 'p_pend',
              groupId: 'g1',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 500,
              status: 'pending',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
          'g2': [
            Payment(
              id: 'p_trip_partial',
              groupId: 'g2',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 400,
              status: 'confirmed',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 5),
            ),
          ],
        },
        expensesByGroup: {
          'g2': [
            TripExpense(
              id: 'e1',
              groupId: 'g2',
              title: 'Hotel',
              amount: 2000,
              paidById: 'uid_pramod',
              participantIds: const ['uid_me', 'uid_pramod'],
              shares: const {'uid_me': 1000, 'uid_pramod': 1000},
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
        },
      );

      final lkr = report.currencyBalances.single;
      // 850 (partial debt in g1) + 600 (1000 hotel share - 400 confirmed payment in g2) = 1450
      expect(lkr.youNeedToPay, 1450.0);
      expect(lkr.otherNeedsToPayYou, 0.0);
      expect(lkr.netAmount, 1450.0);

      final g1Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g1');
      expect(g1Breakdown.payments.length, 2);
      final settledItem =
          g1Breakdown.items.firstWhere((i) => i.id == 'd_settled');
      final partialItem =
          g1Breakdown.items.firstWhere((i) => i.id == 'd_partial');
      expect(settledItem.isSettled, isTrue);
      expect(settledItem.remainingAmount, 0.0);
      expect(partialItem.isPartial, isTrue);
      expect(partialItem.remainingAmount, 850.0);
    });
  });

  group('Personal debts UI screens', () {
    testWidgets(
        'GroupsScreen Personal debts tab opens people list, detail screen with offsetting net, separate currencies, simplified group summary cards, and opens original group',
        (tester) async {
      final service = GroupService();

      // Group 1 (LKR): You need to pay Pramod LKR 1000 (partial payment of 0 -> 1000 open)
      final g1 = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.shared,
        creatorId: 'uid_me',
        creatorName: 'Ahas Gawwa',
        currency: 'LKR',
      );
      final t1 = await service.createInvitation(
        groupId: g1.id,
        creatorId: 'uid_me',
      );
      await service.joinGroupWithToken(
        t1,
        'uid_pramod',
        userName: 'Pramod Perera',
      );
      await service.addDebt(
        groupId: g1.id,
        debtorId: 'uid_me',
        creditorId: 'uid_pramod',
        amount: 1000,
        note: 'Train tickets',
        creatorId: 'uid_pramod',
      );

      // Group 2 (LKR): Pramod needs to pay you LKR 600, with LKR 200 confirmed payment -> LKR 400 remaining
      final g2 = await service.createGroup(
        name: 'Colombo Lunch',
        kind: GroupKind.shared,
        creatorId: 'uid_me',
        creatorName: 'Ahas Gawwa',
        currency: 'LKR',
      );
      final t2 = await service.createInvitation(
        groupId: g2.id,
        creatorId: 'uid_me',
      );
      await service.joinGroupWithToken(
        t2,
        'uid_pramod',
        userName: 'Pramod Perera',
      );
      await service.addDebt(
        groupId: g2.id,
        debtorId: 'uid_pramod',
        creditorId: 'uid_me',
        amount: 600,
        note: 'Lunch split',
        creatorId: 'uid_me',
      );
      final pay = await service.requestPayment(
        groupId: g2.id,
        payerId: 'uid_pramod',
        recipientId: 'uid_me',
        amount: 200,
        note: 'Cash',
      );
      await service.confirmPayment(
        groupId: g2.id,
        paymentId: pay.id,
        userId: 'uid_me',
      );

      // Group 3 (EUR): separate EUR debt
      final g3 = await service.createGroup(
        name: 'Europe Trip',
        kind: GroupKind.shared,
        creatorId: 'uid_me',
        creatorName: 'Ahas Gawwa',
        currency: 'EUR',
      );
      final t3 = await service.createInvitation(
        groupId: g3.id,
        creatorId: 'uid_me',
      );
      await service.joinGroupWithToken(
        t3,
        'uid_pramod',
        userName: 'Pramod Perera',
      );
      await service.addDebt(
        groupId: g3.id,
        debtorId: 'uid_pramod',
        creditorId: 'uid_me',
        amount: 45,
        note: 'Museum',
        creatorId: 'uid_me',
      );

      final auth = _TestAuthService(
        testUser: _FakeUser(
          uid: 'uid_me',
          displayName: 'Ahas Gawwa',
          email: 'ahas@example.com',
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

      // Old inline Personal debts button is removed; tap Personal debts tab in bottom bar
      expect(
        find.text('Balances by person across your groups'),
        findsNothing,
      );
      expect(find.byTooltip('Personal debts'), findsOneWidget);
      await tester.tap(find.byTooltip('Personal debts'));
      await tester.pumpAndSettle();

      // Person appears ONCE with first name and 3 shared groups; signed-in user and emails hidden
      expect(find.byType(PersonalDebtsScreen), findsOneWidget);
      expect(find.text('Pramod'), findsOneWidget);
      expect(find.text('3 shared groups'), findsOneWidget);
      expect(find.textContaining('Perera'), findsNothing);
      expect(find.textContaining('Ahas'), findsNothing);
      expect(find.textContaining('@'), findsNothing);

      // Open Pramod's detail screen
      await tester.tap(find.text('Pramod'));
      await tester.pumpAndSettle();
      expect(find.byType(PersonDebtDetailScreen), findsOneWidget);

      // LKR net = 1000 - 400 = You need to pay Pramod LKR 600
      expect(find.text('You need to pay Pramod LKR 600'), findsOneWidget);
      expect(find.text('LKR 1000'), findsWidgets);
      expect(find.text('LKR 400'), findsWidgets);

      // EUR shown in separate section
      expect(find.text('Pramod needs to pay you EUR 45'), findsOneWidget);

      // Informational read-only banner and visible "Open group" text are not shown
      expect(
        find.textContaining('This net summary is a read-only overview'),
        findsNothing,
      );
      expect(find.text('Open group'), findsNothing);

      // By-group section shows only compact group summary cards (name, currency, net)
      // and hides individual debt rows and payment history entries
      await tester.scrollUntilVisible(find.text('Colombo Lunch'), 200);
      expect(find.text('Colombo Lunch'), findsOneWidget);
      expect(find.text('Pramod needs to pay you — LKR 400'), findsOneWidget);
      expect(find.text('Partial (of LKR 600)'), findsNothing);
      expect(find.text('Payment history'), findsNothing);
      expect(find.text('Pramod paid you'), findsNothing);
      expect(find.text('Confirmed'), findsNothing);

      await tester.scrollUntilVisible(find.text('Ella Trip'), 200);
      expect(find.text('Ella Trip'), findsOneWidget);
      expect(find.text('You need to pay Pramod — LKR 1000'), findsOneWidget);
      expect(find.text('Train tickets'), findsNothing);

      await tester.scrollUntilVisible(find.text('Europe Trip'), 200);
      expect(find.text('Europe Trip'), findsOneWidget);
      expect(find.text('Pramod needs to pay you — EUR 45'), findsOneWidget);
      expect(find.text('Museum'), findsNothing);

      // Open original group via tapping a group summary card (and icon button remains)
      expect(find.byTooltip('Open group'), findsWidgets);
      await tester.tap(find.text('Colombo Lunch'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupDetailsScreen), findsOneWidget);

      // Verify read-only: no debt records were modified or added
      expect(service.getInitialDebts(g1.id)!.length, 1);
      expect(service.getInitialDebts(g2.id)!.length, 1);
      expect(service.getInitialDebts(g3.id)!.length, 1);
    });

    testWidgets(
        'shows "No net balance" (not "Settled") when equal opposite debts cancel across groups',
        (tester) async {
      final service = GroupService();

      final g1 = await service.createGroup(
        name: 'Trip A',
        kind: GroupKind.shared,
        creatorId: 'uid_me',
        creatorName: 'Ahas',
        currency: 'LKR',
      );
      final t1 = await service.createInvitation(
        groupId: g1.id,
        creatorId: 'uid_me',
      );
      await service.joinGroupWithToken(t1, 'uid_pramod', userName: 'Pramod');
      await service.addDebt(
        groupId: g1.id,
        debtorId: 'uid_me',
        creditorId: 'uid_pramod',
        amount: 500,
        creatorId: 'uid_pramod',
      );

      final g2 = await service.createGroup(
        name: 'Trip B',
        kind: GroupKind.shared,
        creatorId: 'uid_me',
        creatorName: 'Ahas',
        currency: 'LKR',
      );
      final t2 = await service.createInvitation(
        groupId: g2.id,
        creatorId: 'uid_me',
      );
      await service.joinGroupWithToken(t2, 'uid_pramod', userName: 'Pramod');
      await service.addDebt(
        groupId: g2.id,
        debtorId: 'uid_pramod',
        creditorId: 'uid_me',
        amount: 500,
        creatorId: 'uid_me',
      );

      final auth = _TestAuthService(
        testUser: _FakeUser(uid: 'uid_me', displayName: 'Ahas'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PersonDebtDetailScreen(
            otherUserId: 'uid_pramod',
            initialFirstName: 'Pramod',
            authService: auth,
            groupService: service,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No net balance'), findsOneWidget);
      expect(find.text('Settled'), findsNothing);
      expect(
        find.textContaining('This net summary is a read-only overview'),
        findsNothing,
      );
      expect(find.text('Open'), findsNothing);
      expect(find.text('Trip A'), findsOneWidget);
      expect(find.text('You need to pay Pramod — LKR 500'), findsOneWidget);
      expect(find.text('Trip B'), findsOneWidget);
      expect(find.text('Pramod needs to pay you — LKR 500'), findsOneWidget);
    });

    testWidgets(
        'PersonalDebtsScreen shows loading, empty, and error states cleanly',
        (tester) async {
      final auth = _TestAuthService(
        testUser: _FakeUser(uid: 'uid_me', displayName: 'Ahas'),
      );

      // 1. Loading state
      final loadingController = StreamController<List<Group>>();
      addTearDown(loadingController.close);
      await tester.pumpWidget(
        MaterialApp(
          home: PersonalDebtsScreen(
            authService: auth,
            groupService: _CustomGroupsStreamService(
              groupsStreamFactory: () => loadingController.stream,
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // 2. Empty state (only solo group -> no other shared members)
      loadingController.add(const [
        Group(
          id: 'solo',
          name: 'Solo',
          kind: GroupKind.shared,
          memberCount: 1,
          creatorId: 'uid_me',
          memberIds: ['uid_me'],
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('No shared group members found'), findsOneWidget);

      // 3. Error state with Retry
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('err_screen'),
          home: PersonalDebtsScreen(
            authService: auth,
            groupService: _CustomGroupsStreamService(
              groupsStreamFactory: () =>
                  Stream<List<Group>>.error(Exception('Offline')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not load people'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
