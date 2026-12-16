import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/app.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/screens/group_details_screen.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/screens/sign_in_screen.dart';
import 'package:shared_debts/screens/startup_loading_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/theme/app_theme.dart';

class _StreamAuthService extends AuthService {
  _StreamAuthService({
    required this.streamFactory,
    this.user,
  });

  final Stream<User?> Function() streamFactory;
  User? user;

  @override
  User? get currentUser => user;

  @override
  Stream<User?> get authStateChanges => streamFactory();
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

class _NoOpNotificationScheduler implements NotificationScheduler {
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
  testWidgets(
      'Shows StartupLoadingScreen while Firebase initializes and auth resolves, then opens GroupsScreen and never reappears on navigation',
      (tester) async {
    final initCompleter = Completer<void>();
    final authController = StreamController<User?>();
    addTearDown(authController.close);

    final signedInUser = _FakeUser(uid: 'u1', displayName: 'Nimsara Navodya');
    final authService = _StreamAuthService(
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
          scheduler: _NoOpNotificationScheduler(),
        ),
      ),
    );

    // 1. During Firebase initialization: branded logo + mint spinner, no extra text
    expect(find.byType(StartupLoadingScreen), findsOneWidget);
    expect(find.byType(Text), findsNothing);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.fit, BoxFit.contain);
    final spinner = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(spinner.color, AppColors.mintAccent);

    // 2. Firebase finishes, auth check still waiting -> still on StartupLoadingScreen
    initCompleter.complete();
    await tester.pump();
    expect(find.byType(StartupLoadingScreen), findsOneWidget);

    // 3. Auth emits signed-in user -> opens GroupsScreen immediately
    authController.add(signedInUser);
    await tester.pumpAndSettle();
    expect(find.byType(StartupLoadingScreen), findsNothing);
    expect(find.byType(GroupsScreen), findsOneWidget);
    expect(find.text('Ella Trip'), findsOneWidget);

    // 4. Normal navigation between screens does NOT show StartupLoadingScreen again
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

    final authService = _StreamAuthService(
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
    final authService = _StreamAuthService(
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

    // Error state shown instead of endless spinner
    expect(find.byType(StartupLoadingScreen), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Could not start the app'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    // Tapping Retry re-runs initialization and proceeds to SignInScreen
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.byType(StartupLoadingScreen), findsNothing);
    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets('Shows clear error and Retry when auth check fails',
      (tester) async {
    int calls = 0;
    final authService = _StreamAuthService(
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

  testWidgets('StartupLoadingScreen stays responsive on narrow and landscape phones',
      (tester) async {
    // Narrow portrait phone (320 x 568)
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

    // Compact landscape phone (568 x 320)
    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpWidget(
      const MaterialApp(home: StartupLoadingScreen()),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
