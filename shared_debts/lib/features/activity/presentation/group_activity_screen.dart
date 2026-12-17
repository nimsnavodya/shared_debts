import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../../app/navigation/app_bottom_nav_bar.dart';
import '../../../app/navigation/signed_in_nav_bar.dart';
import '../../../app/theme/app_theme.dart';
import '../../../shared/utils/formatters.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../groups/data/group_service.dart';
import '../../groups/models/group.dart';
import '../../notifications/data/reminder_service.dart';
import '../../payments/models/payment.dart';
import '../../auth/data/auth_service.dart';
import '../models/group_activity.dart';

class GroupActivityScreen extends StatefulWidget {
  const GroupActivityScreen({
    super.key,
    required this.group,
    this.groupService,
    this.authService,
    this.reminderService,
    this.now,
    this.onSelectRootTab,
  });

  final Group group;
  final GroupService? groupService;
  final AuthService? authService;
  final ReminderService? reminderService;
  final DateTime Function()? now;
  final ValueChanged<AppBottomNavTab>? onSelectRootTab;

  @override
  State<GroupActivityScreen> createState() => _GroupActivityScreenState();
}

class _GroupActivityScreenState extends State<GroupActivityScreen> {
  late GroupService _groupService;
  late AuthService _authService;
  late ReminderService _reminderService;
  int _retryCounter = 0;

  late Stream<Group?> _groupStream;
  late Stream<List<GroupActivity>> _activitiesStream;
  late Stream<List<Debt>> _debtsStream;
  late Stream<List<Payment>> _paymentsStream;
  Stream<List<TripExpense>>? _expensesStream;
  String? _activitiesStreamUserId;

  bool? _lastRulesPending;
  List<GroupActivity>? _lastRecordedActivities;
  List<Debt>? _lastDebts;
  List<TripExpense>? _lastExpenses;
  List<Payment>? _lastPayments;
  List<GroupActivity> _cachedTimeline = const [];

  @override
  void initState() {
    super.initState();
    _groupService = widget.groupService ?? GroupService();
    _authService = widget.authService ?? AuthService();
    _reminderService = widget.reminderService ?? ReminderService();
    _initStreams();
  }

  void _initStreams() {
    final userId = _currentUser?.uid;
    _activitiesStreamUserId = userId;
    _groupStream = _groupService.streamGroup(widget.group.id);
    _activitiesStream = _groupService.streamActivities(
      widget.group.id,
      userId: userId,
    );
    _debtsStream = _groupService.streamDebts(widget.group.id);
    _paymentsStream = _groupService.streamPayments(widget.group.id);
    _expensesStream = widget.group.kind == GroupKind.trip
        ? _groupService.streamExpenses(widget.group.id)
        : null;
  }

  Stream<List<GroupActivity>> _getActivitiesStream(String? userId) {
    if (_activitiesStreamUserId != userId) {
      _activitiesStreamUserId = userId;
      _activitiesStream = _groupService.streamActivities(
        widget.group.id,
        userId: userId,
      );
    }
    return _activitiesStream;
  }

  Stream<List<TripExpense>> _getExpensesStream(bool isTrip) {
    if (!isTrip) {
      return _expensesStream ??= Stream.value(const <TripExpense>[]);
    }
    return _expensesStream ??= _groupService.streamExpenses(widget.group.id);
  }

  List<GroupActivity> _getTimeline({
    required bool isActivityRulesPending,
    required List<GroupActivity> recordedActivities,
    required List<Debt> debts,
    required List<TripExpense> expenses,
    required List<Payment> payments,
  }) {
    if (_lastRulesPending == isActivityRulesPending &&
        identical(_lastRecordedActivities, recordedActivities) &&
        identical(_lastDebts, debts) &&
        identical(_lastExpenses, expenses) &&
        identical(_lastPayments, payments)) {
      return _cachedTimeline;
    }
    _lastRulesPending = isActivityRulesPending;
    _lastRecordedActivities = recordedActivities;
    _lastDebts = debts;
    _lastExpenses = expenses;
    _lastPayments = payments;
    _cachedTimeline = GroupActivity.buildTimeline(
      recordedActivities: isActivityRulesPending ? const [] : recordedActivities,
      debts: debts,
      expenses: expenses,
      payments: payments,
    );
    return _cachedTimeline;
  }

