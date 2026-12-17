import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/debt_offset_request.dart';
import '../models/reminder_settings.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../services/reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/currencies.dart';
import '../utils/formatters.dart';
import 'app_bottom_nav_bar.dart';
import 'currency_dialogs.dart';
import 'debt_offset_widgets.dart';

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
  AppBottomNavTab? _overlayTab;

  AppBottomNavTab get _displayedTab => _overlayTab ?? widget.currentTab;
  User? get _currentUser => widget.authService.currentUser;

  String _profileInitial(User? user) {
    final displayName = user?.displayName?.trim();
    final email = user?.email?.trim() ?? '';
    if (displayName != null && displayName.isNotEmpty) {
      return String.fromCharCode(displayName.runes.first).toUpperCase();
    }
    if (email.isNotEmpty) {
      return String.fromCharCode(email.runes.first).toUpperCase();
    }
    return 'U';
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
      builder: (_) => _ReminderSettingsDialog(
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

  Future<void> _openProfileMenu() async {
    final user = _currentUser;
    final displayName = user?.displayName?.trim();
    final email = user?.email?.trim() ?? '';
    final initial = _profileInitial(user);

    String? selectedCurrencyAtTap;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return StreamBuilder<String>(
          initialData: widget.groupService.getInitialDefaultCurrency(user?.uid),
          stream: widget.groupService.streamDefaultCurrency(user?.uid),
          builder: (context, currencySnap) {
            final userDefaultCurrency = currencySnap.data ?? defaultCurrency;
            selectedCurrencyAtTap = userDefaultCurrency;

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: AppColors.ink,
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              (displayName != null && displayName.isNotEmpty)
                                  ? displayName
                                  : 'Signed-in user',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (email.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                email,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.muted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1, color: AppColors.divider),
                  const SizedBox(height: 6),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.currency_exchange,
                      size: 21,
                      color: AppColors.ink,
                    ),
                    title: Text(
                      'Default currency ($userDefaultCurrency)',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: AppColors.hint,
                    ),
                    onTap: () => Navigator.pop(sheetContext, 'default_currency'),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.logout,
                      size: 21,
                      color: AppColors.negative,
                    ),
                    title: const Text(
                      'Sign out',
                      style: TextStyle(
                        color: AppColors.negative,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () => Navigator.pop(sheetContext, 'sign_out'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (!mounted || action == null) return;

    if (action == 'default_currency') {
      await openDefaultCurrencySettingsDialog(
        context: context,
        userId: user?.uid,
        currentDefault: selectedCurrencyAtTap ?? defaultCurrency,
        groupService: widget.groupService,
      );
    } else if (action == 'sign_out') {
      await widget.reminderService.clearOnSignOut();
      await widget.authService.signOut();
      if (!widget.isRootScreen && mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  Future<void> _openNotificationsHub() async {
    final userId = _currentUser?.uid ?? 'guest_user';
    DebtOffsetRequest? selectedRequest;
    var openReminders = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return StreamBuilder<List<DebtOffsetRequest>>(
          initialData: widget.groupService.getInitialDebtOffsetRequests(userId),
          stream: widget.groupService.streamDebtOffsetRequests(userId),
          builder: (context, reqSnapshot) {
            final allRequests = reqSnapshot.data ?? const <DebtOffsetRequest>[];
            final incoming = allRequests
                .where((r) => r.isIncomingPendingFor(userId))
                .toList();
            final waiting = allRequests
                .where((r) => r.isPending && !r.isIncomingPendingFor(userId))
                .toList();
            final recentClosed =
                allRequests.where((r) => !r.isPending).take(3).toList();

            Widget buildRequestTile(
              DebtOffsetRequest req, {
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
              } else if (req.isDeclined) {
                subtitle = 'Declined · No debts changed';
              } else if (req.isCancelled) {
                subtitle = 'Cancelled · No debts changed';
              } else if (isIncoming) {
                subtitle =
                    'From ${req.requesterId == userId ? 'You' : req.nameFor(req.requesterId)} · Approval needed';
              } else {
                final acceptedCount = req.participantIds
                    .where(
                      (id) =>
                          req.approvalFor(id) == DebtOffsetApproval.accepted,
                    )
                    .length;
                subtitle = '$acceptedCount of 3 approved';
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: AppColors.subtleSurface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isIncoming
                          ? AppColors.warningBorder
                          : AppColors.border,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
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
                        fontWeight:
                            isIncoming ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        selectedRequest = req;
                        Navigator.pop(sheetCtx);
                      },
                      child: Text(isIncoming ? 'Review' : 'View'),
                    ),
                    onTap: () {
                      selectedRequest = req;
                      Navigator.pop(sheetCtx);
                    },
                  ),
                ),
              );
            }

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Notifications',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Debt offset requests',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (incoming.isEmpty &&
                        waiting.isEmpty &&
                        recentClosed.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.subtleSurface,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'No debt offset requests right now.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                      )
                    else ...[
                      for (final req in incoming)
                        buildRequestTile(req, isIncoming: true),
                      for (final req in waiting)
                        buildRequestTile(req, isIncoming: false),
                      for (final req in recentClosed)
                        buildRequestTile(req, isIncoming: false),
                    ],
                    const SizedBox(height: 12),
                    const Divider(height: 1, color: AppColors.divider),
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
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
                      onTap: () {
                        openReminders = true;
                        Navigator.pop(sheetCtx);
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (!mounted) return;

    if (openReminders) {
      await _openReminderSettings();
      return;
    }

    final reqToReview = selectedRequest;
    if (reqToReview != null) {
      final result = await showDebtOffsetRequestReviewSheet(
        context: context,
        request: reqToReview,
        currentUserId: userId,
        onRespond: (accept) => widget.groupService.respondToDebtOffsetRequest(
          requestId: reqToReview.id,
          userId: userId,
          accept: accept,
        ),
        onCancelRequest: () => widget.groupService.cancelDebtOffsetRequest(
          requestId: reqToReview.id,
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
  }

  Future<void> _handleTap(AppBottomNavTab tab) async {
    switch (tab) {
      case AppBottomNavTab.groups:
      case AppBottomNavTab.personalDebts:
        widget.onSelectRootTab?.call(tab);
        if (!widget.isRootScreen) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
        return;
      case AppBottomNavTab.notifications:
        setState(() => _overlayTab = AppBottomNavTab.notifications);
        try {
          await _openNotificationsHub();
        } finally {
          if (mounted) {
            setState(() => _overlayTab = null);
          }
        }
        return;
      case AppBottomNavTab.profile:
        setState(() => _overlayTab = AppBottomNavTab.profile);
        try {
          await _openProfileMenu();
        } finally {
          if (mounted) {
            setState(() => _overlayTab = null);
          }
        }
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';

    return StreamBuilder<List<DebtOffsetRequest>>(
      initialData:
          widget.groupService.getInitialDebtOffsetRequests(effectiveUserId),
      stream: widget.groupService.streamDebtOffsetRequests(effectiveUserId),
      builder: (context, offsetSnap) {
        final pendingIncomingCount = (offsetSnap.data ?? const [])
            .where((r) => r.isIncomingPendingFor(effectiveUserId))
            .length;
        return AppBottomNavBar(
          selectedTab: _displayedTab,
          notificationBadgeCount: pendingIncomingCount,
          onSelectTab: _handleTap,
        );
      },
    );
  }
}

class _ReminderSettingsDialog extends StatefulWidget {
  const _ReminderSettingsDialog({
    required this.initialSettings,
    required this.permissionDenied,
  });

  final ReminderSettings initialSettings;
  final bool permissionDenied;

  @override
  State<_ReminderSettingsDialog> createState() =>
      _ReminderSettingsDialogState();
}

class _ReminderSettingsDialogState extends State<_ReminderSettingsDialog> {
  static const _presetDays = [7, 14, 30];

  final _formKey = GlobalKey<FormState>();
  late bool _enabled;
  late int _selectedDays;
  late bool _isCustom;
  late final TextEditingController _customController;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialSettings.enabled;
    _selectedDays = widget.initialSettings.intervalDays;
    _isCustom = !_presetDays.contains(_selectedDays);
    _customController = TextEditingController(
      text: _selectedDays.toString(),
    );
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _save() {
    if (_enabled && _isCustom) {
      if (!_formKey.currentState!.validate()) return;
      _selectedDays = int.parse(_customController.text.trim());
    }

    Navigator.pop(
      context,
      ReminderSettings(
        enabled: _enabled,
        intervalDays: _selectedDays,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Payment reminders'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remind me about unpaid balances'),
                subtitle: Text(
                  _enabled
                      ? 'Every $_selectedDays ${_selectedDays == 1 ? 'day' : 'days'}'
                      : 'Reminders are turned off',
                ),
                value: _enabled,
                onChanged: (val) => setState(() => _enabled = val),
              ),
              if (widget.permissionDenied) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    border: Border.all(color: AppColors.warningBorder),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Notifications are currently blocked on this device. '
                    'Enable them in Android Settings to see reminders.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
              if (_enabled) ...[
                const SizedBox(height: 12),
                const Text(
                  'Reminder interval',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final days in _presetDays)
                      ChoiceChip(
                        label: Text('$days days'),
                        selected: !_isCustom && _selectedDays == days,
                        onSelected: (_) {
                          setState(() {
                            _isCustom = false;
                            _selectedDays = days;
                          });
                        },
                      ),
                    ChoiceChip(
                      label: const Text('Custom'),
                      selected: _isCustom,
                      onSelected: (_) {
                        setState(() {
                          _isCustom = true;
                          _customController.text = _selectedDays.toString();
                        });
                      },
                    ),
                  ],
                ),
                if (_isCustom) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _customController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Custom days (1–365)',
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Enter number of days';
                      }
                      final parsed = int.tryParse(val.trim());
                      if (parsed == null ||
                          parsed < ReminderSettings.minIntervalDays ||
                          parsed > ReminderSettings.maxIntervalDays) {
                        return 'Enter a whole number from 1 to 365';
                      }
                      return null;
                    },
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
