import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_debts/features/auth/data/auth_service.dart';
import 'package:shared_debts/features/notifications/data/reminder_service.dart';

class FakeUser implements User {
  FakeUser({
    required this.uid,
    this.displayName,
    this.email,
    this.photoURL,
  });

  @override
  final String uid;

  @override
  final String? displayName;

  @override
  final String? email;

  @override
  final String? photoURL;

  @override
  List<UserInfo> get providerData => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TestAuthService extends AuthService {
  TestAuthService({
    this.testUser,
    Stream<User?>? authStream,
    this.streamFactory,
    this.onSignIn,
    this.onSignOut,
  }) : _authStream = authStream;

  final User? testUser;
  final Stream<User?>? _authStream;
  final Stream<User?> Function()? streamFactory;
  final Future<UserCredential?> Function()? onSignIn;
  final Future<void> Function()? onSignOut;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges =>
      streamFactory != null ? streamFactory!() : (_authStream ?? Stream.value(testUser));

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

class StreamAuthService extends AuthService {
  StreamAuthService({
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

class ScheduledReminderEntry {
  ScheduledReminderEntry({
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

class FakeNotificationScheduler implements NotificationScheduler {
  final Map<int, ScheduledReminderEntry> scheduled = {};
  final List<int> cancelledIds = [];
  int scheduleCalls = 0;
  int cancelAllCalls = 0;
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
    scheduled[id] = ScheduledReminderEntry(
      id: id,
      title: title,
      body: body,
      scheduledAt: scheduledAt,
    );
  }

  @override
  Future<void> cancelReminder(int id) async {
    scheduled.remove(id);
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAll() async {
    scheduled.clear();
    cancelAllCalls++;
  }
}

class NoOpNotificationScheduler implements NotificationScheduler {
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
