import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/models/group_activity.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';

import '../helpers/test_fakes.dart';

class _FailingAddDebtsGroupService extends GroupService {
  @override
  Future<List<Debt>> addDebts({
    required String groupId,
    required String creditorId,
    required List<String> debtorIds,
    required double totalAmount,
    String? currency,
    String? note,
    required String creatorId,
    String? submissionId,
    bool isRetry = false,
  }) async {
    throw Exception('Network unavailable');
  }
}

class _StallingThenSucceedingAddDebtsService extends GroupService {
  int addDebtsCalls = 0;
  final List<String?> recordedSubmissionIds = [];
  final List<bool> recordedIsRetry = [];

  @override
  Future<List<Debt>> addDebts({
    required String groupId,
    required String creditorId,
    required List<String> debtorIds,
    required double totalAmount,
    String? currency,
    String? note,
    required String creatorId,
    String? submissionId,
    bool isRetry = false,
  }) async {
    addDebtsCalls++;
    recordedSubmissionIds.add(submissionId);
    recordedIsRetry.add(isRetry);
    if (addDebtsCalls == 1) {
      return Completer<List<Debt>>().future;
    }
    return super.addDebts(
      groupId: groupId,
      creditorId: creditorId,
      debtorIds: debtorIds,
      totalAmount: totalAmount,
      currency: currency,
      note: note,
      creatorId: creatorId,
      submissionId: submissionId,
      isRetry: isRetry,
    );
  }
}

class _UnavailableThenSucceedingAddDebtsService extends GroupService {
  int addDebtsCalls = 0;
  final List<String?> recordedSubmissionIds = [];
  final List<bool> recordedIsRetry = [];

  @override
  Future<List<Debt>> addDebts({
    required String groupId,
    required String creditorId,
    required List<String> debtorIds,
    required double totalAmount,
    String? currency,
    String? note,
    required String creatorId,
    String? submissionId,
    bool isRetry = false,
  }) async {
    addDebtsCalls++;
    recordedSubmissionIds.add(submissionId);
    recordedIsRetry.add(isRetry);
    if (addDebtsCalls == 1) {
      throw Exception(
        GroupService.formatFirestoreError(
          FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
            message:
                'Failed to get document from server. (However, this document does exist in the local cache. Run again without setting source to SERVER to retrieve the cached document.)',
          ),
          stage: 'checking group',
        ),
      );
    }
    return super.addDebts(
      groupId: groupId,
      creditorId: creditorId,
      debtorIds: debtorIds,
      totalAmount: totalAmount,
      currency: currency,
      note: note,
      creatorId: creatorId,
      submissionId: submissionId,
      isRetry: isRetry,
    );
  }
}

