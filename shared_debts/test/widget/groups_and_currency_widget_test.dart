import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app/app.dart';
import 'package:shared_debts/app/theme/app_theme.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/balances_summary_card.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';

import '../helpers/test_fakes.dart';

class _MockGroupService extends GroupService {
  _MockGroupService({this.stream, this.initialGroups});

  final Stream<List<Group>>? stream;
  final List<Group>? initialGroups;

  @override
  List<Group>? getInitialGroups(String userId) => initialGroups;

  @override
  Stream<List<Group>> streamGroups(String userId) {
    if (stream != null) return stream!;
    return super.streamGroups(userId);
  }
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
  testWidgets('Validation error when group name is empty', (tester) async {
    await tester.pumpWidget(const SharedDebtsApp(home: GroupsScreen()));
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a group name'), findsOneWidget);
    expect(find.text('Create a group'), findsOneWidget);
  });

  testWidgets('Create a Shared group', (tester) async {
    await tester.pumpWidget(const SharedDebtsApp(home: GroupsScreen()));
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'Apartment Expenses');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('Create a group'), findsNothing);
    expect(find.text('Apartment Expenses'), findsOneWidget);
    expect(find.text('Shared group · 1 member'), findsOneWidget);
  });

  testWidgets('Create a Trip group', (tester) async {
    await tester.pumpWidget(const SharedDebtsApp(home: GroupsScreen()));
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'Ella Trip');
    await tester.tap(find.text('Trip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('Create a group'), findsNothing);
    expect(find.text('Ella Trip'), findsOneWidget);
    expect(find.text('Trip · 1 member'), findsOneWidget);
  });

  testWidgets('Account button shows Sign out option and triggers signOut', (
    tester,
  ) async {
    bool signOutCalled = false;
    final testAuth = TestAuthService(
      onSignOut: () async {
        signOutCalled = true;
      },
    );

    await tester.pumpWidget(
      MaterialApp(home: GroupsScreen(authService: testAuth)),
    );

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();

    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(signOutCalled, isTrue);
  });

  testWidgets('GroupsScreen shows loading indicator when waiting for stream', (
    tester,
  ) async {
    final completer = Completer<List<Group>>();
    final mockService = _MockGroupService(
      stream: completer.future.asStream(),
      initialGroups: null,
    );

    await tester.pumpWidget(
      MaterialApp(home: GroupsScreen(groupService: mockService)),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    completer.complete([
      const Group(
        id: 'g1',
        name: 'Weekend Getaway',
        kind: GroupKind.trip,
        memberCount: 1,
      ),
    ]);
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Weekend Getaway'), findsOneWidget);
  });

  testWidgets('GroupsScreen shows error state when stream has error', (
    tester,
  ) async {
    final mockService = _MockGroupService(
      stream: Stream.error('Permission denied or network failure'),
      initialGroups: null,
    );

    await tester.pumpWidget(
      MaterialApp(home: GroupsScreen(groupService: mockService)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed to load groups'), findsOneWidget);
    expect(
      find.textContaining('Permission denied or network failure'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });

  group('GroupsScreen Your balances UI', () {
    testWidgets(
      'shows "No balances yet." when user has no groups or all balances are settled',
      (tester) async {
        final service = GroupService();
        final auth = TestAuthService(
          testUser: FakeUser(uid: 'alice', displayName: 'Alice'),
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

        expect(find.text('Your balances'), findsOneWidget);
        expect(find.text('No balances yet.'), findsOneWidget);

        await service.createGroup(
          name: 'Empty Group',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        await tester.pumpAndSettle();

        expect(find.text('Your balances'), findsOneWidget);
        expect(find.text('No balances yet.'), findsOneWidget);
        expect(find.text('Your groups'), findsOneWidget);
        expect(find.text('Empty Group'), findsOneWidget);
      },
    );

    testWidgets(
      'displays swipeable per-currency pie charts ordered by default currency, hides zero-only currencies, updates live, and fits narrow phones',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = GroupService();
        final auth = TestAuthService(
          testUser: FakeUser(uid: 'alice', displayName: 'Ahas Gawwa'),
        );

        final g1 = await service.createGroup(
          name: 'Lets Go',
          kind: GroupKind.trip,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final tok1 =
            await service.createInvitation(groupId: g1.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok1, 'bob', userName: 'Nimsara');
        await service.addExpense(
          groupId: g1.id,
          title: 'Hotel',
          amount: 28000,
          paidById: 'bob',
          participantIds: const ['alice', 'bob'],
          creatorId: 'bob',
        );

        final g2 = await service.createGroup(
          name: 'Ella Trip',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final tok2 =
            await service.createInvitation(groupId: g2.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok2, 'bob', userName: 'Nimsara');
        await service.addDebt(
          groupId: g2.id,
          debtorId: 'bob',
          creditorId: 'alice',
          amount: 5000,
          creatorId: 'alice',
        );

        final g3 = await service.createGroup(
          name: 'Hawagala Trip',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'EUR',
        );
        final tok3 =
            await service.createInvitation(groupId: g3.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok3, 'bob', userName: 'Nimsara');
        await service.addDebt(
          groupId: g3.id,
          debtorId: 'alice',
          creditorId: 'bob',
          amount: 350,
          creatorId: 'alice',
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

        final balancesTop = tester.getTopLeft(find.text('Your balances')).dy;
        final groupsTop = tester.getTopLeft(find.text('Your groups')).dy;
        expect(balancesTop, lessThan(groupsTop));

        final summarySection = find.byType(BalancesSummarySection);
        BalancePieChartPainter findActivePiePainter() {
          final paints = tester.widgetList<CustomPaint>(
            find.descendant(
              of: summarySection,
              matching: find.byWidgetPredicate(
                (w) => w is CustomPaint && w.painter is BalancePieChartPainter,
              ),
            ),
          );
          return paints.single.painter! as BalancePieChartPainter;
        }

        expect(
          find.descendant(of: summarySection, matching: find.text('LKR')),
          findsOneWidget,
        );
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('You need to pay'), findsOneWidget);
        expect(find.text('You will receive'), findsOneWidget);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('LKR 5000'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'LKR balance chart: You need to pay LKR 14000, You will receive LKR 5000',
          ),
          findsOneWidget,
        );

        final lkrPainter = findActivePiePainter();
        expect(lkrPainter.payFraction, closeTo(14000 / 19000, 0.0001));
        expect(lkrPainter.receiveFraction, closeTo(5000 / 19000, 0.0001));
        expect(lkrPainter.payColor, AppColors.ink);
        expect(lkrPainter.receiveColor, AppColors.hint);
        expect(lkrPainter.payColor, isNot(AppColors.negative));
        expect(lkrPainter.receiveColor, isNot(AppColors.positive));
        expect(
          tester.widget<Text>(find.text('LKR 14000')).style?.color,
          AppColors.ink,
        );
        expect(
          tester.widget<Text>(find.text('LKR 5000')).style?.color,
          AppColors.ink,
        );

        await tester.drag(find.byType(PageView), const Offset(-250, 0));
        await tester.pumpAndSettle();

        expect(find.text('2 of 2'), findsOneWidget);
        expect(find.text('EUR 350'), findsOneWidget);
        expect(find.text('EUR 0'), findsOneWidget);
        expect(find.text('LKR 14000'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'EUR balance chart: You need to pay EUR 350, You will receive EUR 0',
          ),
          findsOneWidget,
        );
        final eurPainter = findActivePiePainter();
        expect(eurPainter.payFraction, 1.0);
        expect(eurPainter.receiveFraction, 0.0);

        await service.setDefaultCurrency(userId: 'alice', currency: 'EUR');
        await tester.pumpAndSettle();
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('EUR 350'), findsOneWidget);
        expect(find.text('LKR 14000'), findsNothing);

        await service.setDefaultCurrency(userId: 'alice', currency: 'AUD');
        await tester.pumpAndSettle();
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);

        await service.setGroupCurrency(
          groupId: g3.id,
          userId: 'alice',
          currency: 'USD',
        );
        await tester.pumpAndSettle();
        await tester.drag(find.byType(PageView), const Offset(-250, 0));
        await tester.pumpAndSettle();

        expect(find.text('2 of 2'), findsOneWidget);
        expect(find.text('USD 350'), findsOneWidget);
        expect(find.text('USD 0'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);

        final pay = await service.requestPayment(
          groupId: g3.id,
          payerId: 'alice',
          recipientId: 'bob',
          amount: 350,
        );
        await service.confirmPayment(
          groupId: g3.id,
          paymentId: pay.id,
          userId: 'bob',
        );
        await tester.pumpAndSettle();

        expect(find.text('USD 350'), findsNothing);
        expect(find.text('USD 0'), findsNothing);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('1 of 2'), findsNothing);
        expect(find.text('2 of 2'), findsNothing);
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

        final auth = TestAuthService(
          testUser: FakeUser(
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
                scheduler: FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Currency not set'), findsNothing);
        expect(find.text('Choose currency'), findsNothing);
        expect(find.text('LKR'), findsOneWidget);

        expect(
          find.descendant(
            of: find.byType(CircleAvatar),
            matching: find.text('A'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        expect(find.text('Default currency (LKR)'), findsOneWidget);

        await tester.tap(find.text('Default currency (LKR)'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD — US Dollar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(await service.getDefaultCurrency('alice'), 'USD');

        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        expect(find.text('Default currency (USD)'), findsOneWidget);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Create a group'));
        await tester.pumpAndSettle();
        expect(find.text('Currency: USD (your default)'), findsOneWidget);

        await tester.enterText(find.byType(TextFormField), 'Euro Vacation');
        await tester.tap(find.text('Create'));
        await tester.pumpAndSettle();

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

        await service.setDefaultCurrency(userId: 'bob', currency: 'EUR');

        final aliceAuth = TestAuthService(
          testUser: FakeUser(uid: 'alice', displayName: 'Alice'),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: GroupDetailsScreen(
              group: service.getInitialGroup(legacyTrip.id)!,
              groupService: service,
              authService: aliceAuth,
              reminderService: ReminderService(
                scheduler: FakeNotificationScheduler(),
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

        expect(find.text('USD'), findsOneWidget);
        expect(find.bySemanticsLabel('You will receive USD 160'), findsOneWidget);
        expect(find.bySemanticsLabel('Bob needs to pay USD 160'), findsOneWidget);
        expect(find.text('Bob needs to pay you — USD 160'), findsOneWidget);
        expect(find.text('Bob → You: USD 25'), findsOneWidget);
        expect(find.text('USD 200'), findsOneWidget);

        await tester.tap(find.text('Activity'));
        await tester.pumpAndSettle();
        expect(find.text('USD 25'), findsOneWidget);
        expect(find.text('USD 40'), findsWidgets);
        expect(find.text('USD 200'), findsOneWidget);

        final bobAuth = TestAuthService(
          testUser: FakeUser(uid: 'bob', displayName: 'Bob'),
        );
        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('bob_group_view'),
            home: GroupDetailsScreen(
              group: service.getInitialGroup(legacyTrip.id)!,
              groupService: service,
              authService: bobAuth,
              reminderService: ReminderService(
                scheduler: FakeNotificationScheduler(),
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

      final bobAuth = TestAuthService(
        testUser: FakeUser(uid: 'bob', displayName: 'Bob'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GroupDetailsScreen(
            group: service.getInitialGroup(group.id)!,
            groupService: service,
            authService: bobAuth,
            reminderService: ReminderService(
              scheduler: FakeNotificationScheduler(),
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
      final scheduler = FakeNotificationScheduler();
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

      final aliceAuth = TestAuthService(
        testUser: FakeUser(uid: 'alice', displayName: 'Alice'),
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

      await tester.tap(find.text('Ella Trip'));
      await tester.pumpAndSettle();
      expect(find.byType(GroupDetailsScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Group menu'));
      await tester.pumpAndSettle();
      expect(find.text('Delete group'), findsOneWidget);

      await tester.tap(find.text('Delete group'));
      await tester.pumpAndSettle();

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

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(service.getInitialGroup(g1.id), isNotNull);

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
      final aliceAuth = TestAuthService(
        testUser: FakeUser(uid: 'alice', displayName: 'Alice'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GroupsScreen(
            authService: aliceAuth,
            groupService: service,
            reminderService: ReminderService(
              scheduler: FakeNotificationScheduler(),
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

      await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining('Temporary network error'),
        findsOneWidget,
      );
      expect(find.text('Deleted "Retry Trip"'), findsNothing);
      expect(service.getInitialGroup(group.id), isNotNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
      await tester.pumpAndSettle();

      expect(find.byType(GroupsScreen), findsOneWidget);
      expect(find.text('Retry Trip'), findsNothing);
      expect(find.text('Deleted "Retry Trip"'), findsOneWidget);
    });
  });
}
