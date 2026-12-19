import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/formatters.dart';
import '../../auth/data/auth_service.dart';
import '../../groups/data/group_service.dart';
import '../../personal_debts/models/debt_offset_request.dart';
import '../../personal_debts/presentation/debt_offset_widgets.dart';
import '../data/reminder_service.dart';
import '../models/reminder_settings.dart';
import 'reminder_settings_dialog.dart';

/// Full-page Notifications tab showing debt offset requests and payment
/// reminder settings while keeping the bottom navigation bar visible.
class NotificationsTabScreen extends StatefulWidget {
  const NotificationsTabScreen({
    super.key,
    required this.authService,
    required this.groupService,
    required this.reminderService,
  });

  final AuthService authService;
  final GroupService groupService;
  final ReminderService reminderService;

  @override
  State<NotificationsTabScreen> createState() => _NotificationsTabScreenState();
}

class _NotificationsTabScreenState extends State<NotificationsTabScreen> {
  StreamSubscription<List<DebtOffsetRequest>>? _offsetSub;
  List<DebtOffsetRequest> _requests = const [];
  String? _subscribedUserId;
  GroupService? _subscribedService;

  User? get _currentUser => widget.authService.currentUser;

  @override
  void initState() {
    super.initState();
    _syncSubscription();
  }

  @override
  void didUpdateWidget(covariant NotificationsTabScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    if (_subscribedUserId != effectiveUserId ||
        _subscribedService != widget.groupService) {
      _syncSubscription();
    }
  }

  @override
  void dispose() {
    _offsetSub?.cancel();
    super.dispose();
  }

  void _syncSubscription() {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';
    if (_offsetSub != null &&
        _subscribedUserId == effectiveUserId &&
        _subscribedService == widget.groupService) {
      return;
    }
    _offsetSub?.cancel();
    _subscribedUserId = effectiveUserId;
    _subscribedService = widget.groupService;
    _requests =
        widget.groupService.getInitialDebtOffsetRequests(effectiveUserId) ??
            const [];
    _offsetSub = widget.groupService
        .streamDebtOffsetRequests(effectiveUserId)
        .listen(
      (requests) {
        if (!mounted) return;
        setState(() => _requests = requests);
      },
      onError: (_) {},
    );
  }

  Future<void> _openReminderSettings() async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to manage your personal reminder settings'),
        ),
      );
      return;
    }

    ReminderSettings initial;
    try {
      initial = await widget.groupService.getReminderSettings(userId);
    } catch (_) {
      initial = const ReminderSettings();
    }

    if (!mounted) return;

    final updated = await showDialog<ReminderSettings>(
      context: context,
      builder: (_) => ReminderSettingsDialog(
        initialSettings: initial,
        permissionDenied: !widget.reminderService.hasPermission,
      ),
    );

    if (!mounted || updated == null) return;

    try {
      await widget.groupService.saveReminderSettings(
        userId: userId,
        settings: updated,
      );

      bool granted = true;
      if (updated.enabled) {
        granted = await widget.reminderService.requestPermission();
      }
      await widget.reminderService.refreshAllGroups(
        userId: userId,
        groupService: widget.groupService,
      );

      if (!mounted) return;
      if (updated.enabled && !granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Reminder saved, but notifications are blocked. Enable '
              'notification permission in device settings.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated.enabled
                  ? 'Reminders set to every ${updated.intervalDays} '
                      '${updated.intervalDays == 1 ? 'day' : 'days'}'
                  : 'Payment reminders turned off',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save reminder settings: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _reviewRequest(DebtOffsetRequest req) async {
    final userId = _currentUser?.uid ?? 'guest_user';
    final result = await showDebtOffsetRequestReviewSheet(
      context: context,
      request: req,
      currentUserId: userId,
      onRespond: (accept) => widget.groupService.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: userId,
        accept: accept,
      ),
      onCancelRequest: () => widget.groupService.cancelDebtOffsetRequest(
        requestId: req.id,
        userId: userId,
      ),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.outcome == DebtOffsetActionOutcome.outdated
            ? AppColors.warning
            : null,
      ),
    );
  }

  Widget _buildRequestTile(
    DebtOffsetRequest req, {
    required String userId,
    required bool isIncoming,
  }) {
    final circleText = formatDebtOffsetCircleText(
      participantIds: req.participantIds,
      participantNames: req.participantNames,
      currentUserId: userId,
    );
    final amountText = formatAmount(
      req.offsetAmount,
      currency: req.currency,
    );
    final String subtitle;
    if (req.isOutdated) {
      subtitle = 'Out of date · Tap to view details';
    } else if (req.isApplied) {
      subtitle = 'Applied · Debts updated';
    } else if (req.isRejected) {
      subtitle = 'Rejected · No debts changed';
    } else if (req.isCancelled) {
      subtitle = 'Cancelled · No debts changed';
    } else if (isIncoming) {
      subtitle =
          'From ${req.requesterId == userId ? 'You' : req.nameFor(req.requesterId)} · Approval needed';
    } else {
      final acceptedCount = req.participantIds
          .where((id) => req.approvalFor(id) == DebtOffsetApproval.accepted)
          .length;
      subtitle = '$acceptedCount of 3 approved';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isIncoming ? AppColors.warningBorder : AppColors.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 4,
          ),
          title: Text(
            '$circleText · $amountText',
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: isIncoming ? AppColors.warning : AppColors.muted,
              fontWeight: isIncoming ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          trailing: TextButton(
            onPressed: () => _reviewRequest(req),
            child: Text(isIncoming ? 'Review' : 'View'),
          ),
          onTap: () => _reviewRequest(req),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final userId = _currentUser?.uid ?? 'guest_user';
    final incoming =
        _requests.where((r) => r.isIncomingPendingFor(userId)).toList();
    final waiting = _requests
        .where((r) => r.isPending && !r.isIncomingPendingFor(userId))
        .toList();
    final recentClosed =
        _requests.where((r) => !r.isPending).take(5).toList();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Notifications'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          AppBottomNavBar.bottomScrollPadding(context),
        ),
        children: [
          const Text(
            'Debt offset requests',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 8),
          if (incoming.isEmpty && waiting.isEmpty && recentClosed.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: AppColors.cardDecoration(radius: 16),
              child: const Text(
                'No debt offset requests right now.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              ),
            )
          else ...[
            for (final req in incoming)
              _buildRequestTile(req, userId: userId, isIncoming: true),
            for (final req in waiting)
              _buildRequestTile(req, userId: userId, isIncoming: false),
            for (final req in recentClosed)
              _buildRequestTile(req, userId: userId, isIncoming: false),
          ],
          const SizedBox(height: 16),
          const Text(
            'Preferences',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: AppColors.cardDecoration(radius: 16),
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                leading: const Icon(
                  Icons.notifications_outlined,
                  color: AppColors.ink,
                ),
                title: const Text(
                  'Payment reminders',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                subtitle: const Text(
                  'Manage unpaid balance notification schedule',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.muted,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  color: AppColors.hint,
                ),
                onTap: _openReminderSettings,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
