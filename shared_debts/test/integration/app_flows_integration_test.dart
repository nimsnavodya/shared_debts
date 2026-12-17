import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app/app.dart';
import 'package:shared_debts/features/activity/presentation/group_activity_screen.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';
import 'package:shared_debts/features/personal_debts/presentation/debt_offset_widgets.dart';
import 'package:shared_debts/features/personal_debts/presentation/personal_debts_screen.dart';

import '../helpers/test_fakes.dart';

void main() {
  group('End-to-end integration flows (in-memory service)', () {
    testWidgets(
      'Full group lifecycle: startup -> create group -> invite & join -> add split debt & expense -> request & confirm payment -> activity -> personal debts -> delete group',
      (tester) async {
        tester.view.physicalSize = const Size(412, 892);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = GroupService();
        final scheduler = FakeNotificationScheduler();
        final reminderService = ReminderService(scheduler: scheduler);

        final aliceUser = FakeUser(uid: 'uid_alice', displayName: 'Alice Silva');

        final authController = StreamController<User?>.broadcast();
        addTearDown(authController.close);

        final authService = StreamAuthService(
          streamFactory: () => authController.stream,
          user: aliceUser,
        );

        await tester.pumpWidget(
          SharedDebtsApp(
            initializeApp: () async {},
            authService: authService,
            groupService: service,
            reminderService: reminderService,
          ),
        );
        await tester.pump();
        authController.add(aliceUser);
        await tester.pumpAndSettle();

        expect(find.byType(GroupsScreen), findsOneWidget);

        // 1. Create a Trip group
        await tester.tap(find.text('Create group'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), 'Galle Weekend');
        await tester.tap(find.text('Trip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();

        expect(find.text('Galle Weekend'), findsOneWidget);
        final createdGroup = service.getInitialGroups('uid_alice')!.single;

        // 2. Creator generates invite link/token and Bob joins via service
        final inviteToken = await service.createInvitation(
          groupId: createdGroup.id,
          creatorId: 'uid_alice',
        );
        await service.joinGroupWithToken(
          inviteToken,
          'uid_bob',
          userName: 'Bob Perera',
        );
        await tester.pumpAndSettle();
        expect(find.text('Trip · 2 members'), findsOneWidget);

        // 3. Open GroupDetailsScreen -> add LKR 300 debt (You paid for Bob)
        await tester.tap(find.text('Galle Weekend'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupDetailsScreen), findsOneWidget);

        await tester.tap(find.text('Add debt'));
        await tester.pumpAndSettle();
        final debtAmountField = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextFormField),
            )
            .first;
        await tester.enterText(debtAmountField, '300');
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.text('Add debt'),
              )
              .last,
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('You will receive LKR 300'), findsOneWidget);

        // 4. Add a LKR 200 Trip expense (paid by Alice, split 2 ways -> +100 more)
        await tester.tap(find.text('Add expense'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).at(0), 'Dinner');
        await tester.enterText(find.byType(TextFormField).at(1), '200');
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.text('Add expense'),
              )
              .last,
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('You will receive LKR 400'), findsOneWidget);

        // 5. Bob requests LKR 150 payment -> Alice confirms via GroupDetailsScreen
        await service.requestPayment(
          groupId: createdGroup.id,
          payerId: 'uid_bob',
          recipientId: 'uid_alice',
          amount: 150,
          note: 'Bank transfer',
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Confirm'), 100);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('You will receive LKR 250'), findsOneWidget);

        // 6. Open Activity screen and verify newest-first recorded history
        await tester.tap(find.text('Activity'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupActivityScreen), findsOneWidget);
        expect(find.text('You confirmed a payment'), findsOneWidget);
        expect(find.text('You added a trip expense'), findsOneWidget);

        // 7. Navigate via bottom nav bar to Personal debts & inspect Bob
        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonalDebtsScreen), findsOneWidget);
        expect(find.text('Bob'), findsOneWidget);
        await tester.tap(find.text('Bob'));
        await tester.pumpAndSettle();
        expect(find.text('Bob needs to pay you LKR 250'), findsOneWidget);

        // 8. Re-open group from Personal debts detail & delete as creator
        await tester.scrollUntilVisible(find.text('Galle Weekend'), 200);
        await tester.tap(find.text('Galle Weekend'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupDetailsScreen), findsOneWidget);

        ScaffoldMessenger.of(
          tester.element(find.byType(GroupDetailsScreen)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Group menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete group'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
        await tester.pumpAndSettle();

        expect(find.text('Deleted "Galle Weekend"'), findsOneWidget);
        expect(service.getInitialGroup(createdGroup.id), isNull);
        await tester.tap(find.byTooltip('Groups'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupsScreen), findsOneWidget);
        expect(find.text('Galle Weekend'), findsNothing);
      },
    );

    testWidgets(
      'Three-person circular debt offset end-to-end across Personal debts and Notifications',
      (tester) async {
        tester.view.physicalSize = const Size(412, 892);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = GroupService();
        final reminderService =
            ReminderService(scheduler: NoOpNotificationScheduler());

        final group = await service.createGroup(
          name: 'Circle Trip',
          kind: GroupKind.trip,
          creatorId: 'uid_a',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final tokB = await service.createInvitation(
          groupId: group.id,
          creatorId: 'uid_a',
        );
        await service.joinGroupWithToken(tokB, 'uid_b', userName: 'Bob Silva');
        final tokC = await service.createInvitation(
          groupId: group.id,
          creatorId: 'uid_a',
        );
        await service.joinGroupWithToken(tokC, 'uid_c', userName: 'Carol Perera');

        // A -> B: 100, B -> C: 100, C -> A: 100
        await service.addDebt(
          groupId: group.id,
          debtorId: 'uid_a',
          creditorId: 'uid_b',
          amount: 100,
          creatorId: 'uid_b',
        );
        await service.addDebt(
          groupId: group.id,
          debtorId: 'uid_b',
          creditorId: 'uid_c',
          amount: 100,
          creatorId: 'uid_c',
        );
        await service.addDebt(
          groupId: group.id,
          debtorId: 'uid_c',
          creditorId: 'uid_a',
          amount: 100,
          creatorId: 'uid_a',
        );

        final aUser = FakeUser(uid: 'uid_a', displayName: 'Ahas Gawwa');
        final bUser = FakeUser(uid: 'uid_b', displayName: 'Bob Silva');
        final cUser = FakeUser(uid: 'uid_c', displayName: 'Carol Perera');

        // 1. A navigates from Groups -> Personal debts -> Bob -> sends offset proposal
        await tester.pumpWidget(
          MaterialApp(
            home: GroupsScreen(
              authService: TestAuthService(testUser: aUser),
              groupService: service,
              reminderService: reminderService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bob'));
        await tester.pumpAndSettle();

        expect(find.byType(DebtOffsetProposalCard), findsOneWidget);
        await tester.tap(find.text('Review request'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Send request'));
        await tester.tap(find.text('Send request'));
        await tester.pumpAndSettle();
        expect(find.byType(PendingDebtOffsetCard), findsOneWidget);

        // 2. B accepts via Notifications -> still waiting on C
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('user_b_home'),
            home: GroupsScreen(
              authService: TestAuthService(testUser: bUser),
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
        expect(
          service.getInitialDebts(group.id)!.every((d) => d.status == 'open'),
          isTrue,
        );

        // 3. C accepts via Notifications -> all 3 debts settled by offset!
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('user_c_home'),
            home: GroupsScreen(
              authService: TestAuthService(testUser: cUser),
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

        expect(
          service
              .getInitialDebts(group.id)!
              .every((d) => d.status == 'settled_by_offset'),
          isTrue,
        );
      },
    );
  });
}
