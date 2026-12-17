import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/debt_offset_request.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/group_activity.dart';
import 'package:shared_debts/models/payment.dart';
import 'package:shared_debts/screens/group_activity_screen.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/screens/personal_debts_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/utils/debt_offset_calculator.dart';
import 'package:shared_debts/widgets/debt_offset_widgets.dart';

class _TestAuthService extends AuthService {
  _TestAuthService({required this.testUser});

  User testUser;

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

Future<({GroupService service, Group g1, Group g2, Group privateGroup})>
    _seedThreePersonCircle() async {
  final service = GroupService();

  // g1 (LKR): Ahas, Nimsara, Pramod
  final g1 = await service.createGroup(
    name: 'Ella Trip',
    kind: GroupKind.trip,
    creatorId: 'uid_ahas',
    creatorName: 'Ahas Gawwa',
    currency: 'LKR',
  );
  final t1b = await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1b, 'uid_nimsara', userName: 'Nimsara Navodya');
  final t1c = await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1c, 'uid_pramod', userName: 'Pramod Perera');

  // g2 (LKR): Ahas, Nimsara, Pramod
  final g2 = await service.createGroup(
    name: 'Hostel',
    kind: GroupKind.shared,
    creatorId: 'uid_nimsara',
    creatorName: 'Nimsara Navodya',
    currency: 'LKR',
  );
  final t2a = await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2a, 'uid_ahas', userName: 'Ahas Gawwa');
  final t2c = await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2c, 'uid_pramod', userName: 'Pramod Perera');

  // Private group (LKR): only Ahas and Nimsara (Pramod is NOT a member)
  final privateGroup = await service.createGroup(
    name: 'Pair Secret',
    kind: GroupKind.shared,
    creatorId: 'uid_ahas',
    creatorName: 'Ahas Gawwa',
    currency: 'LKR',
  );
  final t3 = await service.createInvitation(
    groupId: privateGroup.id,
    creatorId: 'uid_ahas',
  );
  await service.joinGroupWithToken(t3, 'uid_nimsara', userName: 'Nimsara Navodya');

  // Circle across g1 and g2:
  // Ahas -> Nimsara LKR 100 (g1)
  // Nimsara -> Pramod LKR 80 (g2)
  // Pramod -> Ahas LKR 70 (g1)
  // => Offset amount = min(100, 80, 70) = 70
  await service.addDebt(
    groupId: g1.id,
    debtorId: 'uid_ahas',
    creditorId: 'uid_nimsara',
    amount: 100,
    note: 'Taxi',
    creatorId: 'uid_nimsara',
  );
  await service.addDebt(
    groupId: g2.id,
    debtorId: 'uid_nimsara',
    creditorId: 'uid_pramod',
    amount: 80,
    note: 'Lunch',
    creatorId: 'uid_pramod',
  );
  await service.addDebt(
    groupId: g1.id,
    debtorId: 'uid_pramod',
    creditorId: 'uid_ahas',
    amount: 70,
    note: 'Tickets',
    creatorId: 'uid_ahas',
  );

  // Pair-only group debt MUST NOT be included in circle with Pramod
  await service.addDebt(
    groupId: privateGroup.id,
    debtorId: 'uid_nimsara',
    creditorId: 'uid_ahas',
    amount: 500,
    creatorId: 'uid_ahas',
  );

  return (service: service, g1: g1, g2: g2, privateGroup: privateGroup);
}

