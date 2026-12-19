import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/navigation/signed_in_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';
import '../../../shared/utils/formatters.dart';
import '../../activity/presentation/group_activity_screen.dart';
import '../../auth/data/auth_service.dart';
import '../../debts/models/debt.dart';
import '../../debts/presentation/add_debt_dialog.dart';
import '../../expenses/models/trip_expense.dart';
import '../../expenses/presentation/add_expense_dialog.dart';
import '../../notifications/data/reminder_service.dart';
import '../../payments/models/payment.dart';
import '../../payments/presentation/request_payment_dialog.dart';
import '../data/group_service.dart';
import '../models/group.dart';
import 'currency_dialogs.dart';
import 'delete_group_dialog.dart';

class GroupDetailsScreen extends StatefulWidget {
  const GroupDetailsScreen({
    super.key,
    required this.group,
    this.groupService,
    this.authService,
    this.reminderService,
    this.onSelectRootTab,
    this.initialPaymentId,
    this.initialDebtId,
  });

  final Group group;
  final GroupService? groupService;
  final AuthService? authService;
  final ReminderService? reminderService;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;
  final String? initialPaymentId;
  final String? initialDebtId;

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen> {
  late GroupService _groupService;
  late AuthService _authService;
  late ReminderService _reminderService;
  String? _lastSyncedNameSignature;
  String? _lastReminderRefreshSignature;
  bool _handledInitialTarget = false;
  int _retryCounter = 0;

  late Stream<Group?> _groupStream;
  late Stream<List<Debt>> _debtsStream;
  late Stream<List<Payment>> _paymentsStream;
  Stream<List<TripExpense>>? _expensesStream;

  String? _lastCalcGroupId;
  List<String>? _lastCalcMemberIds;
  List<Debt>? _lastCalcDebts;
  List<Payment>? _lastCalcPayments;
  List<TripExpense>? _lastCalcExpenses;

  Map<String, double> _cachedBalances = const {};
  List<SuggestedPayment> _cachedSuggestions = const [];
  Map<String, double> _cachedRemainingByDebtId = const {};
  bool _cachedAllSettled = true;
  List<Payment> _cachedPendingPayments = const [];
  List<Payment> _cachedHistoryPayments = const [];

  @override
  void initState() {
    super.initState();
    _groupService = widget.groupService ?? GroupService();
    _authService = widget.authService ?? AuthService();
    _reminderService = widget.reminderService ?? ReminderService();

    _initStreams();
    _scheduleCurrentUserProfileNameSync(widget.group);
  }

  void _initStreams() {
    _groupStream = _groupService.streamGroup(widget.group.id);
    _debtsStream = _groupService.streamDebts(widget.group.id);
    _paymentsStream = _groupService.streamPayments(widget.group.id);
    _expensesStream = widget.group.kind == GroupKind.trip
        ? _groupService.streamExpenses(widget.group.id)
        : null;
  }

  Stream<List<TripExpense>> _getExpensesStream(bool isTrip) {
    if (!isTrip) {
      return _expensesStream ??= Stream.value(const <TripExpense>[]);
    }
    return _expensesStream ??= _groupService.streamExpenses(widget.group.id);
  }

  bool _memberListsEqual(List<String>? a, List<String> b) {
    if (a == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _ensureCalculations({
    required Group group,
    required List<Debt> debts,
    required List<Payment> payments,
    required List<TripExpense> expenses,
  }) {
    if (_lastCalcGroupId == group.id &&
        _memberListsEqual(_lastCalcMemberIds, group.memberIds) &&
        identical(_lastCalcDebts, debts) &&
        identical(_lastCalcPayments, payments) &&
        identical(_lastCalcExpenses, expenses)) {
      return;
    }
    _lastCalcGroupId = group.id;
    _lastCalcMemberIds = List<String>.of(group.memberIds);
    _lastCalcDebts = debts;
    _lastCalcPayments = payments;
    _lastCalcExpenses = expenses;

    final balances = Debt.calculateBalances(
      group.memberIds,
      debts,
      payments: payments,
      expenses: expenses,
    );
    _cachedBalances = balances;
    _cachedSuggestions = Debt.calculateSuggestedPayments(balances);
    _cachedRemainingByDebtId = Debt.calculateRemainingDebtAmounts(
      debts,
      payments,
    );
    _cachedAllSettled = balances.values.every((b) => b.abs() < 0.005);
    _cachedPendingPayments = payments.where((p) => p.isPending).toList();
    _cachedHistoryPayments = payments.where((p) => !p.isPending).toList();
  }

  void _retryDebts() {
    setState(() {
      _retryCounter++;
      _initStreams();
    });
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
    var reinit = widget.group.id != oldWidget.group.id;
    if (widget.groupService != oldWidget.groupService) {
      _groupService = widget.groupService ?? GroupService();
      reinit = true;
    }
    if (widget.authService != oldWidget.authService) {
      _authService = widget.authService ?? AuthService();
    }
    if (widget.reminderService != oldWidget.reminderService) {
      _reminderService = widget.reminderService ?? ReminderService();
    }
    if (reinit) {
      _lastReminderRefreshSignature = null;
      _initStreams();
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
      builder: (_) => AddDebtDialog(
        members: members,
        currentUserId: _currentUser?.uid,
        formatMemberLabel: _formatMemberLabel,
        formatMemberObjectLabel: _formatMemberObjectLabel,
        formatAmount: _formatAmount,
        currency: groupCurrency,
        onSave: (AddDebtResult result) async {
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

    final result = await showDialog<AddExpenseResult>(
      context: context,
      builder: (_) => AddExpenseDialog(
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(token),
              const SizedBox(height: 10),
              const Text(
                'Valid for 24 hours. Multiple people can join with this token.',
                style: TextStyle(fontSize: 12.5, color: AppColors.muted),
              ),
            ],
          ),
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
      builder: (_) => DeleteGroupDialog(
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
      key: ValueKey('group_${widget.group.id}_$_retryCounter'),
      initialData:
          _groupService.getInitialGroup(widget.group.id) ?? widget.group,
      stream: _groupStream,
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
            key: ValueKey('debts_${group.id}_$_retryCounter'),
            initialData: _groupService.getInitialDebts(group.id),
            stream: _debtsStream,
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
                            onPressed: _retryDebts,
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
                stream: _paymentsStream,
                builder: (context, paymentSnapshot) {
                  final payments = paymentSnapshot.data ?? const [];

                  return StreamBuilder<List<TripExpense>>(
                    initialData: isTrip
                        ? _groupService.getInitialExpenses(group.id)
                        : const <TripExpense>[],
                    stream: _getExpensesStream(isTrip),
                    builder: (context, expenseSnapshot) {
                      final expenses = expenseSnapshot.data ?? const [];
                      _ensureCalculations(
                        group: group,
                        debts: debts,
                        payments: payments,
                        expenses: expenses,
                      );
                      final balances = _cachedBalances;
                      final suggestions = _cachedSuggestions;
                      final remainingByDebtId = _cachedRemainingByDebtId;
                      final allSettled = _cachedAllSettled;
                      final pendingPayments = _cachedPendingPayments;
                      final historyPayments = _cachedHistoryPayments;

                      if (!_handledInitialTarget &&
                          (widget.initialPaymentId != null ||
                              widget.initialDebtId != null)) {
                        _maybeOpenInitialTarget(
                          debts: debts,
                          payments: payments,
                          remainingByDebtId: remainingByDebtId,
                          allSettled: allSettled,
                        );
                      }

                      final currentUid = _currentUser?.uid;
                      if (currentUid != null && currentUid.isNotEmpty) {
                        final rawBal = balances[currentUid] ?? 0.0;
                        final owedAmount = rawBal < -0.005 ? -rawBal : 0.0;
                        final reminderSignature =
                            '${group.id}|$currentUid|$groupCurrency|${owedAmount.toStringAsFixed(2)}';
                        if (_lastReminderRefreshSignature != reminderSignature) {
                          _lastReminderRefreshSignature = reminderSignature;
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
                              precomputedBalances: balances,
                            );
                          });
                        }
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
                  if (pendingPayments.isNotEmpty) ...[
                    if (pendingPayments.length <= 15)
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
                      )
                    else ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 10, 16, 8),
                          child: Text(
                            'Pending requests',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _buildPendingPaymentCard(
                              pendingPayments[index],
                            ),
                            childCount: pendingPayments.length,
                          ),
                        ),
                      ),
                    ],
                  ],

                  // -----------------------------------------------------------
                  // Trip Expenses Section (for Trip groups)
                  // -----------------------------------------------------------
                  if (isTrip) ...[
                    if (expenses.length <= 15)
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
                      )
                    else ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                          child: SizedBox(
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
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) =>
                                _buildExpenseCard(expenses[index]),
                            childCount: expenses.length,
                          ),
                        ),
                      ),
                    ],
                  ],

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
                            return _buildDebtCard(
                              debt,
                              remaining,
                              allSettled,
                              payments,
                            );
                          },
                          childCount: debts.length,
                        ),
                      ),
                    ),

                  // -----------------------------------------------------------
                  // Payment History Section
                  // -----------------------------------------------------------
                  if (historyPayments.isNotEmpty) ...[
                    if (historyPayments.length <= 15)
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
                      )
                    else ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 10, 16, 8),
                          child: Text(
                            'Payment history',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          0,
                          16,
                          AppBottomNavBar.bottomScrollPadding(
                            context,
                            hasFab: true,
                          ),
                        ),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _buildPaymentHistoryCard(
                              historyPayments[index],
                            ),
                            childCount: historyPayments.length,
                          ),
                        ),
                      ),
                    ],
                  ],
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
    final result = await showDialog<RequestPaymentResult>(
      context: context,
      builder: (_) => RequestPaymentDialog(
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

  void _maybeOpenInitialTarget({
    required List<Debt> debts,
    required List<Payment> payments,
    required Map<String, double> remainingByDebtId,
    required bool allSettled,
  }) {
    final targetPaymentId = widget.initialPaymentId;
    if (targetPaymentId != null && targetPaymentId.isNotEmpty) {
      for (final p in payments) {
        if (p.id == targetPaymentId) {
          _handledInitialTarget = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (p.isPending) {
              _showPendingPaymentSheet(p);
            } else {
              _showPaymentDetails(p);
            }
          });
          return;
        }
      }
    }

    final targetDebtId = widget.initialDebtId;
    if (targetDebtId != null && targetDebtId.isNotEmpty) {
      for (final d in debts) {
        if (d.id == targetDebtId) {
          _handledInitialTarget = true;
          final remaining = remainingByDebtId[d.id] ?? d.amount;
          final isSettled = !d.isOpen || allSettled || remaining <= 0.005;
          final isPartial = !isSettled && remaining < d.amount - 0.005;
          final statusLabel = d.isSettledByOffset
              ? 'Settled by debt offset'
              : isSettled
                  ? 'Settled'
                  : isPartial
                      ? 'Partial (${_formatAmount(remaining)} left)'
                      : 'Open';
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _showDebtDetails(d, remaining, statusLabel, payments);
          });
          return;
        }
      }
    }
  }

  void _showPendingPaymentSheet(Payment payment) {
    final payer = _formatMemberLabel(payment.payerId);
    final recipient = _formatMemberLabel(payment.recipientId);
    final uid = _currentUser?.uid;
    final isRecipient = uid == payment.recipientId;
    final isPayer = uid == payment.payerId;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Payment request',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '$payer → $recipient: ${_formatAmount(payment.amount)}',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              if (payment.note != null && payment.note!.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  payment.note!.trim(),
                  style: const TextStyle(fontSize: 13.5, color: AppColors.muted),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isPayer)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _cancelPayment(payment);
                      },
                      child: const Text('Cancel'),
                    ),
                  if (isRecipient)
                    FilledButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _confirmPayment(payment);
                      },
                      child: const Text('Confirm'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Payment> _linkedPendingPaymentsForDebt(
    Debt debt,
    List<Payment> payments,
  ) {
    return payments
        .where(
          (p) =>
              p.isPending &&
              (p.debtId == debt.id ||
                  (p.debtId == null &&
                      p.payerId == debt.debtorId &&
                      p.recipientId == debt.creditorId)),
        )
        .toList();
  }

  bool _canDeleteDebt(Debt debt, double remaining, List<Payment> payments) {
    final uid = _currentUser?.uid;
    if (uid == null || uid.isEmpty) return false;
    final group = _activeGroup.id.isNotEmpty ? _activeGroup : widget.group;
    final isAuthorized = uid == debt.creatorId || uid == group.creatorId;
    if (!isAuthorized) return false;
    if (!debt.isOpen || debt.hasOffset || debt.hasConfirmedPayment) return false;
    if ((remaining - debt.effectiveOpenAmount).abs() > 0.005) return false;
    if (payments.any((p) => p.isConfirmed && p.debtId == debt.id)) return false;
    return true;
  }

  Future<void> _confirmAndDeleteDebt(Debt debt, List<Payment> payments) async {
    final userId = _currentUser?.uid;
    if (userId == null || userId.isEmpty) return;

    final linkedPending = _linkedPendingPaymentsForDebt(debt, payments);
    final summary = _formatNeedsToPaySentence(debt.debtorId, debt.creditorId);
    final amountText = _formatAmount(debt.amount);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete debt?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$summary — $amountText',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
            if (debt.note != null && debt.note!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Note: ${debt.note!.trim()}',
                style: const TextStyle(fontSize: 13.5, color: AppColors.muted),
              ),
            ],
            const SizedBox(height: 10),
            const Text(
              'This permanently removes the debt. Confirmed payment history is never deleted.',
              style: TextStyle(fontSize: 13, color: AppColors.muted),
            ),
            if (linkedPending.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${linkedPending.length} pending payment '
                '${linkedPending.length == 1 ? 'request' : 'requests'} '
                'linked to this debt will be cancelled.',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.warning,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.negative,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete debt'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;

    try {
      await _groupService.deleteDebt(
        groupId: widget.group.id,
        debtId: debt.id,
        userId: userId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            linkedPending.isNotEmpty
                ? 'Debt deleted and pending payment requests cancelled'
                : 'Debt deleted',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final message =
          e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete debt: $message'),
          backgroundColor: AppColors.negative,
        ),
      );
    }
  }

  void _showDebtDetails(
    Debt debt,
    double remaining,
    String statusLabel,
    List<Payment> payments,
  ) {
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
    final canDelete = _canDeleteDebt(debt, remaining, payments);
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
              const Text(
                'Debt details',
                style: TextStyle(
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
              if (canDelete) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _confirmAndDeleteDebt(debt, payments);
                    },
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: AppColors.negative,
                    ),
                    label: const Text(
                      'Delete debt',
                      style: TextStyle(color: AppColors.negative),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.negativeBorder),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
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

  Widget _buildDebtCard(
    Debt debt,
    double remaining,
    bool allSettled,
    List<Payment> payments,
  ) {
    final debtor = _formatMemberLabel(debt.debtorId);
    final creditor = _formatMemberObjectLabel(debt.creditorId);
    final isDebtorCurrentUser = _isCurrentUser(debt.debtorId);
    final bool isSettled = !debt.isOpen || allSettled || remaining <= 0.005;
    final bool isPartial = !isSettled && remaining < debt.amount - 0.005;
    final canDelete = _canDeleteDebt(debt, remaining, payments);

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
            onTap: () => _showDebtDetails(debt, remaining, statusLabel, payments),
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
                  if (canDelete) ...[
                    const SizedBox(width: 2),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 19,
                        color: AppColors.muted,
                      ),
                      tooltip: 'Delete debt',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () => _confirmAndDeleteDebt(debt, payments),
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
}
