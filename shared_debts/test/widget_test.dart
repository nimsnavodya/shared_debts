import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/group_activity.dart';
import 'package:shared_debts/models/reminder_settings.dart';
import 'package:shared_debts/models/trip_expense.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/screens/sign_in_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';

class _TestAuthService extends AuthService {
  _TestAuthService({this.testUser, this.onSignIn, this.onSignOut});

  final User? testUser;
  final Future<UserCredential?> Function()? onSignIn;
  final Future<void> Function()? onSignOut;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges => Stream.value(testUser);

  @override
  Future<UserCredential?> signInWithGoogle() async {
    if (onSignIn != null) return onSignIn!();
    return null;
  }

  @override
  Future<void> signOut() async {
    if (onSignOut != null) await onSignOut!();
  }
}

void main() {
  testWidgets('SignInScreen displays branding and Google sign-in button', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SignInScreen()));

    expect(find.text('Shared Debts'), findsOneWidget);
    expect(find.text('Sign in with Google'), findsOneWidget);
    expect(
      find.text(
        'Keep track of shared debts and group expenses fairly with friends.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Tapping Sign in with Google triggers signInWithGoogle', (
    tester,
  ) async {
    bool signInCalled = false;
    final testAuth = _TestAuthService(
      onSignIn: () async {
        signInCalled = true;
        return null;
      },
    );

    await tester.pumpWidget(
      MaterialApp(home: SignInScreen(authService: testAuth)),
    );

    await tester.tap(find.text('Sign in with Google'));
    await tester.pump();

    expect(signInCalled, isTrue);
  });

  testWidgets('Validation error when group name is empty', (tester) async {
    await tester.pumpWidget(const SharedDebtsApp(home: GroupsScreen()));
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    // Tap Create with empty input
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

    // Dialog should be closed
    expect(find.text('Create a group'), findsNothing);
    // Group should be visible on page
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

    // Dialog should be closed
    expect(find.text('Create a group'), findsNothing);
    // Group should be visible on page
    expect(find.text('Ella Trip'), findsOneWidget);
    expect(find.text('Trip · 1 member'), findsOneWidget);
  });

  testWidgets('Account button shows Sign out option and triggers signOut', (
    tester,
  ) async {
    bool signOutCalled = false;
    final testAuth = _TestAuthService(
      onSignOut: () async {
        signOutCalled = true;
      },
    );

    await tester.pumpWidget(
      MaterialApp(home: GroupsScreen(authService: testAuth)),
    );

    // Find and tap the account popup menu button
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

    // Initial frame should show loading indicator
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

  test('Group model converts to and from map with correct fields', () {
    final now = DateTime.now();
    final group = Group(
      id: 'group_123',
      name: 'Summer Trip',
      kind: GroupKind.trip,
      memberCount: 2,
      creatorId: 'user_abc',
      memberIds: const ['user_abc', 'user_xyz'],
      createdAt: now,
    );

    final map = group.toMap();
    expect(map['name'], 'Summer Trip');
    expect(map['kind'], 'trip');
    expect(map['creatorId'], 'user_abc');
    expect(map['memberIds'], ['user_abc', 'user_xyz']);

    final reconstructed = Group.fromMap('group_123', {
      'name': 'Summer Trip',
      'kind': 'trip',
      'creatorId': 'user_abc',
      'memberIds': ['user_abc', 'user_xyz'],
      'createdAt': now,
    });

    expect(reconstructed.id, 'group_123');
    expect(reconstructed.name, 'Summer Trip');
    expect(reconstructed.kind, GroupKind.trip);
    expect(reconstructed.memberCount, 2);
    expect(reconstructed.creatorId, 'user_abc');
    expect(reconstructed.memberIds, ['user_abc', 'user_xyz']);
    expect(reconstructed.createdAt, now);
  });

  test(
    'GroupService stores creator as first member and saves fields',
    () async {
      final service = GroupService();
      final group = await service.createGroup(
        name: 'Office Lunch',
        kind: GroupKind.shared,
        creatorId: 'test_creator_123',
      );

      expect(group.name, 'Office Lunch');
      expect(group.kind, GroupKind.shared);
      expect(group.creatorId, 'test_creator_123');
      expect(group.memberIds, ['test_creator_123']);
      expect(group.memberCount, 1);
      expect(group.createdAt, isNotNull);

      final streamFuture = service.streamGroups('test_creator_123').first;
      final groups = await streamFuture;
      expect(groups.length, 1);
      expect(groups.first.id, group.id);
    },
  );

  test('Valid invitation creation and joining flow', () async {
    final service = GroupService();
    // User 1 creates group
    final group = await service.createGroup(
      name: 'Road Trip',
      kind: GroupKind.trip,
      creatorId: 'user_1',
    );

    // User 1 creates invitation token
    final token = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(token, isNotEmpty);
    expect(token.length, 12);

    // User 2 joins using the token
    await service.joinGroupWithToken(token, 'user_2');

    // Verify User 2 now sees the group
    final user2Groups = await service.streamGroups('user_2').first;
    expect(user2Groups.length, 1);
    expect(user2Groups.first.name, 'Road Trip');
    expect(user2Groups.first.memberCount, 2);
    expect(user2Groups.first.memberIds, containsAll(['user_1', 'user_2']));

    // Verify token was consumed and cannot be reused
    expect(
      () => service.joinGroupWithToken(token, 'user_3'),
      throwsA(isA<Exception>()),
    );
  });

  test('Joining with an invalid token fails', () async {
    final service = GroupService();
    expect(
      () => service.joinGroupWithToken('NON_EXISTENT_TOKEN_123', 'user_2'),
      throwsA(predicate((e) => e.toString().contains('Invalid invitation'))),
    );
  });

  test('Unauthorized invitation attempts are rejected', () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Secret Project',
      kind: GroupKind.shared,
      creatorId: 'user_1',
    );

    // Non-member (user_intruder) tries to create an invitation for user_1's group
    expect(
      () => service.createInvitation(
        groupId: group.id,
        creatorId: 'user_intruder',
      ),
      throwsA(predicate((e) => e.toString().contains('not a member'))),
    );

    // Joining without signed-in user ID fails
    final validToken = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(
      () => service.joinGroupWithToken(validToken, ''),
      throwsA(predicate((e) => e.toString().contains('User must be signed in'))),
    );

    // Member already in group cannot join again
    expect(
      () => service.joinGroupWithToken(validToken, 'user_1'),
      throwsA(predicate((e) => e.toString().contains('already a member'))),
    );

    // Unrelated user cannot revoke another group's invitation
    final token2 = await service.createInvitation(
      groupId: group.id,
      creatorId: 'user_1',
    );
    expect(
      () => service.revokeInvitation(token: token2, userId: 'unrelated_user'),
      throwsA(predicate((e) => e.toString().contains('Unauthorized'))),
    );

    // Creator can revoke the invitation
    await service.revokeInvitation(token: token2, userId: 'user_1');
    expect(
      () => service.joinGroupWithToken(token2, 'new_user'),
      throwsA(predicate((e) => e.toString().contains('Invalid invitation'))),
    );
  });

  test('Debt model converts to and from map with correct fields', () {
    final now = DateTime.now();
    final debt = Debt(
      id: 'd1',
      groupId: 'g1',
      debtorId: 'u1',
      creditorId: 'u2',
      amount: 45.50,
      note: 'Dinner',
      creatorId: 'u1',
      createdAt: now,
      status: 'open',
    );

    final map = debt.toMap();
    expect(map['groupId'], 'g1');
    expect(map['debtorId'], 'u1');
    expect(map['creditorId'], 'u2');
    expect(map['amount'], 45.50);
    expect(map['note'], 'Dinner');
    expect(map['creatorId'], 'u1');
    expect(map['status'], 'open');

    final reconstructed = Debt.fromMap('d1', {
      'groupId': 'g1',
      'debtorId': 'u1',
      'creditorId': 'u2',
      'amount': 45.50,
      'note': 'Dinner',
      'creatorId': 'u1',
      'createdAt': now,
      'status': 'open',
    });

    expect(reconstructed.id, 'd1');
    expect(reconstructed.groupId, 'g1');
    expect(reconstructed.debtorId, 'u1');
    expect(reconstructed.creditorId, 'u2');
    expect(reconstructed.amount, 45.50);
    expect(reconstructed.note, 'Dinner');
    expect(reconstructed.status, 'open');
  });

  test('Simple debt balance calculation: A owes B 50', () {
    final members = ['A', 'B'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50.0,
        creatorId: 'A',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);

    expect(balances['A'], -50.0);
    expect(balances['B'], 50.0);
  });

  test('Cycle debt balance calculation: A owes B 50, B owes C 50, C owes A 50 (net balance zero for everyone)', () {
    final members = ['A', 'B', 'C'];
    final debts = [
      const Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50.0,
        creatorId: 'A',
      ),
      const Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50.0,
        creatorId: 'B',
      ),
      const Debt(
        id: 'd3',
        groupId: 'g1',
        debtorId: 'C',
        creditorId: 'A',
        amount: 50.0,
        creatorId: 'C',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);

    // Everyone's net balance should be zero
    expect(balances['A'], 0.0);
    expect(balances['B'], 0.0);
    expect(balances['C'], 0.0);
  });

  test('GroupService addDebt and streamDebts with validation', () async {
    final service = GroupService();

    // Rejects non-positive amounts
    expect(
      () => service.addDebt(
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 0,
        creatorId: 'A',
      ),
      throwsA(predicate((e) => e.toString().contains('positive'))),
    );

    // Rejects same debtor and creditor
    expect(
      () => service.addDebt(
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'A',
        amount: 50,
        creatorId: 'A',
      ),
      throwsA(predicate((e) => e.toString().contains('different'))),
    );

    // Adds valid debt
    final debt = await service.addDebt(
      groupId: 'g1',
      debtorId: 'A',
      creditorId: 'B',
      amount: 75.0,
      note: 'Groceries',
      creatorId: 'A',
    );

    expect(debt.id, isNotEmpty);
    expect(debt.amount, 75.0);
    expect(debt.note, 'Groceries');
    expect(debt.status, 'open');

    final debts = await service.streamDebts('g1').first;
    expect(debts.length, 1);
    expect(debts.first.id, debt.id);
  });

  testWidgets('Tapping a group opens its details page and shows debts and balances', (tester) async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Weekend Trip',
      kind: GroupKind.trip,
      creatorId: 'guest_user',
      creatorName: 'Ahas Gawwa',
    );
    // Add another member via invitation
    final token = await service.createInvitation(groupId: group.id, creatorId: 'guest_user');
    await service.joinGroupWithToken(
      token,
      'friend_456',
      userName: 'Nimsara Navodya',
    );

    // Add a debt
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

    // Tap on the group
    await tester.tap(find.text('Weekend Trip'));
    await tester.pumpAndSettle();

    // Details screen is shown with default LKR currency and first names
    expect(find.text('Member Balances'), findsOneWidget);
    expect(find.bySemanticsLabel('Ahas needs to pay LKR 40'), findsOneWidget);
    expect(find.bySemanticsLabel('Nimsara will receive LKR 40'), findsOneWidget);
    expect(find.text('Debts'), findsOneWidget);
    expect(find.text('Gas'), findsOneWidget);
    expect(find.text('LKR 40'), findsWidgets);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Add debt'), findsWidgets);

    // Verify raw UID and full last names are NOT shown; first names are shown instead
    expect(find.textContaining('guest_user'), findsNothing);
    expect(find.textContaining('friend_456'), findsNothing);
    expect(find.textContaining('Gawwa'), findsNothing);
    expect(find.textContaining('Navodya'), findsNothing);
    expect(find.text('Suggested payments'), findsOneWidget);
    expect(find.text('Ahas needs to pay Nimsara — LKR 40'), findsOneWidget);
  });

  test('Suggested payments minimize transfers for chain debts', () {
    final members = ['A', 'B', 'C'];
    final debts = [
      Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50,
        creatorId: 'A',
      ),
      Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50,
        creatorId: 'B',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);
    final suggestions = Debt.calculateSuggestedPayments(balances);

    expect(suggestions.length, 1);
    expect(suggestions.first.payerId, 'A');
    expect(suggestions.first.recipientId, 'C');
    expect(suggestions.first.amount, 50);
  });

  test('Cycle debt results in zero balances and no suggested payments', () {
    final members = ['A', 'B', 'C'];
    final debts = [
      Debt(
        id: 'd1',
        groupId: 'g1',
        debtorId: 'A',
        creditorId: 'B',
        amount: 50,
        creatorId: 'A',
      ),
      Debt(
        id: 'd2',
        groupId: 'g1',
        debtorId: 'B',
        creditorId: 'C',
        amount: 50,
        creatorId: 'B',
      ),
      Debt(
        id: 'd3',
        groupId: 'g1',
        debtorId: 'C',
        creditorId: 'A',
        amount: 50,
        creatorId: 'C',
      ),
    ];

    final balances = Debt.calculateBalances(members, debts);
    final suggestions = Debt.calculateSuggestedPayments(balances);

    expect(balances['A'], 0.0);
    expect(balances['B'], 0.0);
    expect(balances['C'], 0.0);
    expect(suggestions, isEmpty);
  });

  test('Pending payment does not change balances; only recipient can confirm',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Trip',
      kind: GroupKind.trip,
      creatorId: 'user_a',
    );
    final token =
        await service.createInvitation(groupId: group.id, creatorId: 'user_a');
    await service.joinGroupWithToken(token, 'user_b');

    final debt = await service.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100.0,
      creatorId: 'user_a',
    );

    final payment = await service.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 100.0,
    );

    // Pending payment must NOT change balances
    var payments = service.getInitialPayments(group.id)!;
    var balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], -100.0);
    expect(balances['user_b'], 100.0);

    // Payer cannot confirm their own payment
    await expectLater(
      () => service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_a',
      ),
      throwsException,
    );

    // Unrelated user cannot confirm
    await expectLater(
      () => service.confirmPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_c',
      ),
      throwsException,
    );

    // Recipient cannot cancel payer's request
    await expectLater(
      () => service.cancelPayment(
        groupId: group.id,
        paymentId: payment.id,
        userId: 'user_b',
      ),
      throwsException,
    );

    // Recipient confirms -> balances update to 0
    await service.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );

    payments = service.getInitialPayments(group.id)!;
    balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], 0.0);
    expect(balances['user_b'], 0.0);
    expect(Debt.calculateSuggestedPayments(balances), isEmpty);
  });

  test('Partial payment leaves remaining amount open', () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'House',
      kind: GroupKind.shared,
      creatorId: 'user_a',
    );
    final token =
        await service.createInvitation(groupId: group.id, creatorId: 'user_a');
    await service.joinGroupWithToken(token, 'user_b');

    final debt = await service.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100.0,
      creatorId: 'user_a',
    );

    // Pay 40 out of 100
    final payment = await service.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 40.0,
    );
    await service.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );

    final payments = service.getInitialPayments(group.id)!;
    final balances = Debt.calculateBalances(
      ['user_a', 'user_b'],
      [debt],
      payments: payments,
    );
    expect(balances['user_a'], -60.0);
    expect(balances['user_b'], 60.0);

    final remaining = Debt.calculateRemainingDebtAmounts([debt], payments);
    expect(remaining[debt.id], 60.0);

    final suggestions = Debt.calculateSuggestedPayments(balances);
    expect(suggestions.length, 1);
    expect(suggestions.first.amount, 60.0);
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

    // 1. Payer ('user_a', named 'Nimsara') views GroupDetailsScreen
    final payerAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_a', displayName: 'Nimsara'),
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

    // Tap "I paid" and send partial payment of 150
    await tester.tap(find.text('I paid'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, '150');
    await tester.tap(find.text('Send request'));
    await tester.pumpAndSettle();

    // Pending request shown; balance unchanged (still needs to pay LKR 400)
    expect(find.text('Pending requests'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
    expect(find.bySemanticsLabel('You need to pay LKR 400'), findsOneWidget);
    expect(find.bySemanticsLabel('Member will receive LKR 400'), findsOneWidget);

    // 2. Recipient ('user_b') views GroupDetailsScreen and confirms
    final recipientAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_b', displayName: 'Friend'),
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

    // Balance updated to LKR 250 remaining, partial status shown, history recorded
    expect(find.text('Payment history'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.bySemanticsLabel('Nimsara needs to pay LKR 250'), findsOneWidget);
    expect(find.bySemanticsLabel('You will receive LKR 250'), findsOneWidget);
    expect(find.text('Partial (LKR 250 left)'), findsOneWidget);
  });

  test('ReminderService uses 14-day default and avoids duplicates', () async {
    final fixedNow = DateTime(2026, 11, 27, 10, 0);
    final scheduler = _FakeNotificationScheduler();
    final reminderService = ReminderService(
      scheduler: scheduler,
      now: () => fixedNow,
    );
    final groupService = GroupService();

    final group = await groupService.createGroup(
      name: 'Trip',
      kind: GroupKind.trip,
      creatorId: 'user_a',
    );
    final token = await groupService.createInvitation(
      groupId: group.id,
      creatorId: 'user_a',
    );
    await groupService.joinGroupWithToken(token, 'user_b');

    // user_a owes user_b 100
    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 100,
      creatorId: 'user_a',
    );

    final settings = await groupService.getReminderSettings('user_a');
    expect(settings.enabled, isTrue);
    expect(settings.intervalDays, 14);

    // Refresh for debtor (user_a) -> schedules 14 days from fixedNow
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);
    final entry = scheduler.scheduled.values.first;
    expect(entry.scheduledAt, fixedNow.add(const Duration(days: 14)));
    expect(entry.body, contains('100'));

    // Refresh again with same balance -> no duplicate schedule call
    final countBefore = scheduler.scheduleCalls;
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduleCalls, countBefore);

    // Creditor (user_b) is owed money, so user_b must NOT get a payment reminder
    await reminderService.refreshAllGroups(
      userId: 'user_b',
      groupService: groupService,
    );
    expect(scheduler.scheduleCalls, countBefore);
  });

  test('ReminderService supports custom interval, off, and cancels when settled',
      () async {
    final fixedNow = DateTime(2026, 11, 27, 10, 0);
    final scheduler = _FakeNotificationScheduler();
    final reminderService = ReminderService(
      scheduler: scheduler,
      now: () => fixedNow,
    );
    final groupService = GroupService();

    final group = await groupService.createGroup(
      name: 'Roommates',
      kind: GroupKind.shared,
      creatorId: 'user_a',
    );
    final token = await groupService.createInvitation(
      groupId: group.id,
      creatorId: 'user_a',
    );
    await groupService.joinGroupWithToken(token, 'user_b');

    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 200,
      creatorId: 'user_a',
    );

    // Custom 5-day interval
    await groupService.saveReminderSettings(
      userId: 'user_a',
      settings: const ReminderSettings(enabled: true, intervalDays: 5),
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);
    expect(
      scheduler.scheduled.values.first.scheduledAt,
      fixedNow.add(const Duration(days: 5)),
    );

    // Pending payment does NOT cancel the reminder
    final payment = await groupService.requestPayment(
      groupId: group.id,
      payerId: 'user_a',
      recipientId: 'user_b',
      amount: 200,
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);

    // Confirmed payment settles balance -> reminder is cancelled
    await groupService.confirmPayment(
      groupId: group.id,
      paymentId: payment.id,
      userId: 'user_b',
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled, isEmpty);

    // Add another debt, then turn reminders OFF -> cancels all
    await groupService.addDebt(
      groupId: group.id,
      debtorId: 'user_a',
      creditorId: 'user_b',
      amount: 50,
      creatorId: 'user_a',
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled.length, 1);

    await groupService.saveReminderSettings(
      userId: 'user_a',
      settings: const ReminderSettings(enabled: false, intervalDays: 5),
    );
    await reminderService.refreshAllGroups(
      userId: 'user_a',
      groupService: groupService,
    );
    expect(scheduler.scheduled, isEmpty);
  });

  testWidgets('Member can open reminder settings and save custom interval',
      (tester) async {
    final groupService = GroupService();
    final scheduler = _FakeNotificationScheduler();
    final reminderService = ReminderService(scheduler: scheduler);
    final auth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_a', displayName: 'Nimsara'),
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

    // Open Payment reminders dialog from Notifications hub
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Payment reminders'));
    await tester.pumpAndSettle();

    expect(find.text('Payment reminders'), findsOneWidget);
    expect(find.text('Every 14 days'), findsOneWidget);

    // Choose Custom and enter 10 days
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '10');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await groupService.getReminderSettings('user_a');
    expect(saved.enabled, isTrue);
    expect(saved.intervalDays, 10);
  });

  test('TripExpense splits equally including payer and handles rounding', () {
    // 1. Even split among 3 members including payer
    final evenShares = TripExpense.calculateEqualShares(
      totalAmount: 300,
      participantIds: ['A', 'B', 'C'],
    );
    expect(evenShares, {'A': 100.0, 'B': 100.0, 'C': 100.0});

    final evenExpense = TripExpense(
      id: 'e1',
      groupId: 'g1',
      title: 'Hotel',
      amount: 300,
      paidById: 'A',
      participantIds: ['A', 'B', 'C'],
      shares: evenShares,
      creatorId: 'A',
    );
    final evenBalances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: [evenExpense],
    );
    expect(evenBalances['A'], 200.0);
    expect(evenBalances['B'], -100.0);
    expect(evenBalances['C'], -100.0);

    // 2. Uneven split: 100 / 3 -> 33.34 + 33.33 + 33.33 = 100.00 (no cent lost)
    final unevenShares = TripExpense.calculateEqualShares(
      totalAmount: 100,
      participantIds: ['A', 'B', 'C'],
    );
    expect(unevenShares['A'], 33.34);
    expect(unevenShares['B'], 33.33);
    expect(unevenShares['C'], 33.33);
    final totalDistributed =
        unevenShares.values.fold<double>(0.0, (sum, v) => sum + v);
    expect(double.parse(totalDistributed.toStringAsFixed(2)), 100.0);

    final unevenExpense = TripExpense(
      id: 'e2',
      groupId: 'g1',
      title: 'Dinner',
      amount: 100,
      paidById: 'A',
      participantIds: ['A', 'B', 'C'],
      shares: unevenShares,
      creatorId: 'A',
    );
    final unevenBalances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: [unevenExpense],
    );
    expect(unevenBalances['A'], 66.66);
    expect(unevenBalances['B'], -33.33);
    expect(unevenBalances['C'], -33.33);
    final netSum = unevenBalances.values.fold<double>(0.0, (s, v) => s + v);
    expect(netSum.abs() < 0.001, isTrue);
  });

  test('TripExpense with subset of members updates only selected balances',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Mountain Trip',
      kind: GroupKind.trip,
      creatorId: 'A',
    );
    final t1 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t1, 'B');
    final t2 = await service.createInvitation(groupId: group.id, creatorId: 'A');
    await service.joinGroupWithToken(t2, 'C');

    // A pays 100 shared only by A and B (C is excluded)
    await service.addExpense(
      groupId: group.id,
      title: 'Fuel',
      amount: 100,
      paidById: 'A',
      participantIds: ['A', 'B'],
      creatorId: 'A',
    );

    final expenses = service.getInitialExpenses(group.id)!;
    final balances = Debt.calculateBalances(
      ['A', 'B', 'C'],
      const [],
      expenses: expenses,
    );
    expect(balances['A'], 50.0);
    expect(balances['B'], -50.0);
    expect(balances['C'], 0.0);

    final suggestions = Debt.calculateSuggestedPayments(balances);
    expect(suggestions.length, 1);
    expect(suggestions.first.payerId, 'B');
    expect(suggestions.first.recipientId, 'A');
    expect(suggestions.first.amount, 50.0);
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
    final auth = _TestAuthService(
      testUser: _FakeUser(uid: 'A', displayName: 'Nimsara Navodya'),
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

    // Enter expense name & amount
    await tester.enterText(find.byType(TextFormField).at(0), 'Lunch');
    await tester.enterText(find.byType(TextFormField).at(1), '100');
    await tester.pumpAndSettle();

    // Uncheck Tharindu so only You and Kasun share 100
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
    // Test on a small phone screen (320 x 640 logical pixels) to ensure no overflow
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

    // 1. Signed-in user needs to pay Nimsara Navodya EUR 350
    await service.addDebt(
      groupId: group.id,
      debtorId: 'user_me',
      creditorId: 'user_nimsara',
      amount: 350,
      note: 'Train tickets',
      creatorId: 'user_me',
    );
    // 2. Carol needs to pay Nimsara Navodya EUR 50 (debt between two other members)
    await service.addDebt(
      groupId: group.id,
      debtorId: 'user_carol',
      creditorId: 'user_nimsara',
      amount: 50,
      note: 'Coffee',
      creatorId: 'user_nimsara',
    );
    // 3. Trip expense paid by signed-in user
    await service.addExpense(
      groupId: group.id,
      title: 'Airport shuttle',
      amount: 30,
      paidById: 'user_me',
      participantIds: const ['user_me', 'user_nimsara', 'user_carol'],
      creatorId: 'user_me',
    );

    final latestGroup = service.getInitialGroup(group.id)!;
    final meAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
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

    // Member balances use first names only (You, Nimsara, Carol)
    expect(find.bySemanticsLabel('You need to pay EUR 330'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Nimsara will receive EUR 390'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Carol needs to pay EUR 60'), findsOneWidget);

    // Signed-in user's real name and other members' surnames must never appear
    expect(find.textContaining('Ahas'), findsNothing);
    expect(find.textContaining('Navodya'), findsNothing);

    // Suggested payments
    expect(
      find.text('You need to pay Nimsara — EUR 330'),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay Nimsara — EUR 60'),
      findsOneWidget,
    );

    // Trip expense shows "Paid by you"
    await tester.scrollUntilVisible(find.text('Airport shuttle'), 200);
    expect(find.text('Paid by you · Split 3 ways'), findsOneWidget);

    // Debt cards
    await tester.scrollUntilVisible(find.text('Coffee'), 200);
    expect(
      find.text('You need to pay Nimsara', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Carol needs to pay Nimsara', findRichText: true),
      findsOneWidget,
    );

    // Tap debt card -> detail sheet shows 'Who pays' and 'You need to pay Nimsara'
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

    // Open Add debt dialog -> shows 'Who paid?' and 'Who needs to pay them back?'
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

    // Switch signed-in user to Nimsara Navodya -> sees You will receive & Ahas needs to pay you
    final nimsaraAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_nimsara', displayName: 'Nimsara Navodya'),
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

  test('Debt.calculateEqualSplit handles even, uneven, and zero-decimal splits',
      () {
    // Even LKR split
    final even = Debt.calculateEqualSplit(
      totalAmount: 900,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'LKR',
    );
    expect(even, {'b': 300.0, 'c': 300.0, 'd': 300.0});

    // Uneven LKR split -> remainder cents distributed so sum equals exact total
    final unevenLkr = Debt.calculateEqualSplit(
      totalAmount: 100,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'LKR',
    );
    expect(unevenLkr, {'b': 33.34, 'c': 33.33, 'd': 33.33});
    expect(
      unevenLkr.values.fold(0.0, (a, b) => a + b),
      closeTo(100.0, 0.0001),
    );

    // Uneven JPY split (0 minor units)
    final unevenJpy = Debt.calculateEqualSplit(
      totalAmount: 100,
      debtorIds: const ['b', 'c', 'd'],
      currency: 'JPY',
    );
    expect(unevenJpy, {'b': 34.0, 'c': 33.0, 'd': 33.0});
    expect(unevenJpy.values.fold(0.0, (a, b) => a + b), 100.0);

    // Rejects invalid precision & too-small totals
    expect(
      () => Debt.calculateEqualSplit(
        totalAmount: 100.5,
        debtorIds: const ['b', 'c'],
        currency: 'JPY',
      ),
      throwsArgumentError,
    );
    expect(
      () => Debt.calculateEqualSplit(
        totalAmount: 0.01,
        debtorIds: const ['b', 'c', 'd'],
        currency: 'LKR',
      ),
      throwsArgumentError,
    );
  });

  test('GroupService.addDebts creates split debts atomically with activities',
      () async {
    final service = GroupService();
    final group = await service.createGroup(
      name: 'Friends',
      kind: GroupKind.shared,
      creatorId: 'alice',
      creatorName: 'Alice',
      currency: 'LKR',
    );
    for (final entry in const [
      ('bob', 'Bob'),
      ('carol', 'Carol'),
      ('dave', 'Dave'),
    ]) {
      final token = await service.createInvitation(
        groupId: group.id,
        creatorId: 'alice',
      );
      await service.joinGroupWithToken(token, entry.$1, userName: entry.$2);
    }

    // Invalid batch containing a non-member must fail atomically (zero debts saved)
    await expectLater(
      () => service.addDebts(
        groupId: group.id,
        creditorId: 'alice',
        debtorIds: const ['bob', 'outsider'],
        totalAmount: 200,
        currency: 'LKR',
        note: 'Should fail',
        creatorId: 'alice',
      ),
      throwsException,
    );
    expect(service.getInitialDebts(group.id), isEmpty);

    // Payer cannot also be a debtor
    await expectLater(
      () => service.addDebts(
        groupId: group.id,
        creditorId: 'alice',
        debtorIds: const ['bob', 'alice'],
        totalAmount: 200,
        currency: 'LKR',
        creatorId: 'alice',
      ),
      throwsException,
    );
    expect(service.getInitialDebts(group.id), isEmpty);

    // Valid split of LKR 100 across 3 members -> 33.34, 33.33, 33.33
    final created = await service.addDebts(
      groupId: group.id,
      creditorId: 'alice',
      debtorIds: const ['bob', 'carol', 'dave'],
      totalAmount: 100,
      currency: 'LKR',
      note: 'Dinner',
      creatorId: 'alice',
    );
    expect(created.length, 3);
    expect(created.map((d) => d.amount).toList(), [33.34, 33.33, 33.33]);
    expect(created.every((d) => d.creditorId == 'alice'), isTrue);
    expect(created.every((d) => d.note == 'Dinner'), isTrue);

    final storedDebts = service.getInitialDebts(group.id)!;
    expect(storedDebts.length, 3);
    final activities =
        service.getInitialActivities(group.id, userId: 'alice')!;
    final debtActivities = activities
        .where((a) => a.type == GroupActivityType.debtAdded)
        .toList();
    expect(debtActivities.length, 3);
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

    final auth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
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

    // Open Add debt dialog
    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    // Defaults "Who paid?" to "You" and excludes "You" from checkboxes
    expect(find.text('Who paid?'), findsOneWidget);
    expect(find.text('Who needs to pay them back?'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'You'), findsNothing);
    expect(find.widgetWithText(CheckboxListTile, 'Bob'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Carol'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Dave'), findsOneWidget);
    expect(find.textContaining('Ahas Gawwa'), findsNothing);

    // Entering LKR 900 with 3 selected members shows exact preview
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

    // Changing "Who paid?" to Bob removes Bob from checkboxes & shows You
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'Bob'), findsNothing);
    expect(find.widgetWithText(CheckboxListTile, 'You'), findsOneWidget);
    // Only Carol & Dave remain selected -> 2 members, LKR 450 each
    expect(
      find.text('2 members · LKR 900 total · LKR 450 each.'),
      findsOneWidget,
    );

    // Switch "Who paid?" back to You and select all 3 other members
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('You').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bob'));
    await tester.pumpAndSettle();

    // Uncheck all 3 and submit -> clear validation error, dialog stays open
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

    // Re-select all 3, add optional note, and save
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

    // Dialog closes and 3 debts of LKR 300 are created & shown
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

    final auth = _TestAuthService(
      testUser: _FakeUser(uid: 'user_me', displayName: 'Ahas Gawwa'),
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

    // Dialog stays open with clear error message and zero debts saved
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
    // Create an existing group where memberNames is missing / has old full name & placeholder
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
    // Nimsara originally joined without a display name (no memberNames entry)
    await service.joinGroupWithToken(token, 'uid_nimsara');
    // Verify Ahas's stored name is already first name only ("Ahas")
    expect(service.getInitialGroup(group.id)!.memberNames['uid_ahas'], 'Ahas');
    expect(
      service.getInitialGroup(group.id)!.memberNames.containsKey('uid_nimsara'),
      isFalse,
    );

    // Add debt, expense, and payment while Nimsara has no saved name yet
    await service.addDebt(
      groupId: group.id,
      debtorId: 'uid_nimsara',
      creditorId: 'uid_ahas',
      amount: 200,
      creatorId: 'uid_ahas',
    );

    // 1. Before Nimsara signs in, Ahas sees clean "Member" fallback (NOT "Member 2")
    final ahasAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'uid_ahas', displayName: 'Ahas Gawwa'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: ahasAuth,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Member 2'), findsNothing);
    expect(find.bySemanticsLabel('Member needs to pay LKR 200'), findsOneWidget);
    expect(find.text('Member needs to pay you — LKR 200'), findsOneWidget);

    // 2. Nimsara signs in and lands on GroupsScreen -> ONLY Nimsara's own first name is synced
    final nimsaraAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'uid_nimsara', displayName: 'Nimsara Navodya'),
    );
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('nimsara_groups_screen'),
        home: GroupsScreen(
          authService: nimsaraAuth,
          groupService: service,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final updated = service.getInitialGroup(group.id)!;
    expect(updated.memberNames['uid_nimsara'], 'Nimsara');
    expect(updated.memberNames['uid_ahas'], 'Ahas');

    // 3. Now Ahas opens GroupDetailsScreen again -> sees "Nimsara" everywhere!
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('ahas_after_backfill'),
        home: GroupDetailsScreen(
          group: updated,
          groupService: service,
          authService: ahasAuth,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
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
    // Verify read-only: no debt records were modified or added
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

    final meAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Add debt dialog in the Trip group
    await tester.tap(find.text('Add debt'));
    await tester.pumpAndSettle();

    // Switch "Who paid?" from You to Ahas -> You becomes selected debtor
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ahas').last);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(CheckboxListTile, 'You'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Ahas'), findsNothing);

    // Enter comma-formatted total amount: 10,000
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

    // Submit -> closes dialog cleanly, updates balances, debt list, and activity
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

    final meAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: stallingService.getInitialGroup(group.id)!,
          groupService: stallingService,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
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

    // First tap triggers saving spinner; second tap while saving is ignored
    await tester.tap(submitBtn);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(submitBtn, warnIfMissed: false);
    await tester.pump();
    expect(stallingService.addDebtsCalls, 1);

    // Advance past 25s timeout -> spinner stops, error shown, dialog stays open, button re-enabled
    await tester.pump(const Duration(seconds: 26));
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.textContaining('Saving timed out'),
      findsOneWidget,
    );
    expect(stallingService.getInitialDebts(group.id), isEmpty);

    // Retry succeeds with the same submissionId and isRetry=true, and closes the dialog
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

  test('GroupService.formatFirestoreError preserves specific error code, stage, and reason', () {
    final cacheHintErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message:
            'Failed to get document from server. (However, this document does exist in the local cache. Run again without setting source to SERVER to retrieve the cached document.)',
      ),
      stage: 'checking group',
    );
    expect(cacheHintErr, contains('[unavailable]'));
    expect(cacheHintErr, contains('checking group'));
    expect(cacheHintErr, contains('Retry'));
    expect(cacheHintErr.toLowerCase(), isNot(contains('permission')));
    expect(
      cacheHintErr,
      isNot(contains('Run again without setting source to SERVER')),
    );

    final offlineErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'unavailable',
        message: 'Failed to get document because the client is offline.',
      ),
      stage: 'checking group',
    );
    expect(offlineErr, contains('[unavailable]'));
    expect(offlineErr, contains('checking group'));
    expect(offlineErr, contains('Retry'));

    final permErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'Missing or insufficient permissions.',
      ),
      stage: 'saving debt and activity',
    );
    expect(permErr, contains('[permission-denied]'));
    expect(permErr, contains('saving debt and activity'));
    expect(permErr, contains('Missing or insufficient permissions.'));

    final deadlineErr = GroupService.formatFirestoreError(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: 'deadline-exceeded',
        message: 'Deadline exceeded.',
      ),
      stage: 'saving debt and activity',
    );
    expect(deadlineErr, contains('[deadline-exceeded]'));
    expect(deadlineErr, contains('saving debt and activity'));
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

    final meAuth = _TestAuthService(
      testUser: _FakeUser(uid: 'uid_me', displayName: 'Nimsara Navodya'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: GroupDetailsScreen(
          group: service.getInitialGroup(group.id)!,
          groupService: service,
          authService: meAuth,
          reminderService: ReminderService(
            scheduler: _FakeNotificationScheduler(),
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

    // First attempt fails with specific Firestore [unavailable] error; nothing saved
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

    // Tapping Retry keeps the same submissionId with isRetry=true -> saves exactly 1 LKR 150 debt + 1 activity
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
}

class _ScheduledEntry {
  _ScheduledEntry({
    required this.id,
    required this.title,
    required this.body,
    required this.scheduledAt,
  });

  final int id;
  final String title;
  final String body;
  final DateTime scheduledAt;
}

class _FakeNotificationScheduler implements NotificationScheduler {
  final Map<int, _ScheduledEntry> scheduled = {};
  int scheduleCalls = 0;
  bool permissionGranted = true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {
    scheduleCalls++;
    scheduled[id] = _ScheduledEntry(
      id: id,
      title: title,
      body: body,
      scheduledAt: scheduledAt,
    );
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
      // Simulate Firestore WriteBatch.commit() hanging forever when offline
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
