import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/reminder_settings.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/theme/app_theme.dart';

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
  List<UserInfo> get providerData => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationScheduler implements NotificationScheduler {
  final List<int> cancelledIds = [];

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
  Future<void> cancelReminder(int id) async {
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAll() async {}
}

class _ControllableDeleteGroupService extends GroupService {
  Completer<void>? pendingDelete;
  int failNextDeleteCount = 0;

  @override
  Future<void> deleteGroup({
    required String groupId,
    required String userId,
  }) async {
    if (pendingDelete != null) {
      await pendingDelete!.future;
    }
    if (failNextDeleteCount > 0) {
      failNextDeleteCount--;
      throw Exception('Temporary network error');
    }
    return super.deleteGroup(groupId: groupId, userId: userId);
  }
}

void main() {
  group('GroupService.deleteGroup', () {
    test(
        'allows only creator to delete group and all related records while preserving other groups and personal settings',
        () async {
      final service = GroupService();

      // Personal settings for creator Alice
      await service.setDefaultCurrency(userId: 'alice', currency: 'EUR');
      await service.saveReminderSettings(
        userId: 'alice',
        settings: const ReminderSettings(enabled: true, intervalDays: 7),
      );

      // Group 1 (creator: alice) with debts, payments, expenses, activities, and unused invite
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

      // Group 2 (other group that must remain untouched)
      final g2 = await service.createGroup(
        name: 'House Bills',
        kind: GroupKind.shared,
        creatorId: 'alice',
        creatorName: 'Alice',
      );

      // Non-creator member Bob and outsider CANNOT delete g1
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

      // Creator Alice deletes g1
      await service.deleteGroup(groupId: g1.id, userId: 'alice');

      // Group 1 and all related records are gone
      expect(service.getInitialGroup(g1.id), isNull);
      expect(service.getInitialDebts(g1.id), isEmpty);
      expect(service.getInitialPayments(g1.id), isEmpty);
      expect(service.getInitialExpenses(g1.id), isEmpty);
      await expectLater(
        () => service.joinGroupWithToken(unusedInvite, 'charlie'),
        throwsException,
      );

      // Group 2 and Alice's personal settings are completely untouched
      expect(service.getInitialGroup(g2.id), isNotNull);
      expect(await service.getDefaultCurrency('alice'), 'EUR');
      final reminder = await service.getReminderSettings('alice');
      expect(reminder.enabled, isTrue);
      expect(reminder.intervalDays, 7);
    });
  });

  group('Delete group UI flow', () {
    testWidgets('hides Delete group menu from non-creator members',
        (tester) async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.trip,
        creatorId: 'alice',
        creatorName: 'Alice',
      );
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(token, 'bob', userName: 'Bob');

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

      expect(find.byTooltip('Group menu'), findsNothing);
      expect(find.text('Delete group'), findsNothing);
    });

    testWidgets(
        'creator sees Delete group menu, confirms dialog with progress, returns to GroupsScreen, and sees success message',
        (tester) async {
      final service = _ControllableDeleteGroupService();
      final scheduler = _FakeNotificationScheduler();
      final reminderService = ReminderService(scheduler: scheduler);

      final g1 = await service.createGroup(
        name: 'Ella Trip',
        kind: GroupKind.trip,
        creatorId: 'alice',
        creatorName: 'Alice',
      );
      await service.createGroup(
        name: 'Keep Me',
        kind: GroupKind.shared,
        creatorId: 'alice',
        creatorName: 'Alice',
      );

      final aliceAuth = _TestAuthService(
        testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GroupsScreen(
            authService: aliceAuth,
            groupService: service,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Ella Trip
      await tester.tap(find.text('Ella Trip'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupDetailsScreen), findsOneWidget);

      // Open Group menu -> tap Delete group
      await tester.tap(find.byTooltip('Group menu'));
      await tester.pumpAndSettle();
      expect(find.text('Delete group'), findsOneWidget);

      await tester.tap(find.text('Delete group'));
      await tester.pumpAndSettle();

      // Exact required confirmation message and buttons
      expect(
        find.text(
          'Delete Ella Trip for everyone? This removes the group, debts, '
          'payments, expenses, activity history, and invitation links. '
          'This cannot be undone.',
        ),
        findsOneWidget,
      );
      expect(find.text('Cancel'), findsOneWidget);

      final deleteButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Delete group'),
      );
      expect(
        deleteButton.style?.backgroundColor?.resolve({}),
        AppColors.negative,
      );

      // Tapping Cancel keeps the group intact
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.getInitialGroup(g1.id), isNotNull);

      // Re-open Delete group and hold deletion mid-flight to verify progress indicator
      final completer = Completer<void>();
      service.pendingDelete = completer;

      await tester.tap(find.byTooltip('Group menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete group'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
      await tester.pump();

      expect(
        find.text('Deleting group and related records...'),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Finish deletion -> returns to GroupsScreen with success message
      completer.complete();
      await tester.pumpAndSettle();

      expect(find.byType(GroupsScreen), findsOneWidget);
      expect(find.text('Ella Trip'), findsNothing);
      expect(find.text('Keep Me'), findsOneWidget);
      expect(find.text('Deleted "Ella Trip"'), findsOneWidget);
      expect(
        scheduler.cancelledIds,
        contains(ReminderService.notificationIdForGroup(g1.id)),
      );
    });

    testWidgets(
        'keeps dialog open with error and allows retry if deletion fails',
        (tester) async {
      final service = _ControllableDeleteGroupService()
        ..failNextDeleteCount = 1;
      final group = await service.createGroup(
        name: 'Retry Trip',
        kind: GroupKind.shared,
        creatorId: 'alice',
        creatorName: 'Alice',
      );
      final aliceAuth = _TestAuthService(
        testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GroupsScreen(
            authService: aliceAuth,
            groupService: service,
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Retry Trip'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Group menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete group'));
      await tester.pumpAndSettle();

      // First attempt fails -> stays on dialog, shows error, group NOT removed
      await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining('Temporary network error'),
        findsOneWidget,
      );
      expect(find.text('Deleted "Retry Trip"'), findsNothing);
      expect(service.getInitialGroup(group.id), isNotNull);

      // Retry succeeds -> closes dialog, returns to GroupsScreen, shows success
      await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
      await tester.pumpAndSettle();

      expect(find.byType(GroupsScreen), findsOneWidget);
      expect(find.text('Retry Trip'), findsNothing);
      expect(find.text('Deleted "Retry Trip"'), findsOneWidget);
    });
  });
}
