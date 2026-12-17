import 'dart:async';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/debt.dart';
import '../models/group.dart';
import '../models/payment.dart';
import '../models/trip_expense.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../services/reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/currencies.dart';
import '../utils/formatters.dart';
import '../widgets/app_bottom_nav_bar.dart';
import '../widgets/currency_dialogs.dart';
import '../widgets/signed_in_nav_bar.dart';
import 'group_activity_screen.dart';

class GroupDetailsScreen extends StatefulWidget {
  const GroupDetailsScreen({
    super.key,
    required this.group,
    this.groupService,
    this.authService,
    this.reminderService,
    this.onSelectRootTab,
  });

  final Group group;
  final GroupService? groupService;
  final AuthService? authService;
  final ReminderService? reminderService;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen> {
  late GroupService _groupService;
  late AuthService _authService;
  late ReminderService _reminderService;
  String? _lastSyncedNameSignature;

  @override
  void initState() {
    super.initState();
    _groupService = widget.groupService ?? GroupService();
    _authService = widget.authService ?? AuthService();
    _reminderService = widget.reminderService ?? ReminderService();

    _scheduleCurrentUserProfileNameSync(widget.group);
  }

  void _scheduleCurrentUserProfileNameSync(Group group) {
    final user = _currentUser;
    if (user == null || user.uid.trim().isEmpty || user.uid == 'guest_user') {
      return;
    }
    final firstName = extractUserFirstName(user);
    if (firstName == null) return;
    if (!group.memberIds.contains(user.uid)) return;
    final stored = group.memberNames[user.uid];
    if (stored == firstName) return;

    final signature = '${group.id}|${user.uid}|$firstName|${stored ?? ''}';
    if (_lastSyncedNameSignature == signature) return;
    _lastSyncedNameSignature = signature;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _groupService.syncMemberProfileName(
        groupId: group.id,
        userId: user.uid,
        displayName: firstName,
      );
    });
  }

  @override
  void didUpdateWidget(covariant GroupDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groupService != oldWidget.groupService) {
      _groupService = widget.groupService ?? GroupService();
    }
    if (widget.authService != oldWidget.authService) {
      _authService = widget.authService ?? AuthService();
    }
    if (widget.reminderService != oldWidget.reminderService) {
      _reminderService = widget.reminderService ?? ReminderService();
    }
  }

  User? get _currentUser => _authService.currentUser;

  bool _isCurrentUser(String? memberId) {
    final uid = _currentUser?.uid;
    return uid != null && memberId != null && memberId.trim() == uid;
  }

  Group _activeGroup = const Group(
    id: '',
    name: '',
    kind: GroupKind.shared,
    memberCount: 0,
  );

  String _formatMemberLabel(String memberId) {
    final group = _activeGroup.id.isNotEmpty ? _activeGroup : widget.group;
    return formatMemberLabel(
      memberId: memberId,
      group: group,
      currentUser: _currentUser,
    );
  }

  String _formatMemberObjectLabel(String memberId) {
    return _isCurrentUser(memberId) ? 'you' : _formatMemberLabel(memberId);
  }

  String _formatNeedsToPaySentence(String payerId, String recipientId) {
    final payer = _formatMemberLabel(payerId);
    final recipient = _formatMemberObjectLabel(recipientId);
    final verb = _isCurrentUser(payerId) ? 'need to pay' : 'needs to pay';
    return '$payer $verb $recipient';
  }

  String _activeCurrency = defaultCurrency;

  String _formatAmount(double amount) =>
      formatAmount(amount, currency: _activeCurrency);

  Future<void> _openGroupCurrencySettings(Group group) async {
    final userId = _currentUser?.uid;
    final isCreator =
        userId != null && userId.isNotEmpty && userId == group.creatorId;

    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => GroupCurrencyDialog(
        groupName: group.name,
        currentCurrency: group.effectiveCurrency,
        isCreator: isCreator,
      ),
    );

    if (!mounted || chosen == null || !isCreator) return;

    try {
      await _groupService.setGroupCurrency(
        groupId: group.id,
        userId: userId,
        currency: chosen,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Group currency changed to $chosen (label only, amounts unchanged)',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update group currency: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  void _openActivityHistory(Group group) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupActivityScreen(
          group: group,
          groupService: _groupService,
          authService: _authService,
          reminderService: _reminderService,
          onSelectRootTab: widget.onSelectRootTab,
        ),
      ),
    );
  }

  Future<void> _openAddDebtDialog() async {
    final group = _activeGroup.id.isNotEmpty ? _activeGroup : widget.group;
    final members = group.memberIds.toSet().toList();
    if (members.length < 2) {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Need at least 2 members'),
          content: const Text(
            'To record a debt, you need at least two members in this group. '
            'Invite another member to join first!',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final groupCurrency = group.effectiveCurrency;
    final savedCount = await showDialog<int>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _AddDebtDialog(
        members: members,
        currentUserId: _currentUser?.uid,
        formatMemberLabel: _formatMemberLabel,
        formatMemberObjectLabel: _formatMemberObjectLabel,
        formatAmount: _formatAmount,
        currency: groupCurrency,
        onSave: (result) async {
          final creatorId = _currentUser?.uid ?? 'guest_user';
          await _groupService.addDebts(
            groupId: group.id,
            creditorId: result.creditorId,
            debtorIds: result.debtorIds,
            totalAmount: result.totalAmount,
            currency: groupCurrency,
            note: result.note,
            creatorId: creatorId,
            submissionId: result.submissionId,
            isRetry: result.isRetry,
          );
        },
      ),
    );

    if (!mounted || savedCount == null || savedCount <= 0) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          savedCount == 1
              ? 'Debt added successfully'
              : '$savedCount debts added successfully',
        ),
      ),
    );
  }

  Future<void> _openAddExpenseDialog() async {
    final group = _activeGroup.id.isNotEmpty ? _activeGroup : widget.group;
    final members = group.memberIds;
    if (members.isEmpty) return;

    final result = await showDialog<_AddExpenseResult>(
      context: context,
      builder: (_) => _AddExpenseDialog(
        members: members,
        currentUserId: _currentUser?.uid,
        formatMemberLabel: _formatMemberLabel,
        formatAmount: _formatAmount,
        currency: _activeCurrency,
      ),
    );

    if (!mounted || result == null) return;

    try {
      final creatorId = _currentUser?.uid ?? 'guest_user';
      await _groupService.addExpense(
        groupId: widget.group.id,
        title: result.title,
        amount: result.amount,
        paidById: result.paidById,
        participantIds: result.participantIds,
        note: result.note,
        creatorId: creatorId,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Expense added successfully')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to add expense: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _shareInvitation() async {
    final user = _currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You must be signed in to invite'),
          backgroundColor: AppColors.negative,
        ),
      );
      return;
    }

    try {
      final token = await _groupService.createInvitation(
        groupId: widget.group.id,
        creatorId: user.uid,
      );
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Invitation Token'),
          content: SelectableText(token),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: token));
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Token copied to clipboard')),
                );
              },
              child: const Text('Copy'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to create invitation: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _confirmAndDeleteGroup(Group group) async {
    final userId = _currentUser?.uid;
    if (userId == null ||
        userId.isEmpty ||
        userId != group.creatorId ||
        !group.memberIds.contains(userId)) {
      return;
    }

    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeleteGroupDialog(
        groupName: group.name,
        onConfirmDelete: () async {
          await _groupService.deleteGroup(
            groupId: group.id,
            userId: userId,
          );
          await _reminderService.cancelForGroup(group.id);
        },
      ),
    );

    if (!mounted || deleted != true) return;

    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(content: Text('Deleted "${group.name}"')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Group?>(
      initialData:
          _groupService.getInitialGroup(widget.group.id) ?? widget.group,
      stream: _groupService.streamGroup(widget.group.id),
      builder: (context, groupSnapshot) {
        final group = groupSnapshot.data ?? widget.group;
        _activeGroup = group;
        _scheduleCurrentUserProfileNameSync(group);
        final groupCurrency = group.effectiveCurrency;
        _activeCurrency = groupCurrency;
        final isTrip = group.kind == GroupKind.trip;
        final currentUid = _currentUser?.uid;
        final isCreator = currentUid != null &&
            currentUid.isNotEmpty &&
            currentUid == group.creatorId &&
            group.memberIds.contains(currentUid);
        final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

        return Scaffold(
          backgroundColor: AppColors.background,
          extendBody: true,
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    letterSpacing: -0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${isTrip ? 'Trip' : 'Shared group'} · ${group.memberCount} ${group.memberCount == 1 ? 'member' : 'members'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w400,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.person_add_outlined),
                tooltip: 'Invite member',
                onPressed: _shareInvitation,
              ),
              if (isTrip)
                IconButton(
                  icon: const Icon(Icons.receipt_long_outlined),
                  tooltip: 'Add expense',
                  onPressed: _openAddExpenseDialog,
                ),
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: 'Add debt',
                onPressed: _openAddDebtDialog,
              ),
              if (isCreator)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert),
                  tooltip: 'Group menu',
                  onSelected: (value) {
                    if (value == 'delete_group') {
                      _confirmAndDeleteGroup(group);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem<String>(
                      value: 'delete_group',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: AppColors.negative,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Delete group',
                            style: TextStyle(
                              color: AppColors.negative,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _openAddDebtDialog,
            backgroundColor: AppColors.ink,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add),
            label: const Text('Add debt'),
          ),
          bottomNavigationBar: isKeyboardVisible
              ? null
              : SignedInNavBar(
                  currentTab: AppBottomNavTab.groups,
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                  onSelectRootTab: widget.onSelectRootTab,
                ),
          body: StreamBuilder<List<Debt>>(
            initialData: _groupService.getInitialDebts(group.id),
            stream: _groupService.streamDebts(group.id),
            builder: (context, snapshot) {
              final isWaiting =
                  snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData;

              if (isWaiting) {
                return const Center(
                  child: CircularProgressIndicator(color: AppColors.ink),
                );
              }

              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: AppColors.cardDecoration(radius: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 44,
                            color: AppColors.negative,
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            'Failed to load debts',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${snapshot.error}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: AppColors.muted,
                            ),
                          ),
                          const SizedBox(height: 18),
                          FilledButton(
                            onPressed: () => setState(() {}),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final debts = snapshot.data ?? const [];

              return StreamBuilder<List<Payment>>(
                initialData: _groupService.getInitialPayments(group.id),
                stream: _groupService.streamPayments(group.id),
                builder: (context, paymentSnapshot) {
                  final payments = paymentSnapshot.data ?? const [];

                  return StreamBuilder<List<TripExpense>>(
                    initialData: isTrip
                        ? _groupService.getInitialExpenses(group.id)
                        : const <TripExpense>[],
                    stream: isTrip
                        ? _groupService.streamExpenses(group.id)
                        : Stream.value(const <TripExpense>[]),
                    builder: (context, expenseSnapshot) {
                      final expenses = expenseSnapshot.data ?? const [];
                      final balances = Debt.calculateBalances(
                        group.memberIds,
                        debts,
                        payments: payments,
                        expenses: expenses,
                      );
                      final suggestions =
                          Debt.calculateSuggestedPayments(balances);
                      final remainingByDebtId =
                          Debt.calculateRemainingDebtAmounts(
                        debts,
                        payments,
                      );
                      final allSettled =
                          balances.values.every((b) => b.abs() < 0.005);
                      final pendingPayments =
                          payments.where((p) => p.isPending).toList();
                      final historyPayments =
                          payments.where((p) => !p.isPending).toList();

                      final currentUid = _currentUser?.uid;
                      if (currentUid != null && currentUid.isNotEmpty) {
                        WidgetsBinding.instance.addPostFrameCallback((_) async {
                          final settings = await _groupService
                              .getReminderSettings(currentUid);
                          await _reminderService.refreshForGroup(
                            group: group,
                            userId: currentUid,
                            debts: debts,
                            payments: payments,
                            expenses: expenses,
                            settings: settings,
                            currency: groupCurrency,
                          );
                        });
                      }

                      return CustomScrollView(
                        slivers: [
                          // -----------------------------------------------------------
                          // Member Balances & Quick Actions Section
                          // -----------------------------------------------------------
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: double.infinity,
                                    child: Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        const Text(
                                          'Member Balances',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.ink,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            OutlinedButton.icon(
                                              onPressed: () =>
                                                  _openGroupCurrencySettings(
                                                group,
                                              ),
                                              style: OutlinedButton.styleFrom(
                                                backgroundColor:
                                                    AppColors.surface,
                                                foregroundColor: AppColors.ink,
                                                side: const BorderSide(
                                                  color: AppColors.border,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 11,
                                                ),
                                                minimumSize: const Size(0, 34),
                                                textStyle: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.currency_exchange,
                                                size: 14,
                                              ),
                                              label: Text(groupCurrency),
                                            ),
                                            const SizedBox(width: 6),
                                            FilledButton.tonalIcon(
                                              onPressed: () =>
                                                  _openActivityHistory(group),
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    AppColors.subtleSurface,
                                                foregroundColor: AppColors.ink,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 11,
                                                ),
                                                minimumSize: const Size(0, 34),
                                                textStyle: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.history,
                                                size: 15,
                                              ),
                                              label: const Text('Activity'),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Container(
                                    decoration:
                                        AppColors.cardDecoration(radius: 18),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 6,
                                    ),
                                    child: Column(
                                      children: [
                                        for (int i = 0;
                                            i < group.memberIds.length;
                                            i++) ...[
                                          if (i > 0)
                                            const Divider(
                                              height: 1,
                                              color: AppColors.divider,
                                            ),
                                          _buildMemberBalanceRow(
                                            memberId: group.memberIds[i],
                                            balance: balances[
                                                    group.memberIds[i]] ??
                                                0.0,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                  // -----------------------------------------------------------
                  // Suggested Payments Section
                  // -----------------------------------------------------------
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Suggested payments',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (suggestions.isEmpty)
                            Container(
                              decoration: AppColors.cardDecoration(
                                radius: 16,
                                color: AppColors.surface,
                                borderColor: AppColors.border,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_outline,
                                    color: AppColors.positive,
                                    size: 18,
                                  ),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Everyone is settled up',
                                      style: TextStyle(
                                        color: AppColors.ink,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Container(
                              decoration: AppColors.cardDecoration(radius: 16),
                              child: Column(
                                children: [
                                  for (int i = 0;
                                      i < suggestions.length;
                                      i++) ...[
                                    if (i > 0)
                                      const Divider(
                                        height: 1,
                                        color: AppColors.divider,
                                      ),
                                    _buildSuggestedPaymentRow(suggestions[i]),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // -----------------------------------------------------------
                  // Pending Payment Requests Section
                  // -----------------------------------------------------------
                  if (pendingPayments.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Pending requests',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Column(
                              children: pendingPayments
                                  .map(_buildPendingPaymentCard)
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // -----------------------------------------------------------
                  // Trip Expenses Section (for Trip groups)
                  // -----------------------------------------------------------
                  if (isTrip)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  const Text(
                                    'Trip expenses',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                  FilledButton.icon(
                                    onPressed: _openAddExpenseDialog,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppColors.ink,
                                      foregroundColor: Colors.white,
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      minimumSize: const Size(0, 34),
                                      textStyle: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    icon: const Icon(Icons.add, size: 15),
                                    label: const Text('Add expense'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (expenses.isEmpty)
                              Container(
                                width: double.infinity,
                                decoration:
                                    AppColors.cardDecoration(radius: 16),
                                padding: const EdgeInsets.all(14),
                                child: const Text(
                                  'No trip expenses yet. Tap "Add expense" to split a cost equally.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppColors.muted,
                                  ),
                                ),
                              )
                            else
                              Column(
                                children: expenses
                                    .map(_buildExpenseCard)
                                    .toList(),
                              ),
                          ],
                        ),
                      ),
                    ),

                  // -----------------------------------------------------------
                  // Group Debts Section
                  // -----------------------------------------------------------
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Debts',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                          Text(
                            '${debts.length} total',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (debts.isEmpty && (!isTrip || expenses.isEmpty))
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            24,
                            16,
                            24,
                            AppBottomNavBar.bottomScrollPadding(
                              context,
                              hasFab: true,
                            ),
                          ),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 28,
                            ),
                            decoration: AppColors.cardDecoration(radius: 20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: AppColors.subtleSurface,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Icon(
                                    Icons.receipt_long_outlined,
                                    size: 24,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                const Text(
                                  'No debts recorded yet',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Tap "Add debt" below to record who needs to pay whom.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        0,
                        16,
                        historyPayments.isEmpty
                            ? AppBottomNavBar.bottomScrollPadding(
                                context,
                                hasFab: true,
                              )
                            : 12,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final debt = debts[index];
                            final remaining =
                                remainingByDebtId[debt.id] ?? debt.amount;
                            return _buildDebtCard(debt, remaining, allSettled);
                          },
                          childCount: debts.length,
                        ),
                      ),
                    ),

                  // -----------------------------------------------------------
                  // Payment History Section
                  // -----------------------------------------------------------
                  if (historyPayments.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          10,
                          16,
                          AppBottomNavBar.bottomScrollPadding(
                            context,
                            hasFab: true,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Payment history',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Column(
                              children: historyPayments
                                  .map(_buildPaymentHistoryCard)
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    ),
        );
      },
    );
  }

  Widget _buildMemberBalanceRow({
    required String memberId,
    required double balance,
  }) {
    final clean = (balance.abs() < 0.00001) ? 0.0 : balance;
    final isPositive = clean > 0;
    final isNegative = clean < 0;
    final isCurrentUser = _isCurrentUser(memberId);
    final label = _formatMemberLabel(memberId);

    final Color statusColor;
    final String? actionVerb;
    final String trailingText;

    if (isPositive) {
      statusColor = AppColors.positive;
      actionVerb = 'will receive';
      trailingText = _formatAmount(clean);
    } else if (isNegative) {
      statusColor = AppColors.negative;
      actionVerb = isCurrentUser ? 'need to pay' : 'needs to pay';
      trailingText = _formatAmount(clean.abs());
    } else {
      statusColor = AppColors.muted;
      actionVerb = null;
      trailingText = 'Settled up';
    }

    final semanticLabel = actionVerb != null
        ? '$label $actionVerb $trailingText'
        : '$label, $trailingText';

    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.muted,
                    ),
                    children: [
                      TextSpan(
                        text: label,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      if (actionVerb != null) TextSpan(text: ' $actionVerb'),
                    ],
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                trailingText,
                style: TextStyle(
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRequestPaymentDialog(SuggestedPayment suggestion) async {
    final result = await showDialog<_RequestPaymentResult>(
      context: context,
      builder: (_) => _RequestPaymentDialog(
        payerLabel: _formatMemberLabel(suggestion.payerId),
        recipientLabel: _formatMemberLabel(suggestion.recipientId),
        initialAmount: formatPlainNumber(suggestion.amount),
        currency: _activeCurrency,
      ),
    );

    if (!mounted || result == null) return;

    try {
      await _groupService.requestPayment(
        groupId: widget.group.id,
        payerId: suggestion.payerId,
        recipientId: suggestion.recipientId,
        amount: result.amount,
        note: result.note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment request sent')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send payment request: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _confirmPayment(Payment payment) async {
    final userId = _currentUser?.uid;
    if (userId == null) return;
    try {
      await _groupService.confirmPayment(
        groupId: widget.group.id,
        paymentId: payment.id,
        userId: userId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment confirmed')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to confirm payment: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  Future<void> _cancelPayment(Payment payment) async {
    final userId = _currentUser?.uid;
    if (userId == null) return;
    try {
      await _groupService.cancelPayment(
        groupId: widget.group.id,
        paymentId: payment.id,
        userId: userId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment request cancelled')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to cancel payment: $e'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  void _showDetailSheet({
    required String title,
    required List<(String, String)> rows,
  }) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 12),
              for (final (label, value) in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 108,
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          value,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showExpenseDetails(TripExpense expense) {
    final payer = _formatMemberLabel(expense.paidById);
    final sharesText = expense.shares.entries
        .map((e) => '${_formatMemberLabel(e.key)}: ${_formatAmount(e.value)}')
        .join('\n');
    final rows = <(String, String)>[
      ('Amount', _formatAmount(expense.amount)),
      ('Paid by', payer),
      (
        'Split',
        '${expense.participantIds.length} '
            '${expense.participantIds.length == 1 ? 'person' : 'people'}',
      ),
      if (sharesText.isNotEmpty) ('Shares', sharesText),
      if (expense.note != null && expense.note!.trim().isNotEmpty)
        ('Note', expense.note!.trim()),
      ('Added', formatActivityTimestamp(expense.createdAt)),
    ];
    _showDetailSheet(title: expense.title, rows: rows);
  }

  void _showDebtDetails(Debt debt, double remaining, String statusLabel) {
    final rows = <(String, String)>[
      ('Who pays', _formatNeedsToPaySentence(debt.debtorId, debt.creditorId)),
      ('Original amount', _formatAmount(debt.amount)),
      if (debt.hasOffset)
        ('Settled by debt offset', _formatAmount(debt.offsetAmount)),
      if (remaining > 0.005 && remaining < debt.amount - 0.005)
        ('Remaining', _formatAmount(remaining)),
      ('Status', statusLabel),
      if (debt.note != null && debt.note!.trim().isNotEmpty)
        ('Note', debt.note!.trim()),
      ('Recorded by', _formatMemberLabel(debt.creatorId)),
      ('Added', formatActivityTimestamp(debt.createdAt)),
    ];
    _showDetailSheet(title: 'Debt details', rows: rows);
  }

  void _showPaymentDetails(Payment payment) {
    final payer = _formatMemberLabel(payment.payerId);
    final recipient = _formatMemberLabel(payment.recipientId);
    final rows = <(String, String)>[
      ('From', payer),
      ('To', recipient),
      ('Amount', _formatAmount(payment.amount)),
      ('Status', payment.isConfirmed ? 'Confirmed' : 'Cancelled'),
      if (payment.note != null && payment.note!.trim().isNotEmpty)
        ('Note', payment.note!.trim()),
      ('Requested', formatActivityTimestamp(payment.createdAt)),
      if (payment.isConfirmed)
        ('Confirmed', formatActivityTimestamp(payment.confirmedAt)),
      if (payment.isCancelled)
        ('Cancelled', formatActivityTimestamp(payment.cancelledAt)),
    ];
    _showDetailSheet(title: 'Payment details', rows: rows);
  }

  Widget _buildExpenseCard(TripExpense expense) {
    final payer = _formatMemberObjectLabel(expense.paidById);
    final sharesText = expense.shares.entries
        .map((e) => '${_formatMemberLabel(e.key)}: ${_formatAmount(e.value)}')
        .join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: AppColors.cardDecoration(radius: 16),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _showExpenseDetails(expense),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          expense.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            color: AppColors.ink,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatAmount(expense.amount),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Paid by $payer · Split ${expense.participantIds.length} ways',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sharesText.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      sharesText,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (expense.note != null &&
                      expense.note!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      expense.note!.trim(),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                        fontStyle: FontStyle.italic,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestedPaymentRow(SuggestedPayment suggestion) {
    final amountText = _formatAmount(suggestion.amount);
    final isCurrentUserPayer = _isCurrentUser(suggestion.payerId);
    final summaryText =
        '${_formatNeedsToPaySentence(suggestion.payerId, suggestion.recipientId)} — $amountText';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              summaryText,
              style: const TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 13.5,
                color: AppColors.ink,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isCurrentUserPayer) ...[
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => _openRequestPaymentDialog(suggestion),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.ink,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 13),
                minimumSize: const Size(0, 32),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('I paid'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPendingPaymentCard(Payment payment) {
    final payer = _formatMemberLabel(payment.payerId);
    final recipient = _formatMemberLabel(payment.recipientId);
    final amountText = _formatAmount(payment.amount);
    final uid = _currentUser?.uid;
    final isRecipient = uid == payment.recipientId;
    final isPayer = uid == payment.payerId;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: AppColors.cardDecoration(
          radius: 16,
          color: AppColors.surface,
          borderColor: AppColors.warningBorder,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$payer → $recipient: $amountText',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                      color: AppColors.ink,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warningSoft,
                    border: Border.all(color: AppColors.warningBorder),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Pending',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
            ),
            if (payment.note != null && payment.note!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                payment.note!.trim(),
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (isRecipient || isPayer) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isPayer)
                    TextButton(
                      onPressed: () => _cancelPayment(payment),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Cancel'),
                    ),
                  if (isRecipient)
                    FilledButton(
                      onPressed: () => _confirmPayment(payment),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.ink,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('Confirm'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentHistoryCard(Payment payment) {
    final payer = _formatMemberLabel(payment.payerId);
    final recipient = _formatMemberLabel(payment.recipientId);
    final amountText = _formatAmount(payment.amount);
    final isConfirmed = payment.isConfirmed;
    final badgeBg =
        isConfirmed ? AppColors.positiveSoft : AppColors.subtleSurface;
    final badgeBorder =
        isConfirmed ? AppColors.positiveBorder : AppColors.border;
    final badgeTextColor = isConfirmed ? AppColors.positive : AppColors.muted;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: AppColors.cardDecoration(radius: 16),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _showPaymentDetails(payment),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$payer paid $recipient',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                            color: AppColors.ink,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (payment.note != null &&
                            payment.note!.trim().isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            payment.note!.trim(),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        amountText,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          border: Border.all(color: badgeBorder),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isConfirmed ? 'Confirmed' : 'Cancelled',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: badgeTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDebtCard(Debt debt, double remaining, bool allSettled) {
    final debtor = _formatMemberLabel(debt.debtorId);
    final creditor = _formatMemberObjectLabel(debt.creditorId);
    final isDebtorCurrentUser = _isCurrentUser(debt.debtorId);
    final bool isSettled = !debt.isOpen || allSettled || remaining <= 0.005;
    final bool isPartial = !isSettled && remaining < debt.amount - 0.005;

    final String statusLabel;
    final Color statusBg;
    final Color statusBorder;
    final Color statusTextColor;

    if (debt.isSettledByOffset) {
      statusLabel = 'Settled by debt offset';
      statusBg = AppColors.positiveSoft;
      statusBorder = AppColors.positiveBorder;
      statusTextColor = AppColors.positive;
    } else if (isSettled) {
      statusLabel = 'Settled';
      statusBg = AppColors.positiveSoft;
      statusBorder = AppColors.positiveBorder;
      statusTextColor = AppColors.positive;
    } else if (isPartial) {
      statusLabel = 'Partial (${_formatAmount(remaining)} left)';
      statusBg = AppColors.subtleSurface;
      statusBorder = AppColors.border;
      statusTextColor = AppColors.ink;
    } else {
      statusLabel = 'Open';
      statusBg = AppColors.subtleSurface;
      statusBorder = AppColors.border;
      statusTextColor = AppColors.muted;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: AppColors.cardDecoration(radius: 16),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _showDebtDetails(debt, remaining, statusLabel),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 14,
                            ),
                            children: [
                              TextSpan(
                                text: debtor,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                              TextSpan(
                                text: isDebtorCurrentUser
                                    ? ' need to pay '
                                    : ' needs to pay ',
                              ),
                              TextSpan(
                                text: creditor,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (debt.note != null &&
                            debt.note!.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            debt.note!.trim(),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatAmount(debt.amount),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: statusBg,
                          border: Border.all(color: statusBorder),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: statusTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AddDebtResult {
  const _AddDebtResult({
    required this.creditorId,
    required this.debtorIds,
    required this.totalAmount,
    required this.submissionId,
    this.isRetry = false,
    this.note,
  });

  final String creditorId;
  final List<String> debtorIds;
  final double totalAmount;
  final String submissionId;
  final bool isRetry;
  final String? note;
}

class _AddDebtDialog extends StatefulWidget {
  const _AddDebtDialog({
    required this.members,
    required this.currentUserId,
    required this.formatMemberLabel,
    required this.formatMemberObjectLabel,
    required this.formatAmount,
    required this.onSave,
    this.currency,
  });

  final List<String> members;
  final String? currentUserId;
  final String Function(String) formatMemberLabel;
  final String Function(String) formatMemberObjectLabel;
  final String Function(double) formatAmount;
  final Future<void> Function(_AddDebtResult result) onSave;
  final String? currency;

  @override
  State<_AddDebtDialog> createState() => _AddDebtDialogState();
}

class _AddDebtDialogState extends State<_AddDebtDialog> {
  static const Duration _saveTimeout = Duration(seconds: 25);
  static final RegExp _amountFormatPattern =
      RegExp(r'^(\d+|\d{1,3}(,\d{3})+)(\.\d+)?$');
  static final Random _random = Random();

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  late String _paidById;
  late final Set<String> _selectedDebtorIds;
  String? _debtorsError;
  String? _saveError;
  bool _isSaving = false;
  String? _pendingSubmissionId;
  bool _hasAttemptedSubmission = false;

  static double? _parseAmountInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_amountFormatPattern.hasMatch(trimmed)) {
      return null;
    }
    return double.tryParse(trimmed.replaceAll(',', ''));
  }

  String _nextSubmissionId() {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = _random.nextInt(1 << 30).toRadixString(36);
    return 'd_${ts}_$rand';
  }

  void _invalidateSubmissionId() {
    _pendingSubmissionId = null;
    _hasAttemptedSubmission = false;
  }

  List<String> get _eligibleDebtors =>
      widget.members.where((id) => id != _paidById).toList();

  List<String> get _orderedSelectedDebtors => _eligibleDebtors
      .where((id) => _selectedDebtorIds.contains(id))
      .toList();

  @override
  void initState() {
    super.initState();
    // Default "Who paid?" to the signed-in user when present, else first member
    _paidById = (widget.currentUserId != null &&
            widget.members.contains(widget.currentUserId))
        ? widget.currentUserId!
        : widget.members.first;
    // Select all other group members by default (never the payer)
    _selectedDebtorIds = Set<String>.from(_eligibleDebtors);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _handlePayerChanged(String? newPayerId) {
    if (newPayerId == null || newPayerId == _paidById) return;
    setState(() {
      _paidById = newPayerId;
      // Ensure the payer can never remain selected as someone who pays them back
      _selectedDebtorIds.remove(newPayerId);
      // In a 2-member group, automatically select the only remaining member
      final eligible = _eligibleDebtors;
      if (eligible.length == 1) {
        _selectedDebtorIds.add(eligible.first);
      }
      if (_selectedDebtorIds.isNotEmpty) {
        _debtorsError = null;
      }
      _saveError = null;
      _invalidateSubmissionId();
    });
  }

  ({String summary, String? breakdown, String direction})? _buildSplitPreview() {
    final orderedDebtors = _orderedSelectedDebtors;
    if (orderedDebtors.isEmpty) return null;

    final parsed = _parseAmountInput(_amountController.text);
    if (parsed == null || parsed <= 0) return null;

    final Map<String, double> shares;
    try {
      shares = Debt.calculateEqualSplit(
        totalAmount: parsed,
        debtorIds: orderedDebtors,
        currency: widget.currency,
      );
    } on ArgumentError {
      return null;
    }

    final count = orderedDebtors.length;
    final memberWord = count == 1 ? 'member' : 'members';
    final totalText = widget.formatAmount(parsed);
    final uniqueAmounts = shares.values.toSet().toList()..sort();
    final payerObject = widget.formatMemberObjectLabel(_paidById);

    final String summary;
    final String? breakdown;
    if (uniqueAmounts.length == 1) {
      final eachText = widget.formatAmount(uniqueAmounts.first);
      summary = '$count $memberWord · $totalText total · $eachText each.';
      breakdown = null;
    } else {
      final minText = widget.formatAmount(uniqueAmounts.first);
      final maxText = widget.formatAmount(uniqueAmounts.last);
      summary = '$count $memberWord · $totalText total · $minText–$maxText each.';
      breakdown = orderedDebtors
          .map(
            (id) =>
                '${widget.formatMemberLabel(id)}: ${widget.formatAmount(shares[id]!)}',
          )
          .join(' · ');
    }

    final String direction;
    if (count == 1) {
      final debtorId = orderedDebtors.first;
      final debtorLabel = widget.formatMemberLabel(debtorId);
      final isDebtorYou =
          widget.currentUserId != null && debtorId == widget.currentUserId;
      direction =
          '$debtorLabel ${isDebtorYou ? 'need to pay' : 'needs to pay'} $payerObject $totalText';
    } else {
      direction = 'Payable to $payerObject';
    }

    return (summary: summary, breakdown: breakdown, direction: direction);
  }

  Future<void> _submit() async {
    if (_isSaving) return;

    final orderedDebtors = _orderedSelectedDebtors;
    final formValid = _formKey.currentState!.validate();
    if (orderedDebtors.isEmpty) {
      setState(() {
        _debtorsError = 'Select at least one member to pay back';
      });
      return;
    }
    setState(() {
      _debtorsError = null;
      _saveError = null;
    });
    if (!formValid) return;

    final parsedAmount = _parseAmountInput(_amountController.text);
    if (parsedAmount == null || parsedAmount <= 0) return;

    FocusScope.of(context).unfocus();

    final note = _noteController.text.trim();
    final isRetry = _hasAttemptedSubmission && _pendingSubmissionId != null;
    final submissionId = _pendingSubmissionId ??= _nextSubmissionId();
    final result = _AddDebtResult(
      creditorId: _paidById,
      debtorIds: orderedDebtors,
      totalAmount: parsedAmount,
      submissionId: submissionId,
      isRetry: isRetry,
      note: note.isNotEmpty ? note : null,
    );

    setState(() {
      _isSaving = true;
      _saveError = null;
    });

    var didSucceed = false;
    try {
      await widget.onSave(result).timeout(_saveTimeout);
      didSucceed = true;
      _pendingSubmissionId = null;
      _hasAttemptedSubmission = false;
      if (!mounted) return;
      Navigator.pop(context, orderedDebtors.length);
    } on TimeoutException catch (e, stackTrace) {
      _hasAttemptedSubmission = true;
      if (kDebugMode) {
        debugPrint('[AddDebtDialog] Save timed out: $e\n$stackTrace');
      }
      if (!mounted) return;
      setState(() {
        _saveError =
            'Saving timed out waiting for Firestore response. Please try again.';
      });
    } catch (e, stackTrace) {
      _hasAttemptedSubmission = true;
      if (kDebugMode) {
        debugPrint('[AddDebtDialog] Save failed: $e\n$stackTrace');
      }
      if (!mounted) return;
      final cleanMsg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      setState(() {
        _saveError = cleanMsg.isNotEmpty
            ? 'Could not save debt: $cleanMsg'
            : 'Could not save debt. Please try again.';
      });
    } finally {
      if (!didSucceed && mounted && _isSaving) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligibleDebtors = _eligibleDebtors;
    final preview = _buildSplitPreview();
    final minorUnits = currencyMinorUnits(widget.currency);

    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: const Text('Add debt'),
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Choose who paid
                const Text(
                  'Who paid?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: _paidById,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  items: widget.members.map((id) {
                    return DropdownMenuItem<String>(
                      value: id,
                      child: Text(
                        widget.formatMemberLabel(id),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: _isSaving ? null : _handlePayerChanged,
                  validator: (val) {
                    if (val == null || val.isEmpty) {
                      return 'Select who paid';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),

                // 2. Choose who needs to pay them back
                const Text(
                  'Who needs to pay them back?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 4),
                const Text(
                  'The total amount will be split equally among the selected members. They will pay the person who paid.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: _debtorsError != null
                          ? AppColors.negative
                          : AppColors.border,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < eligibleDebtors.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, color: AppColors.divider),
                        CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 0,
                          ),
                          title: Text(
                            widget.formatMemberLabel(eligibleDebtors[i]),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.ink,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          value:
                              _selectedDebtorIds.contains(eligibleDebtors[i]),
                          onChanged: _isSaving
                              ? null
                              : (checked) {
                                  setState(() {
                                    if (checked == true) {
                                      _selectedDebtorIds
                                          .add(eligibleDebtors[i]);
                                    } else {
                                      _selectedDebtorIds
                                          .remove(eligibleDebtors[i]);
                                    }
                                    if (_selectedDebtorIds.isNotEmpty) {
                                      _debtorsError = null;
                                    }
                                    _saveError = null;
                                    _invalidateSubmissionId();
                                  });
                                },
                        ),
                      ],
                    ],
                  ),
                ),
                if (_debtorsError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text(
                      _debtorsError!,
                      style: const TextStyle(
                        color: AppColors.negative,
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),

                // 3. Total amount
                Text(
                  widget.currency != null
                      ? 'Total amount (${widget.currency})'
                      : 'Total amount',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _amountController,
                  enabled: !_isSaving,
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: minorUnits > 0,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'e.g. 900',
                  ),
                  onChanged: (_) => setState(() {
                    _saveError = null;
                    _invalidateSubmissionId();
                  }),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Enter a total amount';
                    }
                    final parsed = _parseAmountInput(val);
                    if (parsed == null || !parsed.isFinite || parsed <= 0) {
                      return 'Enter a positive amount';
                    }
                    if (!Debt.hasValidCurrencyPrecision(
                      parsed,
                      currency: widget.currency,
                    )) {
                      return minorUnits == 0
                          ? 'Enter a whole number for ${widget.currency ?? 'this currency'}'
                          : 'Enter up to $minorUnits decimal places';
                    }
                    final selectedCount = _orderedSelectedDebtors.length;
                    if (selectedCount > 0) {
                      try {
                        Debt.calculateEqualSplit(
                          totalAmount: parsed,
                          debtorIds: _orderedSelectedDebtors,
                          currency: widget.currency,
                        );
                      } on ArgumentError catch (e) {
                        return e.message?.toString() ??
                            'Amount is too small to split among $selectedCount members';
                      }
                    }
                    return null;
                  },
                ),

                // Split preview
                if (preview != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.subtleSurface,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview.summary,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        if (preview.breakdown != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            preview.breakdown!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 2),
                        Text(
                          preview.direction,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // 4. Optional note
                const Text(
                  'Note (optional)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: _noteController,
                  enabled: !_isSaving,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => _invalidateSubmissionId(),
                  decoration: const InputDecoration(
                    hintText: 'e.g. Dinner, Fuel, Groceries',
                  ),
                ),

                // Inline save error banner
                if (_saveError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.negativeSoft,
                      border: Border.all(color: AppColors.negativeBorder),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _saveError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.negative,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isSaving ? null : _submit,
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(_saveError != null ? 'Retry' : 'Add debt'),
          ),
        ],
      ),
    );
  }
}

class _RequestPaymentResult {
  const _RequestPaymentResult({required this.amount, this.note});

  final double amount;
  final String? note;
}

class _RequestPaymentDialog extends StatefulWidget {
  const _RequestPaymentDialog({
    required this.payerLabel,
    required this.recipientLabel,
    required this.initialAmount,
    this.currency,
  });

  final String payerLabel;
  final String recipientLabel;
  final String initialAmount;
  final String? currency;

  @override
  State<_RequestPaymentDialog> createState() => _RequestPaymentDialogState();
}

class _RequestPaymentDialogState extends State<_RequestPaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  final _noteController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(text: widget.initialAmount);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final parsed = double.tryParse(_amountController.text.trim());
    if (parsed == null || parsed <= 0) return;
    final note = _noteController.text.trim();
    Navigator.pop(
      context,
      _RequestPaymentResult(
        amount: parsed,
        note: note.isNotEmpty ? note : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Send payment request'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.payerLabel} → ${widget.recipientLabel}',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: widget.currency != null
                    ? 'Amount paid (${widget.currency})'
                    : 'Amount paid',
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'Enter an amount';
                }
                final parsed = double.tryParse(val.trim());
                if (parsed == null || parsed <= 0) {
                  return 'Enter a positive number';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Send request'),
        ),
      ],
    );
  }
}

class _AddExpenseResult {
  const _AddExpenseResult({
    required this.title,
    required this.amount,
    required this.paidById,
    required this.participantIds,
    this.note,
  });

  final String title;
  final double amount;
  final String paidById;
  final List<String> participantIds;
  final String? note;
}

class _AddExpenseDialog extends StatefulWidget {
  const _AddExpenseDialog({
    required this.members,
    required this.currentUserId,
    required this.formatMemberLabel,
    required this.formatAmount,
    this.currency,
  });

  final List<String> members;
  final String? currentUserId;
  final String Function(String) formatMemberLabel;
  final String Function(double) formatAmount;
  final String? currency;

  @override
  State<_AddExpenseDialog> createState() => _AddExpenseDialogState();
}

class _AddExpenseDialogState extends State<_AddExpenseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  late String _paidById;
  late final Set<String> _selectedParticipants;
  String? _participantsError;

  @override
  void initState() {
    super.initState();
    _paidById = (widget.currentUserId != null &&
            widget.members.contains(widget.currentUserId))
        ? widget.currentUserId!
        : widget.members.first;
    // Select all group members by default
    _selectedParticipants = Set<String>.from(widget.members);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String _sharePreviewText() {
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0 || _selectedParticipants.isEmpty) {
      return '';
    }
    final ordered = widget.members
        .where((id) => _selectedParticipants.contains(id))
        .toList();
    final shares = TripExpense.calculateEqualShares(
      totalAmount: amount,
      participantIds: ordered,
    );
    final uniqueAmounts = shares.values.toSet();
    if (uniqueAmounts.length == 1) {
      return 'Each person pays ${widget.formatAmount(uniqueAmounts.first)}';
    }
    return ordered
        .map((id) =>
            '${widget.formatMemberLabel(id)}: ${widget.formatAmount(shares[id]!)}')
        .join(' · ');
  }

  void _submit() {
    final validForm = _formKey.currentState!.validate();
    if (_selectedParticipants.isEmpty) {
      setState(() => _participantsError = 'Select at least one member');
      return;
    }
    setState(() => _participantsError = null);
    if (!validForm) return;

    final parsedAmount = double.tryParse(_amountController.text.trim());
    if (parsedAmount == null || parsedAmount <= 0) return;

    final orderedParticipants = widget.members
        .where((id) => _selectedParticipants.contains(id))
        .toList();
    final note = _noteController.text.trim();

    Navigator.pop(
      context,
      _AddExpenseResult(
        title: _titleController.text.trim(),
        amount: parsedAmount,
        paidById: _paidById,
        participantIds: orderedParticipants,
        note: note.isNotEmpty ? note : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _sharePreviewText();

    return AlertDialog(
      title: const Text('Add expense'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Expense name',
                  hintText: 'e.g. Hotel, Dinner, Fuel',
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Enter an expense name';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: widget.currency != null
                      ? 'Total amount (${widget.currency})'
                      : 'Total amount',
                  hintText: 'e.g. 300',
                ),
                onChanged: (_) => setState(() {}),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Enter an amount';
                  }
                  final parsed = double.tryParse(val.trim());
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a positive number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Who paid?',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _paidById,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                items: widget.members.map((id) {
                  return DropdownMenuItem<String>(
                    value: id,
                    child: Text(widget.formatMemberLabel(id)),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _paidById = val);
                },
              ),
              const SizedBox(height: 12),
              const Text(
                'Shared by',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 4),
              for (final memberId in widget.members)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(widget.formatMemberLabel(memberId)),
                  value: _selectedParticipants.contains(memberId),
                  onChanged: (checked) {
                    setState(() {
                      if (checked == true) {
                        _selectedParticipants.add(memberId);
                      } else {
                        _selectedParticipants.remove(memberId);
                      }
                      _participantsError = null;
                    });
                  },
                ),
              if (_participantsError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _participantsError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (preview.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AppColors.subtleSurface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    preview,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                ),
              ),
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
          onPressed: _submit,
          child: const Text('Add expense'),
        ),
      ],
    );
  }
}

class _DeleteGroupDialog extends StatefulWidget {
  const _DeleteGroupDialog({
    required this.groupName,
    required this.onConfirmDelete,
  });

  final String groupName;
  final Future<void> Function() onConfirmDelete;

  @override
  State<_DeleteGroupDialog> createState() => _DeleteGroupDialogState();
}

class _DeleteGroupDialogState extends State<_DeleteGroupDialog> {
  bool _isDeleting = false;
  String? _errorMessage;

  Future<void> _handleDelete() async {
    if (_isDeleting) return;
    setState(() {
      _isDeleting = true;
      _errorMessage = null;
    });

    try {
      await widget.onConfirmDelete();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final detail = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      setState(() {
        _isDeleting = false;
        _errorMessage = detail.isNotEmpty
            ? 'Could not finish deleting this group: $detail'
            : 'Could not finish deleting this group. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDeleting,
      child: AlertDialog(
        title: Text('Delete ${widget.groupName}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Delete ${widget.groupName} for everyone? This removes the '
                'group, debts, payments, expenses, activity history, and '
                'invitation links. This cannot be undone.',
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.muted,
                ),
              ),
              if (_isDeleting) ...[
                const SizedBox(height: 16),
                const Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.negative,
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Deleting group and related records...',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.negativeSoft,
                    border: Border.all(color: AppColors.negativeBorder),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.negative,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed:
                _isDeleting ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isDeleting ? null : _handleDelete,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.negative,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete group'),
          ),
        ],
      ),
    );
  }
}
