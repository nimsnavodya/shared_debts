import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/presentation/group_activity_screen.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';
import 'package:shared_debts/features/personal_debts/presentation/debt_offset_widgets.dart';
import 'package:shared_debts/features/personal_debts/presentation/personal_debts_screen.dart';

import '../helpers/test_fakes.dart';

class _CustomGroupsStreamService extends GroupService {
  _CustomGroupsStreamService({required this.groupsStreamFactory});

  final Stream<List<Group>> Function() groupsStreamFactory;

  @override
  List<Group>? getInitialGroups(String userId) => null;

  @override
  Stream<List<Group>> streamGroups(String userId) => groupsStreamFactory();
}

Future<({GroupService service, Group g1, Group g2})>
    _seedThreePersonCircleForWidget() async {
  final service = GroupService();

  final g1 = await service.createGroup(
    name: 'Ella Trip',
    kind: GroupKind.trip,
    creatorId: 'uid_ahas',
    creatorName: 'Ahas Gawwa',
    currency: 'LKR',
  );
  final t1b =
      await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1b, 'uid_nimsara', userName: 'Nimsara Navodya');
  final t1c =
      await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1c, 'uid_pramod', userName: 'Pramod Perera');

  final g2 = await service.createGroup(
    name: 'Hostel',
    kind: GroupKind.shared,
    creatorId: 'uid_nimsara',
    creatorName: 'Nimsara Navodya',
    currency: 'LKR',
  );
  final t2a =
      await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2a, 'uid_ahas', userName: 'Ahas Gawwa');
  final t2c =
      await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2c, 'uid_pramod', userName: 'Pramod Perera');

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

  return (service: service, g1: g1, g2: g2);
}

void main() {
  group('Personal debts UI screens', () {
    testWidgets(
        'GroupsScreen Personal debts tab opens people list, detail screen with offsetting net, separate currencies, simplified group summary cards, and opens original group',
        (tester) async {
      final service = GroupService();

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

      final auth = TestAuthService(
        testUser: FakeUser(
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
              scheduler: FakeNotificationScheduler(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Balances by person across your groups'),
        findsNothing,
      );
      expect(find.byTooltip('Personal debts'), findsOneWidget);
      await tester.tap(find.byTooltip('Personal debts'));
      await tester.pumpAndSettle();

      expect(find.byType(PersonalDebtsScreen), findsOneWidget);
      expect(find.text('Pramod'), findsOneWidget);
      expect(find.text('3 shared groups'), findsOneWidget);
      expect(find.textContaining('Perera'), findsNothing);
      expect(find.textContaining('Ahas'), findsNothing);
      expect(find.textContaining('@'), findsNothing);

      await tester.tap(find.text('Pramod'));
      await tester.pumpAndSettle();
      expect(find.byType(PersonDebtDetailScreen), findsOneWidget);

      expect(find.text('You need to pay Pramod LKR 600'), findsOneWidget);
      expect(find.text('LKR 1000'), findsWidgets);
      expect(find.text('LKR 400'), findsWidgets);

      expect(find.text('Pramod needs to pay you EUR 45'), findsOneWidget);

      expect(
        find.textContaining('This net summary is a read-only overview'),
        findsNothing,
      );
      expect(find.text('Open group'), findsNothing);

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

      expect(find.byTooltip('Open group'), findsWidgets);
      await tester.tap(find.text('Colombo Lunch'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupDetailsScreen), findsOneWidget);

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

      final auth = TestAuthService(
        testUser: FakeUser(uid: 'uid_me', displayName: 'Ahas'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PersonDebtDetailScreen(
            otherUserId: 'uid_pramod',
            initialFirstName: 'Pramod',
            authService: auth,
            groupService: service,
            reminderService: ReminderService(
              scheduler: FakeNotificationScheduler(),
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
      final auth = TestAuthService(
        testUser: FakeUser(uid: 'uid_me', displayName: 'Ahas'),
      );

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

  group('Debt Offset UI end-to-end flow', () {
    testWidgets(
        'Personal debts shows Offset available, sends request, approves via Notifications, updates debts and Activity',
        (tester) async {
      final setup = await _seedThreePersonCircleForWidget();
      final service = setup.service;

      final ahasUser = FakeUser(uid: 'uid_ahas', displayName: 'Ahas Gawwa');
      final nimsaraUser =
          FakeUser(uid: 'uid_nimsara', displayName: 'Nimsara Navodya');
      final pramodUser =
          FakeUser(uid: 'uid_pramod', displayName: 'Pramod Perera');
      var activeUser = ahasUser;
      final auth = TestAuthService(testUser: activeUser);
      // Note: rebuilds use active user directly via fresh TestAuthService
      final reminderService =
          ReminderService(scheduler: FakeNotificationScheduler());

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

      await tester.tap(find.text('Review request'));
      await tester.pumpAndSettle();
      expect(find.text('Review debt offset'), findsOneWidget);
      expect(find.text('Send request'), findsOneWidget);

      await tester.ensureVisible(find.text('Send request'));
      await tester.tap(find.text('Send request'));
      await tester.pumpAndSettle();

      expect(find.byType(PendingDebtOffsetCard), findsOneWidget);
      expect(
        find.text('1 of 3 approved · No debts changed yet'),
        findsOneWidget,
      );

      final nimsaraAuth = TestAuthService(testUser: nimsaraUser);
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('nimsara_home'),
          home: GroupsScreen(
            authService: nimsaraAuth,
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

      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      final pramodAuth = TestAuthService(testUser: pramodUser);
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('pramod_home'),
          home: GroupsScreen(
            authService: pramodAuth,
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

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('g1_details'),
          home: GroupDetailsScreen(
            group: service.getInitialGroup(setup.g1.id)!,
            groupService: service,
            authService: pramodAuth,
            reminderService: reminderService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Settled by debt offset'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('g1_activity'),
          home: GroupActivityScreen(
            group: service.getInitialGroup(setup.g1.id)!,
            groupService: service,
            authService: pramodAuth,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Debt offset applied'), findsOneWidget);
    });
  });
}
