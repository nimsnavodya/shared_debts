import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/models/group_activity.dart';
import 'package:shared_debts/features/activity/presentation/group_activity_screen.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';

import '../helpers/test_fakes.dart';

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

void main() {
  group('GroupActivityScreen & GroupDetailsScreen Activity button', () {
    testWidgets(
        'Activity button on GroupDetailsScreen opens chronological history with profile names',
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

      await service.addExpense(
        groupId: group.id,
        title: 'Lunch',
        amount: 150,
        paidById: 'raw_uid_alice_001',
        participantIds: const ['raw_uid_alice_001', 'raw_uid_bob_002'],
        creatorId: 'raw_uid_alice_001',
      );
      final payment = await service.requestPayment(
        groupId: group.id,
        payerId: 'raw_uid_bob_002',
        recipientId: 'raw_uid_alice_001',
        amount: 80,
      );
      await service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'raw_uid_alice_001',
      );

      final auth = TestAuthService(
        testUser: FakeUser(uid: 'raw_uid_alice_001', displayName: 'Alice'),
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

      expect(find.text('Activity'), findsOneWidget);
      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();

      expect(find.text('Kandy Trip'), findsOneWidget);
      expect(find.text('You confirmed a payment'), findsOneWidget);
      expect(find.text('From Bob'), findsOneWidget);
      expect(find.text('Bob sent a payment request'), findsOneWidget);
      expect(find.text('You added a trip expense'), findsOneWidget);
      expect(find.text('Lunch · Paid by you'), findsOneWidget);
      expect(find.text('Bob joined the group'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('You added a debt'),
        200,
      );
      expect(find.text('You added a debt'), findsOneWidget);
      expect(find.text('Bob needs to pay you'), findsOneWidget);
      expect(find.text('Bus fare'), findsOneWidget);

      await tester.tap(find.text('Bus fare'));
      await tester.pumpAndSettle();
      expect(find.text('Amount: LKR 80'), findsOneWidget);
      expect(find.text('Note: Bus fare'), findsOneWidget);
      Navigator.of(tester.element(find.text('Note: Bus fare'))).pop();
      await tester.pumpAndSettle();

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

      completer.complete(const []);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No activity yet'), findsOneWidget);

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
      expect(find.text('Member added a debt'), findsOneWidget);
      expect(find.text('Coffee'), findsOneWidget);
    });
  });
}
