import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/screens/group_activity_screen.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/screens/personal_debts_screen.dart';
import 'package:shared_debts/screens/sign_in_screen.dart';
import 'package:shared_debts/screens/startup_loading_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/theme/app_theme.dart';
import 'package:shared_debts/widgets/app_bottom_nav_bar.dart';

class _TestAuthService extends AuthService {
  _TestAuthService({
    required this.streamFactory,
    this.testUser,
    this.onSignOut,
  });

  final Stream<User?> Function() streamFactory;
  final User? testUser;
  final Future<void> Function()? onSignOut;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges => streamFactory();

  @override
  Future<void> signOut() async {
    if (onSignOut != null) {
      await onSignOut!();
    }
  }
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

void main() {
  group('AppBottomNavBar and signed-in navigation', () {
    testWidgets(
      'GroupsScreen renders 4 icon-only capsule tabs and removes duplicate Personal debts button',
      (tester) async {
        final service = GroupService();
        await service.createGroup(
          name: 'Ella Trip',
          kind: GroupKind.trip,
          creatorId: 'uid_me',
          creatorName: 'Ahas',
        );
        final auth = _TestAuthService(
          streamFactory: () => Stream.value(null),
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

        final navBar = find.byType(AppBottomNavBar);
        expect(navBar, findsOneWidget);

        // Four icon-only tabs with tooltips and semantics, no permanent text labels
        expect(find.byTooltip('Groups'), findsOneWidget);
        expect(find.byTooltip('Personal debts'), findsOneWidget);
        expect(find.byTooltip('Notifications'), findsOneWidget);
        expect(find.byTooltip('Profile'), findsOneWidget);
        expect(
          find.descendant(of: navBar, matching: find.byType(Text)),
          findsNothing,
        );

        // Accessibility labels are exposed for every icon inside the bottom bar
        expect(
          find.descendant(
            of: navBar,
            matching: find.bySemanticsLabel('Groups'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: navBar,
            matching: find.bySemanticsLabel('Personal debts'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: navBar,
            matching: find.bySemanticsLabel('Notifications'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: navBar,
            matching: find.bySemanticsLabel('Profile'),
          ),
          findsOneWidget,
        );

        // Duplicate Personal debts card button and duplicate AppBar bell are removed
        expect(
          find.text('Balances by person across your groups'),
          findsNothing,
        );
        expect(find.byTooltip('Payment reminders'), findsNothing);

        // Default highlighted tab is Groups
        final barWidget = tester.widget<AppBottomNavBar>(navBar);
        expect(barWidget.selectedTab, AppBottomNavTab.groups);

        // Transparent area around the black bar + extendBody enabled + FAB above capsule
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.extendBody, isTrue);
        expect(
          find.descendant(
            of: navBar,
            matching: find.byWidgetPredicate(
              (w) => w is ColoredBox && w.color == AppColors.background,
            ),
          ),
          findsNothing,
        );
        final capsule = find.descendant(
          of: navBar,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color == AppColors.ink,
          ),
        );
        final fabRect = tester.getRect(find.byType(FloatingActionButton));
        final capsuleRect = tester.getRect(capsule);
        expect(fabRect.bottom, lessThanOrEqualTo(capsuleRect.top));

        // Join group uses monochrome Icons.group_add_outlined with "Join group" tooltip/semantics,
        // keeps Icons.link on group cards, and opens the invite token dialog
        expect(find.byTooltip('Join group'), findsOneWidget);
        expect(find.bySemanticsLabel('Join group'), findsOneWidget);
        expect(find.byIcon(Icons.group_add_outlined), findsOneWidget);
        expect(find.byIcon(Icons.link_outlined), findsNothing);
        expect(find.byIcon(Icons.link), findsOneWidget);
        expect(find.byIcon(Icons.login), findsNothing);

        await tester.tap(find.byTooltip('Join group'));
        await tester.pumpAndSettle();
        expect(find.text('Enter Invitation Token'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Personal debts tab switches between GroupsScreen and PersonalDebtsScreen cleanly',
      (tester) async {
        final service = GroupService();
        final group = await service.createGroup(
          name: 'Ella Trip',
          kind: GroupKind.trip,
          creatorId: 'uid_me',
          creatorName: 'Ahas',
        );
        final token = await service.createInvitation(
          groupId: group.id,
          creatorId: 'uid_me',
        );
        await service.joinGroupWithToken(token, 'uid_p', userName: 'Pramod');

        final auth = _TestAuthService(
          streamFactory: () => Stream.value(null),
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

        expect(find.text('New group'), findsOneWidget);

        // Tap Personal debts tab -> shows PersonalDebtsScreen, highlights tab, hides New group FAB
        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();

        expect(find.byType(PersonalDebtsScreen), findsOneWidget);
        expect(find.text('Pramod'), findsOneWidget);
        expect(find.text('New group'), findsNothing);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

        // Tap Groups tab -> returns to Groups home view and restores New group FAB
        await tester.tap(find.byTooltip('Groups'));
        await tester.pumpAndSettle();

        expect(find.byType(PersonalDebtsScreen), findsNothing);
        expect(find.text('Your groups'), findsOneWidget);
        expect(find.text('New group'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
      },
    );

    testWidgets(
      'Notifications tab opens Payment reminders dialog and restores active tab on close',
      (tester) async {
        final service = GroupService();
        final auth = _TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: _FakeUser(uid: 'uid_me', displayName: 'Ahas'),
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

        await tester.tap(find.byTooltip('Notifications'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Debt offset requests'), findsOneWidget);
        expect(find.text('Payment reminders'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.notifications,
        );

        await tester.tap(find.text('Payment reminders'));
        await tester.pumpAndSettle();

        expect(find.text('Remind me about unpaid balances'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.notifications,
        );

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.text('Remind me about unpaid balances'), findsNothing);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
      },
    );

    testWidgets(
      'Profile tab opens profile sheet with default currency and sign-out from any tab',
      (tester) async {
        var signOutCalled = false;
        final service = GroupService();
        final auth = _TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: _FakeUser(
            uid: 'uid_me',
            displayName: 'Ahas Gawwa',
            email: 'ahas@example.com',
          ),
          onSignOut: () async {
            signOutCalled = true;
          },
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

        // Switch to Personal debts tab first, then tap Profile
        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Profile'));
        await tester.pumpAndSettle();

        expect(find.text('Ahas Gawwa'), findsOneWidget);
        expect(find.text('ahas@example.com'), findsOneWidget);
        expect(find.text('Default currency (LKR)'), findsOneWidget);
        expect(find.text('Sign out'), findsOneWidget);

        // Open Default currency dialog from Profile sheet
        await tester.tap(find.text('Default currency (LKR)'));
        await tester.pumpAndSettle();
        expect(find.text('Default currency'), findsWidgets);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Active tab remains Personal debts after closing dialogs
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

        // Reopen Profile and tap Sign out
        await tester.tap(find.byTooltip('Profile'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign out'));
        await tester.pumpAndSettle();

        expect(signOutCalled, isTrue);
      },
    );

    testWidgets(
      'Bottom bar is hidden on StartupLoadingScreen, SignInScreen, and when keyboard is visible',
      (tester) async {
        final initCompleter = Completer<void>();
        final authController = StreamController<User?>();
        addTearDown(authController.close);

        final signedInUser = _FakeUser(
          uid: 'uid_me',
          displayName: 'Ahas Gawwa',
          email: 'ahas@example.com',
        );
        final authService = _TestAuthService(
          streamFactory: () => authController.stream,
          testUser: signedInUser,
        );

        await tester.pumpWidget(
          SharedDebtsApp(
            initializeApp: () => initCompleter.future,
            authService: authService,
            groupService: GroupService(),
            reminderService: ReminderService(
              scheduler: _FakeNotificationScheduler(),
            ),
          ),
        );

        // 1. Startup loading screen -> hidden
        expect(find.byType(StartupLoadingScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsNothing);

        // 2. Sign-in screen -> hidden
        initCompleter.complete();
        await tester.pump();
        authController.add(null);
        await tester.pumpAndSettle();

        expect(find.byType(SignInScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsNothing);

        // 3. Signed-in GroupsScreen -> visible
        authController.add(signedInUser);
        await tester.pumpAndSettle();
        expect(find.byType(GroupsScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);

        // 4. Open keyboard (non-zero bottom viewInsets) -> hidden
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: MaterialApp(
              theme: buildAppTheme(),
              home: GroupsScreen(
                authService: authService,
                groupService: GroupService(),
                reminderService: ReminderService(
                  scheduler: _FakeNotificationScheduler(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppBottomNavBar), findsNothing);
      },
    );

    testWidgets(
      'Bottom bar stays visible on GroupDetailsScreen, GroupActivityScreen, and PersonDebtDetailScreen with correct tab and working navigation',
      (tester) async {
        final service = GroupService();
        final group = await service.createGroup(
          name: 'Ella Trip',
          kind: GroupKind.trip,
          creatorId: 'uid_me',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final token = await service.createInvitation(
          groupId: group.id,
          creatorId: 'uid_me',
        );
        await service.joinGroupWithToken(token, 'uid_p', userName: 'Pramod Perera');

        final auth = _TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: _FakeUser(
            uid: 'uid_me',
            displayName: 'Ahas Gawwa',
            email: 'ahas@example.com',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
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

        // 1. Open GroupDetailsScreen -> bottom bar visible, Groups tab selected, extendBody true, FAB clears capsule
        await tester.tap(find.text('Ella Trip'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupDetailsScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).last).extendBody,
          isTrue,
        );
        final capsuleInGroup = find.descendant(
          of: find.byType(AppBottomNavBar),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color == AppColors.ink,
          ),
        );
        expect(
          tester.getRect(find.byType(FloatingActionButton)).bottom,
          lessThanOrEqualTo(tester.getRect(capsuleInGroup).top),
        );

        // 2. Open GroupActivityScreen -> bottom bar visible, Groups tab selected, extendBody true
        await tester.tap(find.text('Activity'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupActivityScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).last).extendBody,
          isTrue,
        );

        // 3. Notifications from pushed screen highlights Notifications, opens sheet, and restores Groups on close
        await tester.tap(find.byTooltip('Notifications'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Debt offset requests'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.notifications,
        );
        Navigator.of(tester.element(find.text('Debt offset requests'))).pop();
        await tester.pumpAndSettle();
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );

        // 4. Tap Personal debts tab from GroupActivityScreen -> returns to root on PersonalDebtsScreen
        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonalDebtsScreen), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

        // 5. Open PersonDebtDetailScreen -> bottom bar visible, Personal debts selected, extendBody true
        await tester.tap(find.text('Pramod'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonDebtDetailScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).last).extendBody,
          isTrue,
        );

        // 6. Profile sheet from PersonDebtDetailScreen highlights Profile, then restores Personal debts
        await tester.tap(find.byTooltip('Profile'));
        await tester.pumpAndSettle();
        expect(find.text('Default currency (LKR)'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.profile,
        );
        Navigator.of(tester.element(find.text('Sign out'))).pop();
        await tester.pumpAndSettle();
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

        // 7. Tap Groups tab from PersonDebtDetailScreen -> returns to Groups home view
        await tester.tap(find.byTooltip('Groups'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonDebtDetailScreen), findsNothing);
        expect(find.text('Your groups'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
      },
    );
  });
}