void main() {
  group('DebtOffsetCalculator unit tests', () {
    test(
        'finds 3-person circle across multiple groups using smallest unpaid amount, ignores non-shared groups and separate currencies',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Trip',
        kind: GroupKind.trip,
        memberCount: 3,
        creatorId: 'a',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'House',
        kind: GroupKind.shared,
        memberCount: 3,
        creatorId: 'b',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'LKR',
      );
      const gEur = Group(
        id: 'g_eur',
        name: 'Euro',
        kind: GroupKind.shared,
        memberCount: 3,
        creatorId: 'c',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'EUR',
      );
      const gNoC = Group(
        id: 'g_ab',
        name: 'Only AB',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'a',
        memberIds: ['a', 'b'],
        currency: 'LKR',
      );

      final debtsByGroup = {
        'g1': [
          const Debt(
            id: 'd1',
            groupId: 'g1',
            debtorId: 'a',
            creditorId: 'b',
            amount: 100,
            creatorId: 'b',
          ),
          const Debt(
            id: 'd3',
            groupId: 'g1',
            debtorId: 'c',
            creditorId: 'a',
            amount: 70,
            creatorId: 'a',
          ),
          // Settled debt should be ignored
          const Debt(
            id: 'd_settled',
            groupId: 'g1',
            debtorId: 'a',
            creditorId: 'c',
            amount: 999,
            creatorId: 'c',
            status: 'settled_by_offset',
            offsetAmount: 999,
          ),
        ],
        'g2': [
          // Original 110 minus confirmed partial payment 30 = 80 remaining
          const Debt(
            id: 'd2',
            groupId: 'g2',
            debtorId: 'b',
            creditorId: 'c',
            amount: 110,
            creatorId: 'c',
          ),
        ],
        'g_eur': [
          // C->A in EUR must NEVER mix with LKR
          const Debt(
            id: 'd_eur',
            groupId: 'g_eur',
            debtorId: 'c',
            creditorId: 'a',
            amount: 200,
            creatorId: 'a',
          ),
        ],
        'g_ab': [
          const Debt(
            id: 'd_private',
            groupId: 'g_ab',
            debtorId: 'a',
            creditorId: 'b',
            amount: 1000,
            creatorId: 'b',
          ),
        ],
      };

      final paymentsByGroup = {
        'g1': [
          // Cancelled payment must be excluded
          const Payment(
            id: 'p_cancel',
            groupId: 'g1',
            payerId: 'a',
            recipientId: 'b',
            amount: 50,
            status: 'cancelled',
            createdBy: 'a',
          ),
        ],
        'g2': [
          const Payment(
            id: 'p_conf',
            groupId: 'g2',
            payerId: 'b',
            recipientId: 'c',
            amount: 30,
            status: 'confirmed',
            createdBy: 'b',
          ),
        ],
        'g_eur': <Payment>[],
        'g_ab': <Payment>[],
      };

      final proposals = findCircularOffsetProposals(
        currentUserId: 'a',
        focusOtherUserId: 'b',
        allGroups: const [g1, g2, gEur, gNoC],
        debtsByGroup: debtsByGroup,
        paymentsByGroup: paymentsByGroup,
      );

      expect(proposals.length, 1);
      final p = proposals.single;
      expect(p.currency, 'LKR');
      expect(p.offsetAmount, 70.0);
      expect(p.participantIds, ['a', 'b', 'c']);
      expect(p.groupIds, ['g1', 'g2']);
      expect(p.allocations.length, 3);

      final aToB = p.allocations.firstWhere((x) => x.debtId == 'd1');
      expect(aToB.offsetAmount, 70.0);
      expect(aToB.settlesDebtFully, isFalse);
      expect(aToB.remainingAfterOffset, 30.0);

      final bToC = p.allocations.firstWhere((x) => x.debtId == 'd2');
      expect(bToC.expectedRemainingAmount, 80.0);
      expect(bToC.offsetAmount, 70.0);
      expect(bToC.settlesDebtFully, isFalse);
      expect(bToC.remainingAfterOffset, 10.0);

      final cToA = p.allocations.firstWhere((x) => x.debtId == 'd3');
      expect(cToA.offsetAmount, 70.0);
      expect(cToA.settlesDebtFully, isTrue);
      expect(cToA.remainingAfterOffset, 0.0);

      // Debts already inside a pending request must not appear as available again
      final pendingReq = DebtOffsetRequest(
        id: 'req1',
        currency: 'LKR',
        offsetAmount: 70,
        requesterId: 'a',
        participantIds: const ['a', 'b', 'c'],
        participantNames: const {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        groupIds: const ['g1', 'g2'],
        groupNames: const {'g1': 'Trip', 'g2': 'House'},
        allocations: p.allocations,
        affectedDebtKeys: const ['g1/d1', 'g2/d2', 'g1/d3'],
        approvals: const {'a': 'accepted', 'b': 'pending', 'c': 'pending'},
        status: DebtOffsetStatus.pending,
      );

      final proposalsAfterLock = findCircularOffsetProposals(
        currentUserId: 'a',
        focusOtherUserId: 'b',
        allGroups: const [g1, g2, gEur, gNoC],
        debtsByGroup: debtsByGroup,
        paymentsByGroup: paymentsByGroup,
        pendingRequests: [pendingReq],
      );
      expect(proposalsAfterLock, isEmpty);
    });
  });

  group('GroupService Debt Offset lifecycle', () {
    test(
        'send -> first accept keeps debts unchanged -> final accept atomically offsets debts and writes activity',
        () async {
      final setup = await _seedThreePersonCircle();
      final service = setup.service;

      final proposals = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
          setup.privateGroup.id: service.getInitialDebts(setup.privateGroup.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
          setup.privateGroup.id:
              service.getInitialPayments(setup.privateGroup.id)!,
        },
      );
      expect(proposals.length, 1);

      // 1. Ahas sends request -> debts untouched
      final req = await service.createDebtOffsetRequest(
        proposal: proposals.single,
        requesterId: 'uid_ahas',
      );
      expect(req.status, DebtOffsetStatus.pending);
      expect(req.approvals, {
        'uid_ahas': 'accepted',
        'uid_nimsara': 'pending',
        'uid_pramod': 'pending',
      });
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      // 2. Nimsara accepts -> STILL pending, debts untouched
      final res1 = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_nimsara',
        accept: true,
      );
      expect(res1.outcome, DebtOffsetActionOutcome.acceptedPending);
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      // 3. Pramod accepts -> APPLIED atomically across g1 & g2
      final res2 = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_pramod',
        accept: true,
      );
      expect(res2.outcome, DebtOffsetActionOutcome.applied);

      final g1Debts = service.getInitialDebts(setup.g1.id)!;
      final dAB = g1Debts.firstWhere((d) => d.debtorId == 'uid_ahas');
      final dCA = g1Debts.firstWhere((d) => d.debtorId == 'uid_pramod');
      expect(dAB.amount, 100.0);
      expect(dAB.offsetAmount, 70.0);
      expect(dAB.effectiveOpenAmount, 30.0);
      expect(dAB.status, 'open');

      expect(dCA.amount, 70.0);
      expect(dCA.offsetAmount, 70.0);
      expect(dCA.effectiveOpenAmount, 0.0);
      expect(dCA.status, 'settled_by_offset');
      expect(dCA.settledBy, 'debt_offset');

      final g2Debts = service.getInitialDebts(setup.g2.id)!;
      final dBC = g2Debts.single;
      expect(dBC.amount, 80.0);
      expect(dBC.offsetAmount, 70.0);
      expect(dBC.effectiveOpenAmount, 10.0);
      expect(dBC.status, 'open');

      // Balances reflect new net amounts (Ahas->Nimsara 30, Nimsara->Pramod 10, Pramod->Ahas 0)
      final latestG1 = service.getInitialGroup(setup.g1.id)!;
      final g1Balances = Debt.calculateBalances(latestG1.memberIds, g1Debts);
      expect(g1Balances['uid_ahas'], -30.0);
      expect(g1Balances['uid_nimsara'], 30.0);
      expect(g1Balances['uid_pramod'], 0.0);

      // Activity history recorded in BOTH affected groups
      final g1Acts =
          service.getInitialActivities(setup.g1.id, userId: 'uid_ahas')!;
      final g2Acts =
          service.getInitialActivities(setup.g2.id, userId: 'uid_ahas')!;
      expect(
        g1Acts.where((a) => a.type == GroupActivityType.debtOffset),
        hasLength(1),
      );
      expect(
        g2Acts.where((a) => a.type == GroupActivityType.debtOffset),
        hasLength(1),
      );

      // Pair-only private group remained untouched
      expect(service.getInitialDebts(setup.privateGroup.id)!.single.offsetAmount, 0.0);
    });

    test(
        'marks request outdated and leaves debts unchanged if an affected debt receives a confirmed payment while pending',
        () async {
      final setup = await _seedThreePersonCircle();
      final service = setup.service;

      final proposal = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
        },
      ).single;

      final req = await service.createDebtOffsetRequest(
        proposal: proposal,
        requesterId: 'uid_ahas',
      );

      // Pramod pays Ahas LKR 20 while request is pending
      final payment = await service.requestPayment(
        groupId: setup.g1.id,
        payerId: 'uid_pramod',
        recipientId: 'uid_ahas',
        amount: 20,
      );
      await service.confirmPayment(
        groupId: setup.g1.id,
        paymentId: payment.id,
        userId: 'uid_ahas',
      );

      final result = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_nimsara',
        accept: true,
      );
      expect(result.outcome, DebtOffsetActionOutcome.outdated);
      expect(result.message.toLowerCase(), contains('out of date'));
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      // Recalculating now proposes LKR 50 instead of 70
      final recalculated = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
        },
        pendingRequests: service.getInitialDebtOffsetRequests('uid_ahas')!,
      );
      expect(recalculated.single.offsetAmount, 50.0);
    });
  });

  group('Debt Offset UI end-to-end flow', () {
    testWidgets(
        'Personal debts shows Offset available, sends request, approves via Notifications, updates debts and Activity',
        (tester) async {
      final setup = await _seedThreePersonCircle();
      final service = setup.service;

      final ahasUser = _FakeUser(uid: 'uid_ahas', displayName: 'Ahas Gawwa');
      final nimsaraUser =
          _FakeUser(uid: 'uid_nimsara', displayName: 'Nimsara Navodya');
      final pramodUser =
          _FakeUser(uid: 'uid_pramod', displayName: 'Pramod Perera');
      final auth = _TestAuthService(testUser: ahasUser);
      final reminderService =
          ReminderService(scheduler: _FakeNotificationScheduler());

      // 1. Ahas opens Nimsara's Personal debts details -> sees Offset available card
      await tester.pumpWidget(
        MaterialApp(
          home: PersonDebtDetailScreen(
            otherUserId: 'uid_nimsara',
            initialFirstName: 'Nimsara',
            authService: auth,
            groupService: service,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DebtOffsetProposalCard), findsOneWidget);
      expect(find.text('Offset available'), findsOneWidget);
      expect(
        find.text(
          'No money will be transferred. The debts change only if everyone accepts.',
        ),
        findsOneWidget,
      );
      expect(find.text('Review request'), findsOneWidget);

      // Open confirmation sheet -> Send request
      await tester.tap(find.text('Review request'));
      await tester.pumpAndSettle();
      expect(find.text('Review debt offset'), findsOneWidget);
      expect(find.text('Send request'), findsOneWidget);

      await tester.ensureVisible(find.text('Send request'));
      await tester.tap(find.text('Send request'));
      await tester.pumpAndSettle();

      // Now shows pending card with 1 of 3 approved; debts unchanged
      expect(find.byType(PendingDebtOffsetCard), findsOneWidget);
      expect(find.text('1 of 3 approved · No debts changed yet'), findsOneWidget);

      // 2. Nimsara opens Notifications hub and Accepts -> still waiting on Pramod
      auth.testUser = nimsaraUser;
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('nimsara_home'),
          home: GroupsScreen(
            authService: auth,
            groupService: service,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      expect(find.text('Debt offset requests'), findsOneWidget);
      expect(find.text('Review'), findsOneWidget);

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);

      await tester.ensureVisible(find.text('Accept'));
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      // Debts still open and unchanged after only 1 acceptance
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      // 3. Pramod opens Notifications hub and Accepts -> offset applied atomically!
      auth.testUser = pramodUser;
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('pramod_home'),
          home: GroupsScreen(
            authService: auth,
            groupService: service,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Notifications'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Accept'));
      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      // Check GroupDetailsScreen shows "Settled by debt offset" for Pramod -> Ahas LKR 70
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('g1_details'),
          home: GroupDetailsScreen(
            group: service.getInitialGroup(setup.g1.id)!,
            groupService: service,
            authService: auth,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Settled by debt offset'), findsOneWidget);

      // Check GroupActivityScreen shows "Debt offset applied"
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('g1_activity'),
          home: GroupActivityScreen(
            group: service.getInitialGroup(setup.g1.id)!,
            groupService: service,
            authService: auth,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Debt offset applied'), findsOneWidget);
    });
  });
}
