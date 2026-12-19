import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app/app.dart';
import 'package:shared_debts/app/navigation/app_bottom_nav_bar.dart';
import 'package:shared_debts/app/theme/app_theme.dart';
import 'package:shared_debts/features/activity/presentation/group_activity_screen.dart';
import 'package:shared_debts/features/auth/presentation/profile_tab_screen.dart';
import 'package:shared_debts/features/auth/presentation/sign_in_screen.dart';
import 'package:shared_debts/features/auth/presentation/startup_loading_screen.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';
import 'package:shared_debts/features/notifications/presentation/notifications_tab_screen.dart';
import 'package:shared_debts/features/personal_debts/presentation/personal_debts_screen.dart';

import '../helpers/test_fakes.dart';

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
        final auth = TestAuthService(
          streamFactory: () => Stream.value(null),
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

        final navBar = find.byType(AppBottomNavBar);
        expect(navBar, findsOneWidget);

        expect(find.byTooltip('Groups'), findsOneWidget);
        expect(find.byTooltip('Personal debts'), findsOneWidget);
        expect(find.byTooltip('Notifications'), findsOneWidget);
        expect(find.byTooltip('Profile'), findsOneWidget);
        expect(
          find.descendant(of: navBar, matching: find.byType(Text)),
          findsNothing,
        );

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

        expect(
          find.text('Balances by person across your groups'),
          findsNothing,
        );
        expect(find.byTooltip('Payment reminders'), findsNothing);

        final barWidget = tester.widget<AppBottomNavBar>(navBar);
        expect(barWidget.selectedTab, AppBottomNavTab.groups);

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

        final auth = TestAuthService(
          streamFactory: () => Stream.value(null),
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

        expect(find.text('New group'), findsOneWidget);

        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();

        expect(find.byType(PersonalDebtsScreen), findsOneWidget);
        expect(find.text('Pramod'), findsOneWidget);
        expect(find.text('New group'), findsNothing);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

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
      'Notifications tab opens full NotificationsTabScreen with bottom bar visible and opens Payment reminders dialog',
      (tester) async {
        final service = GroupService();
        final auth = TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: FakeUser(uid: 'uid_me', displayName: 'Ahas'),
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

        await tester.tap(find.byTooltip('Notifications'));
        await tester.pumpAndSettle();

        expect(find.byType(NotificationsTabScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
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
        expect(find.byType(NotificationsTabScreen), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.notifications,
        );
      },
    );

    testWidgets(
      'Profile tab opens full ProfileTabScreen with bottom bar visible, default currency, and sign-out',
      (tester) async {
        var signOutCalled = false;
        final service = GroupService();
        final auth = TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: FakeUser(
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
                scheduler: FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Profile'));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileTabScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.profile,
        );
        expect(find.text('Ahas Gawwa'), findsOneWidget);
        expect(find.text('ahas@example.com'), findsOneWidget);
        expect(find.text('Default currency (LKR)'), findsOneWidget);
        expect(find.text('Sign out'), findsOneWidget);

        await tester.tap(find.text('Default currency (LKR)'));
        await tester.pumpAndSettle();
        expect(find.text('Default currency'), findsWidgets);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileTabScreen), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.profile,
        );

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

        final signedInUser = FakeUser(
          uid: 'uid_me',
          displayName: 'Ahas Gawwa',
          email: 'ahas@example.com',
        );
        final authService = TestAuthService(
          streamFactory: () => authController.stream,
          testUser: signedInUser,
        );

        await tester.pumpWidget(
          SharedDebtsApp(
            initializeApp: () => initCompleter.future,
            authService: authService,
            groupService: GroupService(),
            reminderService: ReminderService(
              scheduler: FakeNotificationScheduler(),
            ),
          ),
        );

        expect(find.byType(StartupLoadingScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsNothing);

        initCompleter.complete();
        await tester.pump();
        authController.add(null);
        await tester.pumpAndSettle();

        expect(find.byType(SignInScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsNothing);

        authController.add(signedInUser);
        await tester.pumpAndSettle();
        expect(find.byType(GroupsScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);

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
                  scheduler: FakeNotificationScheduler(),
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

        final auth = TestAuthService(
          streamFactory: () => Stream.value(null),
          testUser: FakeUser(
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
                scheduler: FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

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

        await tester.tap(find.byTooltip('Notifications'));
        await tester.pumpAndSettle();
        expect(find.byType(NotificationsTabScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(find.text('Debt offset requests'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.notifications,
        );

        await tester.tap(find.byTooltip('Personal debts'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonalDebtsScreen), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.personalDebts,
        );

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

        await tester.tap(find.byTooltip('Profile'));
        await tester.pumpAndSettle();
        expect(find.byType(ProfileTabScreen), findsOneWidget);
        expect(find.byType(AppBottomNavBar), findsOneWidget);
        expect(find.text('Default currency (LKR)'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.profile,
        );

        await tester.tap(find.byTooltip('Groups'));
        await tester.pumpAndSettle();
        expect(find.byType(PersonDebtDetailScreen), findsNothing);
        expect(find.byType(ProfileTabScreen), findsNothing);
        expect(find.text('Your groups'), findsOneWidget);
        expect(
          tester.widget<AppBottomNavBar>(find.byType(AppBottomNavBar)).selectedTab,
          AppBottomNavTab.groups,
        );
      },
    );
  });
}