  void _retry() {
    setState(() {
      _retryCounter++;
      _initStreams();
    });
  }

  @override
  void didUpdateWidget(covariant GroupActivityScreen oldWidget) {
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
      _initStreams();
    }
  }

  User? get _currentUser => _authService.currentUser;

  bool _isCurrentUser(String? memberId) {
    final uid = _currentUser?.uid;
    return uid != null && memberId != null && memberId.trim() == uid;
  }

  String _resolveName(Group group, String? memberId) {
    if (memberId == null || memberId.trim().isEmpty) {
      return 'Member';
    }
    return formatMemberLabel(
      memberId: memberId,
      group: group,
      currentUser: _currentUser,
    );
  }

  String _resolveObjectName(Group group, String? memberId) {
    return _isCurrentUser(memberId) ? 'you' : _resolveName(group, memberId);
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _currentUser?.uid;

    return StreamBuilder<Group?>(
      key: ValueKey('activity_group_${widget.group.id}_$_retryCounter'),
      initialData:
          _groupService.getInitialGroup(widget.group.id) ?? widget.group,
      stream: _groupStream,
      builder: (context, groupSnapshot) {
        final group = groupSnapshot.data ?? widget.group;
        final groupCurrency = group.effectiveCurrency;
        final isTrip = group.kind == GroupKind.trip;
        final isKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

        return Scaffold(
          backgroundColor: AppColors.background,
          extendBody: true,
          bottomNavigationBar: isKeyboardVisible
              ? null
              : SignedInNavBar(
                  currentTab: AppBottomNavTab.groups,
                  authService: _authService,
                  groupService: _groupService,
                  reminderService: _reminderService,
                  onSelectRootTab: widget.onSelectRootTab,
                ),
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Activity',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  group.name,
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
          ),
          body: StreamBuilder<List<GroupActivity>>(
            key: ValueKey('activities_${group.id}_$_retryCounter'),
            initialData: _groupService.getInitialActivities(
              group.id,
              userId: currentUserId,
            ),
            stream: _getActivitiesStream(currentUserId),
            builder: (context, activitySnapshot) {
              return StreamBuilder<List<Debt>>(
                initialData: _groupService.getInitialDebts(group.id),
                stream: _debtsStream,
                builder: (context, debtSnapshot) {
                  return StreamBuilder<List<Payment>>(
                    initialData: _groupService.getInitialPayments(group.id),
                    stream: _paymentsStream,
                    builder: (context, paymentSnapshot) {
                      return StreamBuilder<List<TripExpense>>(
                        initialData: isTrip
                            ? _groupService.getInitialExpenses(group.id)
                            : const <TripExpense>[],
                        stream: _getExpensesStream(isTrip),
                        builder: (context, expenseSnapshot) {
                          final sourceError = debtSnapshot.error ??
                              paymentSnapshot.error ??
                              expenseSnapshot.error;
                          final activityError = activitySnapshot.error;
                          final isActivityRulesPending =
                              activityError is FirebaseException &&
                                  activityError.code == 'permission-denied' &&
                                  sourceError == null;

                          final error = sourceError ??
                              (isActivityRulesPending ? null : activityError);

                          if (error != null) {
                            return _buildErrorState(context, error);
                          }

                          final isLoading = (!isActivityRulesPending &&
                                  activitySnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !activitySnapshot.hasData) ||
                              (debtSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !debtSnapshot.hasData) ||
                              (paymentSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !paymentSnapshot.hasData) ||
                              (isTrip &&
                                  expenseSnapshot.connectionState ==
                                      ConnectionState.waiting &&
                                  !expenseSnapshot.hasData);

                          if (isLoading) {
                            return const Center(
                              child: CircularProgressIndicator(
                                color: AppColors.ink,
                              ),
                            );
                          }

                          final timeline = _getTimeline(
                            isActivityRulesPending: isActivityRulesPending,
                            recordedActivities:
                                activitySnapshot.data ?? const [],
                            debts: debtSnapshot.data ?? const [],
                            expenses: isTrip
                                ? (expenseSnapshot.data ?? const [])
                                : const [],
                            payments: paymentSnapshot.data ?? const [],
                          );

                          if (timeline.isEmpty) {
                            return Column(
                              children: [
                                if (isActivityRulesPending)
                                  _buildRulesPendingBanner(context),
                                Expanded(child: _buildEmptyState(context)),
                              ],
                            );
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isActivityRulesPending)
                                _buildRulesPendingBanner(context),
                              Expanded(
                                child: ListView.separated(
                                  padding: EdgeInsets.fromLTRB(
                                    16,
                                    12,
                                    16,
                                    AppBottomNavBar.bottomScrollPadding(
                                      context,
                                    ),
                                  ),
                                  itemCount: timeline.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) {
                                    return _buildActivityCard(
                                      context,
                                      group,
                                      timeline[index],
                                      groupCurrency,
                                    );
                                  },
                                ),
                              ),
                            ],
                          );
                        },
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

  Widget _buildRulesPendingBanner(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warningBorder),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: AppColors.warning,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Showing history from existing records. Publish the updated '
              'Firestore rules to enable full activity logging.',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, Object error) {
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
                'Failed to load activity history',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                '$error',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _retry,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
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
                  Icons.history,
                  size: 24,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'No activity yet',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Debts, trip expenses, payment updates, and new members will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showActivityDetails(
    BuildContext context,
    GroupActivity activity,
    _ActivityPresentation style,
    String timeLabel,
  ) {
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
                style.headline,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              if (style.amountBadge != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Amount: ${style.amountBadge!}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: style.accentColor,
                    ),
                  ),
                ),
              if (style.fullDetail.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    style.fullDetail,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              if (activity.note != null && activity.note!.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Note: ${activity.note!.trim()}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              Text(
                timeLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActivityCard(
    BuildContext context,
    Group group,
    GroupActivity activity,
    String groupCurrency,
  ) {
    final style = _styleForActivity(context, group, activity, groupCurrency);
    final timeLabel = formatActivityTimestamp(
      activity.createdAt,
      now: widget.now?.call(),
    );

    return Container(
      decoration: AppColors.cardDecoration(radius: 16),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _showActivityDetails(context, activity, style, timeLabel),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.subtleSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    style.icon,
                    size: 17,
                    color: style.accentColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              style.headline,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                                color: AppColors.ink,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (style.amountBadge != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              style.amountBadge!,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: style.accentColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (style.detail.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          style.detail,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      const SizedBox(height: 2),
                      Text(
                        timeLabel,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.muted,
                        ),
                      ),
                      if (activity.note != null &&
                          activity.note!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          activity.note!.trim(),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontStyle: FontStyle.italic,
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
          ),
        ),
      ),
    );
  }

  _ActivityPresentation _styleForActivity(
    BuildContext context,
    Group group,
    GroupActivity activity,
    String groupCurrency,
  ) {
    final actor = _resolveName(group, activity.actorId);
    final amountText = activity.amount != null
        ? formatAmount(activity.amount!, currency: groupCurrency)
        : null;

    switch (activity.type) {
      case GroupActivityType.debtAdded:
        final debtor = _resolveName(group, activity.debtorId);
        final creditor = _resolveObjectName(group, activity.creditorId);
        final isDebtorCurrentUser = _isCurrentUser(activity.debtorId);
        final detail =
            '$debtor ${isDebtorCurrentUser ? 'need to pay' : 'needs to pay'} $creditor';
        return _ActivityPresentation(
          icon: Icons.swap_horiz,
          accentColor: AppColors.ink,
          headline: '$actor added a debt',
          detail: detail,
          fullDetail: detail,
          amountBadge: amountText,
        );

      case GroupActivityType.expenseAdded:
        final payer = _resolveObjectName(group, activity.paidById);
        final title = activity.title ?? 'Trip expense';
        final count = activity.participantCount;
        final splitSuffix = (count != null && count > 0)
            ? ' · Split $count ${count == 1 ? 'way' : 'ways'}'
            : '';
        return _ActivityPresentation(
          icon: Icons.receipt_long_outlined,
          accentColor: AppColors.ink,
          headline: '$actor added a trip expense',
          detail: '$title · Paid by $payer',
          fullDetail: '$title · Paid by $payer$splitSuffix',
          amountBadge: amountText,
        );

      case GroupActivityType.paymentRequested:
        final recipient = _resolveName(
          group,
          activity.recipientId ?? activity.targetUserId,
        );
        final detail = 'To $recipient';
        return _ActivityPresentation(
          icon: Icons.send_outlined,
          accentColor: AppColors.ink,
          headline: '$actor sent a payment request',
          detail: detail,
          fullDetail: detail,
          amountBadge: amountText,
        );

      case GroupActivityType.paymentConfirmed:
        final payer = _resolveName(
          group,
          activity.payerId ?? activity.targetUserId,
        );
        final detail = 'From $payer';
        return _ActivityPresentation(
          icon: Icons.check_circle_outline,
          accentColor: AppColors.positive,
          headline: '$actor confirmed a payment',
          detail: detail,
          fullDetail: detail,
          amountBadge: amountText,
        );

      case GroupActivityType.paymentCancelled:
        final recipient = _resolveName(
          group,
          activity.recipientId ?? activity.targetUserId,
        );
        final detail = 'To $recipient';
        return _ActivityPresentation(
          icon: Icons.cancel_outlined,
          accentColor: AppColors.muted,
          headline: '$actor cancelled a payment request',
          detail: detail,
          fullDetail: detail,
          amountBadge: amountText,
        );

      case GroupActivityType.debtOffset:
        final names = activity.participantIds
            .map((id) => _resolveName(group, id))
            .toList();
        final circleText = names.isNotEmpty
            ? '${names.join(' → ')} → ${names.first}'
            : 'Circular debt offset';
        final groupsText = activity.affectedGroupNames.isNotEmpty
            ? 'Groups: ${activity.affectedGroupNames.join(', ')}'
            : group.name;
        final offsetCurrency = activity.currency ?? groupCurrency;
        final offsetBadge = activity.amount != null
            ? formatAmount(activity.amount!, currency: offsetCurrency)
            : null;
        return _ActivityPresentation(
          icon: Icons.compare_arrows,
          accentColor: AppColors.positive,
          headline: 'Debt offset applied',
          detail: '$circleText · $groupsText',
          fullDetail:
              '$circleText\n$groupsText\nSettled by debt offset (no money transferred)',
          amountBadge: offsetBadge,
        );

      case GroupActivityType.memberJoined:
        return _ActivityPresentation(
          icon: Icons.person_add_alt_1_outlined,
          accentColor: AppColors.ink,
          headline: '$actor joined the group',
          detail: '',
          fullDetail: 'Joined ${group.name}',
          amountBadge: null,
        );
    }
  }
}

class _ActivityPresentation {
  const _ActivityPresentation({
    required this.icon,
    required this.accentColor,
    required this.headline,
    required this.detail,
    required this.fullDetail,
    required this.amountBadge,
  });

  final IconData icon;
  final Color accentColor;
  final String headline;
  final String detail;
  final String fullDetail;
  final String? amountBadge;
}
