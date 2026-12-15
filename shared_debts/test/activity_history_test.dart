import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/group_activity.dart';
import 'package:shared_debts/models/payment.dart';
import 'package:shared_debts/models/trip_expense.dart';
import 'package:shared_debts/screens/group_activity_screen.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/utils/formatters.dart';

void main() {
  group('GroupActivity model & timeline ordering', () {
    test('builds chronological timeline newest first and deduplicates recorded items', () {
      final t1 = DateTime(2026, 12, 10, 9, 0);
      final t2 = DateTime(2026, 12, 11, 10, 0);
      final t3 = DateTime(2026, 12, 12, 11, 0);
      final t4 = DateTime(2026, 12, 13, 12, 0);
      final t5 = DateTime(2026, 12, 14, 13, 0);
      final t6 = DateTime(2026, 12, 15, 14, 0);

      // Legacy debt (no recorded activity)
      final legacyDebt = Debt(
        id: 'debt_legacy',
        groupId: 'g1',
        debtorId: 'u2',
        creditorId: 'u1',
        amount: 60,
        note: 'Tickets',
        creatorId: 'u1',
        createdAt: t1,
      );

      // Recorded debt + source debt (must NOT duplicate)
      final newDebt = Debt(
        id: 'debt_new',
        groupId: 'g1',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 45,
        creatorId: 'u1',
        createdAt: t3,
      );
      final recordedDebtActivity = GroupActivity(
        id: GroupActivity.documentId(GroupActivityType.debtAdded, 'debt_new'),
        groupId: 'g1',
        type: GroupActivityType.debtAdded,
        actorId: 'u1',
        actorName: 'Nimsara',
        recordId: 'debt_new',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 45,
        createdAt: t3,
      );

      // Legacy trip expense
      final legacyExpense = TripExpense(
        id: 'exp_legacy',
        groupId: 'g1',
        title: 'Hotel',
        amount: 200,
        paidById: 'u1',
        participantIds: const ['u1', 'u2'],
        shares: const {'u1': 100, 'u2': 100},
        creatorId: 'u1',
        createdAt: t2,
      );

      // Legacy confirmed payment -> yields paymentRequested (t4) + paymentConfirmed (t5)
      final legacyPayment = Payment(
        id: 'pay_legacy',
        groupId: 'g1',
        payerId: 'u2',
        recipientId: 'u1',
        amount: 50,
        status: 'confirmed',
        createdBy: 'u2',
        createdAt: t4,
        confirmedBy: 'u1',
        confirmedAt: t5,
      );

      // Recorded member join (newest: t6)
      final memberJoin = GroupActivity(
        id: GroupActivity.documentId(GroupActivityType.memberJoined, 'tok_1'),
        groupId: 'g1',
        type: GroupActivityType.memberJoined,
        actorId: 'u3',
        actorName: 'Amaya',
        recordId: 'tok_1',
        createdAt: t6,
      );

      final timeline = GroupActivity.buildTimeline(
        recordedActivities: [recordedDebtActivity, memberJoin],
        debts: [legacyDebt, newDebt],
        expenses: [legacyExpense],
        payments: [legacyPayment],
      );

      // Should have 6 unique events (newDebt deduplicated)
      expect(timeline.length, 6);
      expect(
        timeline.map((e) => e.type).toList(),
        [
          GroupActivityType.memberJoined, // t6
          GroupActivityType.paymentConfirmed, // t5
          GroupActivityType.paymentRequested, // t4
          GroupActivityType.debtAdded, // t3 (recorded)
          GroupActivityType.expenseAdded, // t2 (backfilled)
          GroupActivityType.debtAdded, // t1 (backfilled)
        ],
      );

      // Recorded activity kept its actorName instead of being replaced by backfilled version
      expect(timeline[3].actorName, 'Nimsara');
      expect(timeline[3].isBackfilled, isFalse);
      expect(timeline[5].isBackfilled, isTrue);
    });

    test('same-millisecond payment confirmation sorts above request and null timestamps sort last', () {
      final sameTime = DateTime(2026, 12, 15, 10, 0);
      final payment = Payment(
        id: 'p1',
        groupId: 'g1',
        payerId: 'u1',
        recipientId: 'u2',
        amount: 25,
        status: 'confirmed',
        createdBy: 'u1',
        createdAt: sameTime,
        confirmedBy: 'u2',
        confirmedAt: sameTime,
      );
      final timelessDebt = Debt(
        id: 'd_old',
        groupId: 'g1',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 10,
        creatorId: 'u1',
        createdAt: null,
      );

      final timeline = GroupActivity.buildTimeline(
        debts: [timelessDebt],
        payments: [payment],
      );

      expect(timeline.length, 3);
      expect(timeline[0].type, GroupActivityType.paymentConfirmed);
      expect(timeline[1].type, GroupActivityType.paymentRequested);
      expect(timeline[2].type, GroupActivityType.debtAdded);
      expect(timeline[2].createdAt, isNull);
    });

    test('unsupported edit/delete activity types are ignored by fromMap', () {
      expect(
        GroupActivity.fromMap('a1', {
          'groupId': 'g1',
          'type': 'debt_edited',
          'actorId': 'u1',
          'recordId': 'd1',
        }),
        isNull,
      );
      expect(
        GroupActivity.fromMap('a2', {
          'groupId': 'g1',
          'type': 'debt_deleted',
          'actorId': 'u1',
          'recordId': 'd1',
        }),
        isNull,
      );
      expect(
        GroupActivity.fromMap('a3', {
          'groupId': 'g1',
          'type': 'expense_deleted',
          'actorId': 'u1',
          'recordId': 'e1',
        }),
        isNull,
      );
    });
  });

  group('GroupService activity recording & access control', () {
    test('records all 6 supported activity types alongside valid actions', () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.trip,
        creatorId: 'uid_nimsara_999',
        creatorName: 'Nimsara',
      );

      // Creator group creation does NOT invent a member_joined event
      expect(
        await service.fetchActivitiesOnce(group.id, userId: 'uid_nimsara_999'),
        isEmpty,
      );

      // 1. Member joins
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'uid_nimsara_999',
      );
      await service.joinGroupWithToken(
        token,
        'uid_kasun_888',
        userName: 'Kasun',
      );

      // 2. Debt added
      await service.addDebt(
        groupId: group.id,
        debtorId: 'uid_kasun_888',
        creditorId: 'uid_nimsara_999',
        amount: 120,
        note: 'Train tickets',
        creatorId: 'uid_nimsara_999',
        actorName: 'Nimsara',
      );

      // 3. Trip expense added
      await service.addExpense(
        groupId: group.id,
        title: 'Cabins',
        amount: 300,
        paidById: 'uid_nimsara_999',
        participantIds: const ['uid_nimsara_999', 'uid_kasun_888'],
        creatorId: 'uid_nimsara_999',
        actorName: 'Nimsara',
      );

      // 4. Payment request sent + 5. Payment confirmed
      final p1 = await service.requestPayment(
        groupId: group.id,
        payerId: 'uid_kasun_888',
        recipientId: 'uid_nimsara_999',
        amount: 100,
        actorName: 'Kasun',
      );
      await service.confirmPayment(
        groupId: group.id,
        paymentId: p1.id,
        userId: 'uid_nimsara_999',
        actorName: 'Nimsara',
      );

      // 6. Second payment request sent + cancelled
      final p2 = await service.requestPayment(
        groupId: group.id,
        payerId: 'uid_kasun_888',
        recipientId: 'uid_nimsara_999',
        amount: 50,
        actorName: 'Kasun',
      );
      await service.cancelPayment(
        groupId: group.id,
        paymentId: p2.id,
        userId: 'uid_kasun_888',
        actorName: 'Kasun',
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

    test('failed or unauthorized actions do not create activity records', () async {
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
      expect(initialCount, 1); // Only Bob joining

      // Invalid debt (non-positive) -> fails, no activity added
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

      // Non-member trying to add debt -> fails, no activity added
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

      // Adding trip expense to a shared group -> fails, no activity added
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

      // Invalid invitation join -> fails, no activity added
      await expectLater(
        () => service.joinGroupWithToken('INVALID_TOKEN', 'user_c'),
        throwsException,
      );

      // Valid payment request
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

      // Unauthorized confirm by payer -> fails, no activity added
      await expectLater(
        () => service.confirmPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'user_a',
        ),
        throwsException,
      );

      // Unauthorized cancel by recipient -> fails, no activity added
      await expectLater(
        () => service.cancelPayment(
          groupId: group.id,
          paymentId: payment.id,
          userId: 'user_b',
        ),
        throwsException,
      );

      // Still only 2 activities (Bob joined + payment requested)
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

  group('Profile name formatting (no raw UIDs)', () {
    test('uses available profile names and clear fallbacks without exposing raw UIDs', () {
      const group = Group(
        id: 'g1',
        name: 'Friends',
        kind: GroupKind.shared,
        memberCount: 3,
        creatorId: 'firebase_uid_creator_12345',
        memberIds: [
          'firebase_uid_creator_12345',
          'firebase_uid_member2_67890',
          'firebase_uid_member3_abcde',
        ],
        memberNames: {
          'firebase_uid_member2_67890': 'Kasun',
        },
      );

      // Stored profile name
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member2_67890',
          group: group,
        ),
        'Kasun',
      );

      // Fallback to activity-captured name
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member3_abcde',
          group: group,
          fallbackName: 'Amaya',
        ),
        'Amaya',
      );

      // Fallback when no profile name exists for creator or indexed member
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_creator_12345',
          group: group,
        ),
        'Creator',
      );
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member3_abcde',
          group: group,
        ),
        'Member 3',
      );

      // Unknown / former member never shows raw UID or UID prefix
      final unknownLabel = formatMemberLabel(
        memberId: 'xYz987654321secretUid',
        group: group,
      );
      expect(unknownLabel, 'Group member');
      expect(unknownLabel.contains('xYz987'), isFalse);
    });
  });

  group('GroupActivityScreen & GroupDetailsScreen Activity button', () {
    testWidgets('Activity button on GroupDetailsScreen opens chronological history with profile names',
        (tester) async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Kandy Trip',
        kind: GroupKind.trip,
        creatorId: 'raw_uid_alice_001',
        creatorName: 'Alice',
      );
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'raw_uid_alice_001',
      );
      await service.joinGroupWithToken(
        token,
        'raw_uid_bob_002',
        userName: 'Bob',
      );

      // Seed a legacy debt created before activity logging existed
      service.seedLegacyRecordsForTest(
        groupId: group.id,
        debts: [
          Debt(
            id: 'legacy_d1',
            groupId: group.id,
            debtorId: 'raw_uid_bob_002',
            creditorId: 'raw_uid_alice_001',
            amount: 80,
            note: 'Bus fare',
            creatorId: 'raw_uid_alice_001',
            createdAt: DateTime(2026, 12, 10, 8, 30),
          ),
        ],
      );

      // Add a trip expense and payment request + confirmation
      await service.addExpense(
        groupId: group.id,
        title: 'Lunch',
        amount: 150,
        paidById: 'raw_uid_alice_001',
        participantIds: const ['raw_uid_alice_001', 'raw_uid_bob_002'],
        creatorId: 'raw_uid_alice_001',
        actorName: 'Alice',
      );
      final payment = await service.requestPayment(
        groupId: group.id,
        payerId: 'raw_uid_bob_002',
        recipientId: 'raw_uid_alice_001',
        amount: 80,
        actorName: 'Bob',
      );
      await service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'raw_uid_alice_001',
        actorName: 'Alice',
      );

      final auth = _TestAuthService(
        testUser: _FakeUser(uid: 'raw_uid_alice_001', displayName: 'Alice'),
      );

      final latestGroup = service.getInitialGroup(group.id)!;

      await tester.pumpWidget(
        MaterialApp(
          home: GroupDetailsScreen(
            group: latestGroup,
            groupService: service,
            authService: auth,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Activity button on GroupDetailsScreen
      expect(find.text('Activity'), findsOneWidget);
      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();

      // Verify Activity screen opened with activities
      expect(find.text('Kandy Trip'), findsOneWidget);
      expect(find.text('Alice (You) confirmed a payment'), findsOneWidget);
      expect(find.text('From Bob'), findsOneWidget);
      expect(find.text('Bob sent a payment request'), findsOneWidget);
      expect(find.text('Alice (You) added a trip expense'), findsOneWidget);
      expect(find.textContaining('Lunch'), findsOneWidget);
      expect(find.text('Bob joined the group'), findsOneWidget);

      // Scroll down to verify older backfilled debt also appears
      await tester.scrollUntilVisible(
        find.text('Alice (You) added a debt'),
        200,
      );
      expect(find.text('Alice (You) added a debt'), findsOneWidget);
      expect(find.text('Bob owes Alice (You)'), findsOneWidget);
      expect(find.text('Bus fare'), findsOneWidget);

      // Raw UIDs must NEVER appear anywhere
      expect(find.textContaining('raw_uid_alice_001'), findsNothing);
      expect(find.textContaining('raw_uid_bob_002'), findsNothing);
    });

    testWidgets('GroupActivityScreen shows loading, empty, and error states',
        (tester) async {
      const group = Group(
        id: 'g_states',
        name: 'Test Group',
        kind: GroupKind.shared,
        memberCount: 1,
        creatorId: 'u1',
        memberIds: ['u1'],
      );

      // 1. Loading state
      final completer = Completer<List<GroupActivity>>();
      final loadingService = _MockActivityGroupService(
        activityStream: completer.future.asStream(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GroupActivityScreen(
            group: group,
            groupService: loadingService,
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Complete with empty list -> Empty state
      completer.complete(const []);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No activity yet'), findsOneWidget);

      // 2. Error state
      final errorService = _MockActivityGroupService(
        activityStream: Stream.error('Permission denied'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GroupActivityScreen(
            group: group,
            groupService: errorService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Failed to load activity history'), findsOneWidget);
      expect(find.textContaining('Permission denied'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // 3. Fallback when only activities subcollection rules are not published yet
      final fallbackService = _MockActivityGroupService(
        activityStream: Stream.error(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
            message: 'Missing or insufficient permissions.',
          ),
        ),
      );
      fallbackService.seedLegacyRecordsForTest(
        groupId: group.id,
        debts: [
          Debt(
            id: 'd_fallback',
            groupId: group.id,
            debtorId: 'u1',
            creditorId: 'u2',
            amount: 35,
            note: 'Coffee',
            creatorId: 'u1',
            createdAt: DateTime(2026, 12, 14, 9, 0),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: GroupActivityScreen(
            group: group,
            groupService: fallbackService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Showing history from existing records'),
        findsOneWidget,
      );
      expect(find.text('Creator added a debt'), findsOneWidget);
      expect(find.text('Coffee'), findsOneWidget);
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

class _MockActivityGroupService extends GroupService {
  _MockActivityGroupService({required this.activityStream});

  final Stream<List<GroupActivity>> activityStream;

  @override
  List<GroupActivity>? getInitialActivities(String groupId, {String? userId}) =>
      null;

  @override
  Stream<List<GroupActivity>> streamActivities(
    String groupId, {
    String? userId,
  }) =>
      activityStream;
}
