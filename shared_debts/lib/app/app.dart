import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../features/auth/data/auth_service.dart';
import '../features/auth/presentation/sign_in_screen.dart';
import '../features/auth/presentation/startup_loading_screen.dart';
import '../features/groups/data/group_service.dart';
import '../features/groups/presentation/groups_screen.dart';
import '../features/notifications/data/push_notification_service.dart';
import '../features/notifications/data/reminder_service.dart';
import 'theme/app_theme.dart';

class SharedDebtsApp extends StatelessWidget {
  const SharedDebtsApp({
    super.key,
    this.authService,
    this.groupService,
    this.reminderService,
    this.pushNotificationService,
    this.initializeApp,
    this.home,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;
  final PushNotificationService? pushNotificationService;
  final Future<void> Function()? initializeApp;
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Shared Debts',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: home ??
          _StartupGate(
            authService: authService,
            groupService: groupService,
            reminderService: reminderService,
            pushNotificationService: pushNotificationService,
            initializeApp: initializeApp,
          ),
    );
  }
}

class _StartupGate extends StatefulWidget {
  const _StartupGate({
    this.authService,
    this.groupService,
    this.reminderService,
    this.pushNotificationService,
    this.initializeApp,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;
  final PushNotificationService? pushNotificationService;
  final Future<void> Function()? initializeApp;

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  late bool _isInitializing;
  String? _initError;
  AuthService? _authService;
  Stream<User?>? _authStream;
  int _attempt = 0;
  String? _lastSignedInUid;

  @override
  void initState() {
    super.initState();
    if (widget.initializeApp != null) {
      _isInitializing = true;
      _runInitialization();
    } else {
      _isInitializing = false;
      _setupAuthStream();
    }
  }

  @override
  void didUpdateWidget(covariant _StartupGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authService != oldWidget.authService &&
        !_isInitializing &&
        _initError == null) {
      _setupAuthStream();
    }
  }

  void _setupAuthStream() {
    final service = widget.authService ?? AuthService();
    _authService = service;
    _authStream = service.authStateChanges;
  }

  Future<void> _runInitialization() async {
    final attempt = ++_attempt;
    try {
      await widget.initializeApp!();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _isInitializing = false;
        _initError = null;
        _setupAuthStream();
      });
    } catch (e) {
      debugPrint('StartupGate: Initialization failed: $e');
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _isInitializing = false;
        _initError =
            'Check your internet connection and try again.';
      });
    }
  }

  void _retryInitialization() {
    setState(() {
      _isInitializing = true;
      _initError = null;
    });
    _runInitialization();
  }

  void _retryAuthCheck() {
    setState(() {
      _setupAuthStream();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isInitializing) {
      return const StartupLoadingScreen();
    }

    if (_initError != null) {
      return StartupLoadingScreen(
        errorMessage: _initError,
        onRetry: _retryInitialization,
      );
    }

    final authService = _authService!;
    return StreamBuilder<User?>(
      stream: _authStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return StartupLoadingScreen(
            errorMessage:
                'Unable to check your sign-in status. Please try again.',
            onRetry: _retryAuthCheck,
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const StartupLoadingScreen();
        }

        final user = snapshot.data;
        if (user?.uid != _lastSignedInUid) {
          if (_lastSignedInUid != null) {
            widget.groupService?.clearCache();
          }
          _lastSignedInUid = user?.uid;
        }
        if (user == null) {
          return SignInScreen(authService: authService);
        }

        return GroupsScreen(
          key: ValueKey(user.uid),
          authService: authService,
          groupService: widget.groupService,
          reminderService: widget.reminderService,
          pushNotificationService: widget.pushNotificationService,
        );
      },
    );
  }
}
