import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../features/auth/data/auth_service.dart';
import '../../features/auth/presentation/profile_tab_screen.dart';
import '../../features/groups/data/group_service.dart';
import '../../features/groups/presentation/currency_dialogs.dart';
import '../../features/notifications/data/reminder_service.dart';
import '../../features/notifications/presentation/notifications_tab_screen.dart';
import '../../features/personal_debts/models/debt_offset_request.dart';
import '../theme/app_theme.dart';
import 'app_bottom_nav_bar.dart';

/// Opens the personal default-currency picker dialog and persists changes for
/// [userId].
Future<void> openDefaultCurrencySettingsDialog({
  required BuildContext context,
  required String? userId,
  required String currentDefault,
  required GroupService groupService,
}) async {
  if (userId == null || userId.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Sign in to manage your default currency'),
      ),
    );
    return;
  }

  final chosen = await showDialog<String>(
    context: context,
    builder: (_) => DefaultCurrencyDialog(
      currentDefaultCurrency: currentDefault,
    ),
  );

  if (!context.mounted || chosen == null || chosen == currentDefault) return;

  try {
    await groupService.setDefaultCurrency(
      userId: userId,
      currency: chosen,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Default currency set to $chosen for new groups',
        ),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Failed to save default currency: $e'),
        backgroundColor: AppColors.negative,
      ),
    );
  }
}

/// Shared bottom navigation bar for all signed-in screens, handling root tab
/// switching, popping pushed routes back to root tabs, notifications/reminders,
/// and profile/sign-out actions.
class SignedInNavBar extends StatefulWidget {
  const SignedInNavBar({
    super.key,
    required this.currentTab,
    required this.authService,
    required this.groupService,
    required this.reminderService,
    this.onSelectRootTab,
    this.isRootScreen = false,
  });

  final AppBottomNavTab currentTab;
  final AuthService authService;
  final GroupService groupService;
  final ReminderService reminderService;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;
  final bool isRootScreen;

  @override
  State<SignedInNavBar> createState() => _SignedInNavBarState();
}

class _SignedInNavBarState extends State<SignedInNavBar> {
  StreamSubscription<List<DebtOffsetRequest>>? _offsetSub;
  late final ValueNotifier<List<DebtOffsetRequest>> _offsetRequestsNotifier;
  String? _subscribedUserId;
  GroupService? _subscribedGroupService;
  bool _syncScheduled = false;

  User? get _currentUser => widget.authService.currentUser;

  @override
  void initState() {
    super.initState();
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    _offsetRequestsNotifier = ValueNotifier<List<DebtOffsetRequest>>(
      widget.groupService.getInitialDebtOffsetRequests(effectiveUserId) ??
          const [],
    );
    _syncOffsetSubscription();
  }

  @override
  void didUpdateWidget(covariant SignedInNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    if (_subscribedUserId != effectiveUserId ||
        _subscribedGroupService != widget.groupService) {
      _syncOffsetSubscription(seedFromService: false);
      final initial =
          widget.groupService.getInitialDebtOffsetRequests(effectiveUserId);
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _offsetRequestsNotifier.value = initial;
        });
      }
    }
  }

  @override
  void dispose() {
    _offsetSub?.cancel();
    _offsetRequestsNotifier.dispose();
    super.dispose();
  }

  void _syncOffsetSubscription({bool seedFromService = true}) {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    if (_offsetSub != null &&
        _subscribedUserId == effectiveUserId &&
        _subscribedGroupService == widget.groupService) {
      return;
    }
    _offsetSub?.cancel();
    _subscribedUserId = effectiveUserId;
    _subscribedGroupService = widget.groupService;
    if (seedFromService) {
      _offsetRequestsNotifier.value =
          widget.groupService.getInitialDebtOffsetRequests(effectiveUserId) ??
              const [];
    }
    _offsetSub = widget.groupService
        .streamDebtOffsetRequests(effectiveUserId)
        .listen(
      (requests) {
        if (!mounted) return;
        _offsetRequestsNotifier.value = requests;
      },
      onError: (_) {},
    );
  }

  void _handleTap(AppBottomNavTab tab) {
    if (widget.onSelectRootTab != null) {
      widget.onSelectRootTab!(tab);
      if (!widget.isRootScreen) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }

    if (tab == AppBottomNavTab.groups ||
        tab == AppBottomNavTab.personalDebts) {
      if (!widget.isRootScreen) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }

    if (tab == widget.currentTab) return;

    final Widget page = tab == AppBottomNavTab.notifications
        ? NotificationsTabScreen(
            authService: widget.authService,
            groupService: widget.groupService,
            reminderService: widget.reminderService,
          )
        : ProfileTabScreen(
            authService: widget.authService,
            groupService: widget.groupService,
            reminderService: widget.reminderService,
          );

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeContext) => Scaffold(
          backgroundColor: AppColors.background,
          extendBody: true,
          body: page,
          bottomNavigationBar: SignedInNavBar(
            currentTab: tab,
            authService: widget.authService,
            groupService: widget.groupService,
            reminderService: widget.reminderService,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    if ((_subscribedUserId != effectiveUserId ||
            _subscribedGroupService != widget.groupService) &&
        !_syncScheduled) {
      _syncScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncScheduled = false;
        if (mounted) {
          _syncOffsetSubscription();
        }
      });
    }

    return ValueListenableBuilder<List<DebtOffsetRequest>>(
      valueListenable: _offsetRequestsNotifier,
      builder: (context, requests, _) {
        final pendingIncomingCount = requests
            .where((r) => r.isIncomingPendingFor(effectiveUserId))
            .length;
        return AppBottomNavBar(
          selectedTab: widget.currentTab,
          notificationBadgeCount: pendingIncomingCount,
          onSelectTab: _handleTap,
        );
      },
    );
  }
}