void main() {
  testWidgets(
      'Tapping a group opens its details page and shows debts and balances',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Weekend Trip',
      kind: GroupKind.trip,
      creatorId: 'guest_user',
      creatorName: 'Ahas Gawwa',
    );
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'guest_user',
    );
    await service.joinGroupWithToken(
      token,
      'friend_456',
      userName: 'Nimsara Navodya',
    );

    await service.addDebt(
      groupId: group.id,
      debtorId: 'guest_user',
      creditorId: 'friend_456',
      amount: 40.0,
      note: 'Gas',
      creatorId: 'guest_user',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupsScreen(groupService: service),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Weekend Trip'));
    await tester.pumpAndSettle();

    expect(find.text('Member Balances'), findsOneWidget);
    expect(find.bySemanticsLabel('Ahas needs to pay LKR 40'), findsOneWidget);
    expect(find.bySemanticsLabel('Nimsara will receive LKR 40'), findsOneWidget);
    expect(find.text('Debts'), findsOneWidget);
    expect(find.text('Gas'), findsOneWidget);
    expect(find.text('LKR 40'), findsWidgets);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Add debt'), findsWidgets);

    expect(find.textContaining('guest_user'), findsNothing);
    expect(find.textContaining('friend_456'), findsNothing);
    expect(find.textContaining('Gawwa'), findsNothing);
    expect(find.textContaining('Navodya'), findsNothing);
    expect(find.text('Suggested payments'), findsOneWidget);
    expect(find.text('Ahas needs to pay Nimsara — LKR 40'), findsOneWidget);
  });

  testWidgets(
      'Payer sends I paid request and Recipient confirms on GroupDetailsScreen',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Dinner',
      kind: GroupKind.shared,
      creatorId: 'user_a',
    );
    final token =
        await service.createInvitation(groupId: group.id, creatorId: 'user_a');
    await service.joinGroupWithToken(token, 'user_b');

    final updatedGroup = Group(
      id: group.id,
      name: group.name,
      kind: group.kind,
      memberCount: 2,
      creatorId: 'user_a',
      memberIds: const ['user_a', 'user_b'],
    );

    await service.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 400.0,
      creatorId: 'user_a',
    );

    final payerAuth = TestAuthService(
      testUser: FakeUser(uid: 'user_a', displayName: 'Nimsara'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: updatedGroup,
          groupService: service,
          authService: payerAuth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Suggested payments'), findsOneWidget);
    expect(find.text('You need to pay Member — LKR 400'), findsOneWidget);
    expect(find.text('I paid'), findsOneWidget);

    await tester.tap(find.text('I paid'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, '150');
    await tester.tap(find.text('Send request'));
    await tester.pumpAndSettle();

    expect(find.text('Pending requests'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
    expect(find.bySemanticsLabel('You need to pay LKR 400'), findsOneWidget);
    expect(find.bySemanticsLabel('Member will receive LKR 400'), findsOneWidget);

    final recipientAuth = TestAuthService(
      testUser: FakeUser(uid: 'user_b', displayName: 'Friend'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: updatedGroup,
          groupService: service,
          authService: recipientAuth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Confirm'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -140));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(find.text('Payment history'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.bySemanticsLabel('Nimsara needs to pay LKR 250'), findsOneWidget);
    expect(find.bySemanticsLabel('You will receive LKR 250'), findsOneWidget);
    expect(find.text('Partial (LKR 250 left)'), findsOneWidget);
  });

  testWidgets('Member can open reminder settings and save custom interval',
      (tester) async {
    final groupService = GroupService();
    final scheduler = FakeNotificationScheduler();
    final reminderService = ReminderService(scheduler: scheduler);
    final auth = TestAuthService(
      testUser: FakeUser(uid: 'user_a', displayName: 'Nimsara'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupsScreen(
          authService: auth,
          groupService: groupService,
          reminderService: reminderService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payment reminders'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Payment reminders'),
      ),
      findsOneWidget,
    );
    expect(find.text('Every 14 days'), findsOneWidget);

    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '10');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await groupService.getReminderSettings('user_a');
    expect(saved.enabled, isTrue);
    expect(saved.intervalDays, 10);
  });

  testWidgets('Trip GroupDetailsScreen lets user add expense with subset share',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Beach Trip',
      kind: GroupKind.trip,
      creatorId: 'A',
      creatorName: 'Nimsara Navodya',
    );
    final t1 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t1, 'B', userName: 'Kasun Perera');
    final t2 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t2, 'C', userName: 'Tharindu Silva');

    final tripGroup = service.getInitialGroup(group.id)!;
    final auth = TestAuthService(
      testUser: FakeUser(uid: 'A', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: tripGroup,
          groupService: service,
          authService: auth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Trip expenses'), findsOneWidget);
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'Lunch');
    await tester.enterText(find.byType(TextFormField).at(1), '100');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Tharindu'));
    await tester.pumpAndSettle();
    expect(find.text('Each person pays LKR 50'), findsOneWidget);

    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Add expense'),
          )
          .last,
    );
    await tester.pumpAndSettle();

    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Paid by you · Split 2 ways'), findsOneWidget);
    expect(find.text('You: LKR 50 · Kasun: LKR 50'), findsOneWidget);
    expect(find.bySemanticsLabel('You will receive LKR 50'), findsOneWidget);
    expect(find.bySemanticsLabel('Kasun needs to pay LKR 50'), findsOneWidget);
    expect(find.text('Kasun needs to pay you — LKR 50'), findsOneWidget);
  });

  testWidgets(
      'GroupDetailsScreen uses clear needs-to-pay and will-receive wording on small phones',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = GroupService();
    final group = await service.createGroup(
      name: 'Europe Trip',
      kind: GroupKind.trip,
      creatorId: 'user_me',
      creatorName: 'Ahas Gawwa',
      currency: 'EUR',
    );
    final token1 = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_me',
    );
    await service.joinGroupWithToken(
      token1,
      'user_nimsara',
      userName: 'Nimsara Navodya',
    );
    final token2 = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_me',
    );
    await service.joinGroupWithToken(
      token2,
      'user_carol',
      userName: 'Carol',
    );

    await service.addDebt(
      groupId: group.id,
      debtorId: 'user_me',
      creditorId: 'user_nimsara',
      amount: 350,
      note: 'Train tickets',
      creatorId: 'user_me',
    );
    await service.addDebt(
      groupId: group.id,
      debtorId: 'user_carol',
      creditorId: 'user_nimsara',
      amount: 50,
      note: 'Coffee',
      creatorId: 'user_nimsara',
    );
    await service.addExpense(
      groupId: group.id,
      title: 'Airport shuttle',
      amount: 30,
      paidById: 'user_me',
      participantIds: const ['user_me', 'user_nimsara', 'user_carol'],
      creatorId: 'user_me',
    );

    final latestGroup = service.getInitialGroup(group.id)!;
    final meAuth = TestAuthService(
      testUser: FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: latestGroup,
          groupService: service,
          authService: meAuth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('You need to pay EUR 330'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Nimsara will receive EUR 390'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Carol needs to pay EUR 60'), findsOneWidget);

    expect(find.textContaining('Ahas'), findsNothing);
    expect(find.textContaining('Navodya'), findsNothing);

    expect(
      find.text('You need to pay Nimsara — EUR 330'),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay Nimsara — EUR 60'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(find.text('Airport shuttle'), 200);
    expect(find.text('Paid by you · Split 3 ways'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Coffee'), 200);
    expect(
      find.text('You need to pay Nimsara', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay Nimsara', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(find.text('Train tickets'));
    await tester.pumpAndSettle();
    expect(find.text('Who pays'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('You need to pay Nimsara'),
      ),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.text('Debt details'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();
    expect(find.text('Who paid?'), findsOneWidget);
    expect(find.text('Who needs to pay them back?'), findsOneWidget);
    expect(
      find.text(
        'The total amount will be split equally among the selected members. They will pay the person who paid.',
      ),
      findsOneWidget,
    );
    expect(find.text('Total amount (EUR)'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final nimsaraAuth = TestAuthService(
      testUser: FakeUser(uid: 'user_nimsara', displayName: 'Nimsara Navodya'),
    );
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('nimsara_view'),
        home: GroupDetailsScreen(
          group: latestGroup,
          groupService: service,
          authService: nimsaraAuth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('You will receive EUR 390'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Ahas needs to pay EUR 330'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Carol needs to pay EUR 60'), findsOneWidget);
    expect(find.textContaining('Nimsara'), findsNothing);
    expect(find.textContaining('Gawwa'), findsNothing);
    expect(
      find.text('Ahas needs to pay you — EUR 330'),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay you — EUR 60'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(find.text('Airport shuttle'), 200);
    expect(find.text('Paid by Ahas · Split 3 ways'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Coffee'), 200);
    expect(
      find.text('Ahas needs to pay you', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay you', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets(
      'Add debt dialog splits total equally, prevents payer self-selection, and handles validation',
      (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = GroupService();
    final group = await service.createGroup(
      name: 'Dinner Squad',
      kind: GroupKind.shared,
      creatorId: 'user_me',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    for (final entry in const [
      ('user_bob', 'Bob'),
      ('user_carol', 'Carol'),
      ('user_dave', 'Dave'),
    ]) {
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'user_me',
      );
      await service.joinGroupWithToken(token, entry.$1, userName: entry.$2);
    }

    final auth = TestAuthService(
      testUser: FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: auth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    expect(find.text('Who paid?'), findsOneWidget);
    expect(find.text('Who needs to pay them back?'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'You'), findsNothing);
    expect(find.widgetWithText(CheckboxListTile, 'Bob'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Carol'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Dave'), findsOneWidget);
    expect(find.textContaining('Ahas Gawwa'), findsNothing);

    final amountField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    ).first;
    await tester.enterText(amountField, '900');
    await tester.pumpAndSettle();
    expect(
      find.text('3 members · LKR 900 total · LKR 300 each.'),
      findsOneWidget,
    );

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'Bob'), findsNothing);
    expect(find.widgetWithText(CheckboxListTile, 'You'), findsOneWidget);
    expect(
      find.text('2 members · LKR 900 total · LKR 450 each.'),
      findsOneWidget,
    );

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('You').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Carol'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Dave'));
    await tester.pumpAndSettle();

    final submitBtn = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Add debt'),
        )
        .last;
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    expect(
      find.text('Select at least one member to pay back'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Carol'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Dave'));
    await tester.pumpAndSettle();

    final noteField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    ).last;
    await tester.enterText(noteField, 'Team lunch');
    await tester.pumpAndSettle();

    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.bySemanticsLabel('You will receive LKR 900'), findsOneWidget);
    expect(find.bySemanticsLabel('Bob needs to pay LKR 300'), findsOneWidget);
    expect(find.bySemanticsLabel('Carol needs to pay LKR 300'), findsOneWidget);
    expect(find.bySemanticsLabel('Dave needs to pay LKR 300'), findsOneWidget);
    expect(service.getInitialDebts(group.id)!.length, 3);
    expect(
      service.getInitialDebts(group.id)!.every((d) => d.note == 'Team lunch'),
      isTrue,
    );
  });

  testWidgets('Add debt dialog stays open and shows error when saving fails',
      (tester) async {
    final failingService = _FailingAddDebtsGroupService();
    final group = await failingService.createGroup(
      name: 'Retry Group',
      kind: GroupKind.shared,
      creatorId: 'user_me',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    final token = await failingService.createInvitation(
      groupId: group.id,
      creatorId: 'user_me',
    );
    await failingService.joinGroupWithToken(
      token,
      'user_bob',
      userName: 'Bob',
    );

    final auth = TestAuthService(
      testUser: FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: failingService.getInitialGroup(group.id)!,
          groupService: failingService,
          authService: auth,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    final amountField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    ).first;
    await tester.enterText(amountField, '500');
    await tester.pumpAndSettle();

    final submitBtn = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Add debt'),
        )
        .last;
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.textContaining('Could not save debt: Network unavailable'),
      findsOneWidget,
    );
    expect(failingService.getInitialDebts(group.id), isEmpty);
  });

  testWidgets(
      'Existing groups backfill only signed-in user first name on GroupsScreen sign-in without altering other members',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Legacy Trip',
      kind: GroupKind.trip,
      creatorId: 'uid_ahas',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'uid_ahas',
    );
    await service.joinGroupWithToken(token, 'uid_nimsara');
    expect(service.getInitialGroup(group.id)!.memberNames['uid_ahas'], 'Ahas');
    expect(
      service.getInitialGroup(group.id)!.memberNames.containsKey('uid_nimsara'),
      isFalse,
    );

    await service.addDebt(
      groupId: group.id,
      debtorId: 'uid_nimsara',
      creditorId: 'uid_ahas',
      amount: 200,
      creatorId: 'uid_ahas',
    );

    final ahasAuth = TestAuthService(
      testUser: FakeUser(uid: 'uid_ahas', displayName: 'Ahas Gawwa'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: ahasAuth,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Member 2'), findsNothing);
    expect(find.bySemanticsLabel('Member needs to pay LKR 200'), findsOneWidget);
    expect(find.text('Member needs to pay you — LKR 200'), findsOneWidget);

    final nimsaraAuth = TestAuthService(
      testUser: FakeUser(uid: 'uid_nimsara', displayName: 'Nimsara Navodya'),
    );
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('nimsara_groups_screen'),
        home: GroupsScreen(
          authService: nimsaraAuth,
          groupService: service,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final updated = service.getInitialGroup(group.id)!;
    expect(updated.memberNames['uid_nimsara'], 'Nimsara');
    expect(updated.memberNames['uid_ahas'], 'Ahas');

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('ahas_after_backfill'),
        home: GroupDetailsScreen(
          group: updated,
          groupService: service,
          authService: ahasAuth,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('You will receive LKR 200'), findsOneWidget);
    expect(find.bySemanticsLabel('Nimsara needs to pay LKR 200'), findsOneWidget);
    expect(find.text('Nimsara needs to pay you — LKR 200'), findsOneWidget);
    expect(
      find.text('Nimsara needs to pay you', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('Navodya'), findsNothing);
    expect(find.textContaining('Ahas'), findsNothing);
  });

  testWidgets(
      'Trip group Add debt succeeds for Ahas paid LKR 10,000 / You pays back and records debt + activity',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Galle 2026',
      kind: GroupKind.trip,
      creatorId: 'uid_ahas',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'uid_ahas',
    );
    await service.joinGroupWithToken(
      token,
      'uid_me',
      userName: 'Nimsara Navodya',
    );

    final meAuth = TestAuthService(
      testUser: FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ahas').last);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(CheckboxListTile, 'You'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Ahas'), findsNothing);

    final amountField = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        )
        .first;
    await tester.enterText(amountField, '10,000');
    await tester.pumpAndSettle();

    expect(
      find.text('1 member · LKR 10000 total · LKR 10000 each.'),
      findsOneWidget,
    );
    expect(find.text('You need to pay Ahas LKR 10000'), findsOneWidget);

    final submitBtn = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Add debt'),
        )
        .last;
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.bySemanticsLabel('You need to pay LKR 10000'), findsOneWidget);
    expect(find.bySemanticsLabel('Ahas will receive LKR 10000'), findsOneWidget);
    expect(
      find.text('You need to pay Ahas', findRichText: true),
      findsOneWidget,
    );

    final savedDebts = service.getInitialDebts(group.id)!;
    expect(savedDebts.length, 1);
    expect(savedDebts.single.debtorId, 'uid_me');
    expect(savedDebts.single.creditorId, 'uid_ahas');
    expect(savedDebts.single.amount, 10000.0);

    final activities =
        service.getInitialActivities(group.id, userId: 'uid_me')!;
    expect(
      activities.any(
        (a) =>
            a.type == GroupActivityType.debtAdded &&
            a.recordId == savedDebts.single.id &&
            a.amount == 10000.0,
      ),
      isTrue,
    );
  });

  testWidgets(
      'Add debt stops spinning on timeout, prevents duplicate submissions, and allows retry',
      (tester) async {
    final stallingService = _StallingThenSucceedingAddDebtsService();
    final group = await stallingService.createGroup(
      name: 'Galle 2026',
      kind: GroupKind.trip,
      creatorId: 'uid_ahas',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    final token = await stallingService.createInvitation(
      groupId: group.id,
      creatorId: 'uid_ahas',
    );
    await stallingService.joinGroupWithToken(
      token,
      'uid_me',
      userName: 'Nimsara Navodya',
    );

    final meAuth = TestAuthService(
      testUser: FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: stallingService.getInitialGroup(group.id)!,
          groupService: stallingService,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ahas').last);
    await tester.pumpAndSettle();

    final amountField = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        )
        .first;
    await tester.enterText(amountField, '10000');
    await tester.pumpAndSettle();

    final submitBtn = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        )
        .last;

    await tester.tap(submitBtn);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(submitBtn, warnIfMissed: false);
    await tester.pump();
    expect(stallingService.addDebtsCalls, 1);

    await tester.pump(const Duration(seconds: 26));
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.textContaining('Saving timed out'),
      findsOneWidget,
    );
    expect(stallingService.getInitialDebts(group.id), isEmpty);

    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(stallingService.addDebtsCalls, 2);
    expect(stallingService.recordedIsRetry, [false, true]);
    expect(
      stallingService.recordedSubmissionIds[0],
      stallingService.recordedSubmissionIds[1],
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(stallingService.getInitialDebts(group.id)!.length, 1);
  });

  testWidgets(
      'Trip group Add debt surfaces clear [unavailable] error and Retry button for LKR 150 without creating duplicates on retry',
      (tester) async {
    final service = _UnavailableThenSucceedingAddDebtsService();
    final group = await service.createGroup(
      name: 'Galle 2026',
      kind: GroupKind.trip,
      creatorId: 'uid_ahas',
      creatorName: 'Ahas Gawwa',
      currency: 'LKR',
    );
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'uid_ahas',
    );
    await service.joinGroupWithToken(
      token,
      'uid_me',
      userName: 'Nimsara Navodya',
    );

    final meAuth = TestAuthService(
      testUser: FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ahas').last);
    await tester.pumpAndSettle();

    final amountField = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextFormField),
        )
        .first;
    await tester.enterText(amountField, '150');
    await tester.pumpAndSettle();

    final initialSubmitBtn = find.widgetWithText(FilledButton, 'Add debt');
    expect(initialSubmitBtn, findsOneWidget);

    await tester.tap(initialSubmitBtn);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('[unavailable]'), findsOneWidget);
    expect(find.textContaining('tap Retry'), findsOneWidget);
    expect(
      find.textContaining('Run again without setting source to SERVER'),
      findsNothing,
    );
    final retryBtn = find.widgetWithText(FilledButton, 'Retry');
    expect(retryBtn, findsOneWidget);
    expect(service.getInitialDebts(group.id), isEmpty);

    await tester.tap(retryBtn);
    await tester.pumpAndSettle();

    expect(service.addDebtsCalls, 2);
    expect(service.recordedIsRetry, [false, true]);
    expect(
      service.recordedSubmissionIds[0],
      service.recordedSubmissionIds[1],
    );
    expect(find.byType(AlertDialog), findsNothing);
    final debts = service.getInitialDebts(group.id)!;
    expect(debts.length, 1);
    expect(debts.single.debtorId, 'uid_me');
    expect(debts.single.creditorId, 'uid_ahas');
    expect(debts.single.amount, 150.0);

    final activities =
        service.getInitialActivities(group.id, userId: 'uid_me')!;
    expect(
      activities.where(
        (a) =>
            a.type == GroupActivityType.debtAdded &&
            a.recordId == debts.single.id &&
            a.amount == 150.0,
      ),
      hasLength(1),
    );
  });

  testWidgets(
      'Delete debt shows confirmation with linked pending payment notice, deletes on confirm, and hides when unauthorized or confirmed payment exists',
      (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Colombo Stay',
      kind: GroupKind.shared,
      creatorId: 'uid_creator',
      creatorName: 'Alice',
      currency: 'LKR',
    );
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'uid_creator',
    );
    await service.joinGroupWithToken(token, 'uid_bob', userName: 'Bob');
    await service.joinGroupWithToken(token, 'uid_carol', userName: 'Carol');

    final openDebt = await service.addDebt(
      groupId: group.id,
      debtorId: 'uid_carol',
      creditorId: 'uid_bob',
      amount: 250,
      note: 'Coffee',
      creatorId: 'uid_bob',
    );
    final pendingPayment = await service.requestPayment(
      groupId: group.id,
      payerId: 'uid_carol',
      recipientId: 'uid_bob',
      amount: 250,
      debtId: openDebt.id,
    );

    final latestGroup = service.getInitialGroup(group.id)!;

    // Non-creator member (Carol) cannot see delete debt button.
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('carol_view'),
        home: GroupDetailsScreen(
          group: latestGroup,
          groupService: service,
          authService: TestAuthService(
            testUser: FakeUser(uid: 'uid_carol', displayName: 'Carol'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete debt'), findsNothing);

    // Debt creator (Bob) sees delete button, confirms dialog, and pending request is cancelled.
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('bob_view'),
        home: GroupDetailsScreen(
          group: latestGroup,
          groupService: service,
          authService: TestAuthService(
            testUser: FakeUser(uid: 'uid_bob', displayName: 'Bob'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete debt'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete debt'));
    await tester.pumpAndSettle();
    expect(find.text('Delete debt?'), findsOneWidget);
    expect(find.textContaining('LKR 250'), findsWidgets);
    expect(find.textContaining('Note: Coffee'), findsOneWidget);
    expect(
      find.textContaining('1 pending payment request linked to this debt'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Delete debt'));
    await tester.pumpAndSettle();

    expect(service.getInitialDebts(group.id), isEmpty);
    final cancelled = service
        .getInitialPayments(group.id)!
        .firstWhere((p) => p.id == pendingPayment.id);
    expect(cancelled.status, 'cancelled');
    expect(cancelled.cancelledForDebtId, openDebt.id);

    // Confirmed payment history hides delete action even for the group creator.
    final paidDebt = await service.addDebt(
      groupId: group.id,
      debtorId: 'uid_bob',
      creditorId: 'uid_creator',
      amount: 400,
      note: 'Hotel',
      creatorId: 'uid_creator',
    );
    final p2 = await service.requestPayment(
      groupId: group.id,
      payerId: 'uid_bob',
      recipientId: 'uid_creator',
      amount: 100,
      debtId: paidDebt.id,
    );
    await service.confirmPayment(
      groupId: group.id,
      paymentId: p2.id,
      userId: 'uid_creator',
    );

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('creator_paid_view'),
        home: GroupDetailsScreen(
          group: latestGroup,
          groupService: service,
          authService: TestAuthService(
            testUser: FakeUser(uid: 'uid_creator', displayName: 'Alice'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete debt'), findsNothing);
  });
}
