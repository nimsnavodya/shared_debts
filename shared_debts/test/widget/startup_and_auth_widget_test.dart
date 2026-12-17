import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app/app.dart';
import 'package:shared_debts/app/theme/app_theme.dart';
import 'package:shared_debts/features/auth/presentation/sign_in_screen.dart';
import 'package:shared_debts/features/auth/presentation/startup_loading_screen.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/group_details_screen.dart';
import 'package:shared_debts/features/groups/presentation/groups_screen.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';

import '../helpers/test_fakes.dart';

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
    final testAuth = TestAuthService(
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

  testWidgets(
      'Shows StartupLoadingScreen while Firebase initializes and auth resolves, then opens GroupsScreen and never reappears on navigation',
      (tester) async {
    final initCompleter = Completer<void>();
    final authController = StreamController<User?>();
    addTearDown(authController.close);

    final signedInUser = FakeUser(uid: 'u1', displayName: 'Nimsara Navodya');
    final authService = StreamAuthService(
      streamFactory: () => authController.stream,
      user: signedInUser,
    );
    final groupService = GroupService();
    await groupService.createGroup(
      name: 'Ella Trip',
      kind: GroupKind.trip,
      creatorId: 'u1',
      creatorName: 'Nimsara',
    );

    await tester.pumpWidget(
      SharedDebtsApp(
        initializeApp: () => initCompleter.future,
        authService: authService,
        groupService: groupService,
        reminderService: ReminderService(
          scheduler: NoOpNotificationScheduler(),
        ),
      ),
    );

    expect(find.byType(StartupLoadingScreen), findsOneWidget);
    expect(find.byType(Text), findsNothing);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.fit, BoxFit.contain);
    final spinner = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(spinner.color, AppColors.mintAccent);

    initCompleter.complete();
    await tester.pump();
    expect(find.byType(StartupLoadingScreen), findsOneWidget);

    authController.add(signedInUser);
    await tester.pumpAndSettle();
    expect(find.byType(StartupLoadingScreen), findsNothing);
    expect(find.byType(GroupsScreen), findsOneWidget);
    expect(find.text('Ella Trip'), findsOneWidget);

    await tester.tap(find.text('Ella Trip'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupDetailsScreen), findsOneWidget);
    expect(find.byType(StartupLoadingScreen), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(GroupsScreen), findsOneWidget);
    expect(find.byType(StartupLoadingScreen), findsNothing);
  });

  testWidgets('Opens SignInScreen immediately when user is signed out',
      (tester) async {
    final authController = StreamController<User?>();
    addTearDown(authController.close);

    final authService = StreamAuthService(
      streamFactory: () => authController.stream,
      user: null,
    );

    await tester.pumpWidget(
      SharedDebtsApp(
        initializeApp: () async {},
        authService: authService,
      ),
    );
    await tester.pump();

    expect(find.byType(StartupLoadingScreen), findsOneWidget);

    authController.add(null);
    await tester.pumpAndSettle();

    expect(find.byType(StartupLoadingScreen), findsNothing);
    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets('Shows clear error and Retry button when Firebase startup fails',
      (tester) async {
    int attempts = 0;
    final authService = StreamAuthService(
      streamFactory: () => Stream.value(null),
      user: null,
    );

    await tester.pumpWidget(
      SharedDebtsApp(
        initializeApp: () async {
          attempts++;
          if (attempts == 1) {
            throw Exception('Firebase init failed');
          }
        },
        authService: authService,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StartupLoadingScreen), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Could not start the app'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.byType(StartupLoadingScreen), findsNothing);
    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets('Shows clear error and Retry when auth check fails',
      (tester) async {
    int calls = 0;
    final authService = StreamAuthService(
      streamFactory: () {
        calls++;
        if (calls == 1) {
          return Stream<User?>.error(Exception('Auth check failed'));
        }
        return Stream<User?>.value(null);
      },
      user: null,
    );

    await tester.pumpWidget(
      SharedDebtsApp(
        initializeApp: () async {},
        authService: authService,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StartupLoadingScreen), findsOneWidget);
    expect(find.text('Could not start the app'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets(
      'StartupLoadingScreen stays responsive on narrow and landscape phones',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: StartupLoadingScreen()),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpWidget(
      const MaterialApp(home: StartupLoadingScreen()),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
