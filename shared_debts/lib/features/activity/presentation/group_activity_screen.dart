import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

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

  late Group _group;
  List<GroupActivity>? _activities;
  List<Debt>? _debts;
  List<Payment>? _payments;
  List<TripExpense>? _expenses;

  bool _hasActivities = false;
  bool _hasDebts = false;
  bool _hasPayments = false;
  bool _hasExpenses = false;

  Object? _activitiesError;
  Object? _debtsError;
  Object? _paymentsError;
  Object? _expensesError;

  StreamSubscription<Group?>? _groupSub;
  StreamSubscription<List<GroupActivity>>? _activitiesSub;
  StreamSubscription<List<Debt>>? _debtsSub;
  StreamSubscription<List<Payment>>? _paymentsSub;
  StreamSubscription<List<TripExpense>>? _expensesSub;
  bool _isSubscribedToExpenses = false;
  bool _isSubscribing = false;
  String? _subscribedUserId;

  bool? _lastRulesPending;
  List<GroupActivity>? _lastRecordedActivities;
  List<Debt>? _lastDebts;
  List<TripExpense>? _lastExpenses;
  List<Payment>? _lastPayments;
  List<GroupActivity> _cachedTimeline = const [];
  List<_ActivityListItem?> _itemCache = const [];
  DateTime _timelineNow = DateTime.now();

  final Map<String, String> _memberLabelCache = {};
  final Map<String, String> _memberObjectLabelCache = {};

  @override
  void initState() {
    super.initState();
    _groupService = widget.groupService ?? GroupService();
    _authService = widget.authService ?? AuthService();
    _reminderService = widget.reminderService ?? ReminderService();
    _initStreams();
  }

  @override
  void dispose() {
    _cancelSubscriptions();
    super.dispose();
  }

  void _cancelSubscriptions() {
    _groupSub?.cancel();
    _groupSub = null;
    _activitiesSub?.cancel();
    _activitiesSub = null;
    _debtsSub?.cancel();
    _debtsSub = null;
    _paymentsSub?.cancel();
    _paymentsSub = null;
    _expensesSub?.cancel();
    _expensesSub = null;
    _isSubscribedToExpenses = false;
  }

  void _clearLabelCaches() {
    _memberLabelCache.clear();
    _memberObjectLabelCache.clear();
  }

  void _invalidateItemCache() {
    _itemCache = List<_ActivityListItem?>.filled(_cachedTimeline.length, null);
  }

  void _initStreams() {
    _cancelSubscriptions();
    _isSubscribing = true;
    try {
      final userId = _currentUser?.uid;
      _subscribedUserId = userId;
      _group = _groupService.getInitialGroup(widget.group.id) ?? widget.group;
      final isTrip = _group.kind == GroupKind.trip;

      final initialActivities = _groupService.getInitialActivities(
        widget.group.id,
        userId: userId,
      );
      _activities = initialActivities;
      _hasActivities = initialActivities != null;
      _activitiesError = null;

      final initialDebts = _groupService.getInitialDebts(widget.group.id);
      _debts = initialDebts;
      _hasDebts = initialDebts != null;
      _debtsError = null;

      final initialPayments = _groupService.getInitialPayments(widget.group.id);
      _payments = initialPayments;
      _hasPayments = initialPayments != null;
      _paymentsError = null;

      final initialExpenses = isTrip
          ? _groupService.getInitialExpenses(widget.group.id)
          : const <TripExpense>[];
      _expenses = initialExpenses;
      _hasExpenses = !isTrip || initialExpenses != null;
      _expensesError = null;

      _clearLabelCaches();
      _lastRulesPending = null;
      _recomputeTimeline();

      _groupSub = _groupService.streamGroup(widget.group.id).listen(
        (nextGroup) {
          if (!mounted) return;
          final resolved = nextGroup ?? widget.group;
          if (identical(_group, resolved)) return;
          final wasTrip = _group.kind == GroupKind.trip;
          _group = resolved;
          final nowIsTrip = _group.kind == GroupKind.trip;
          _clearLabelCaches();

          if (nowIsTrip && !wasTrip && !_isSubscribedToExpenses) {
            final cachedExpenses = _groupService.getInitialExpenses(_group.id);
            _expenses = cachedExpenses;
            _hasExpenses = cachedExpenses != null;
            _expensesError = null;
            _recomputeTimeline();
            _subscribeExpenses();
          } else if (!nowIsTrip && _isSubscribedToExpenses) {
            _expensesSub?.cancel();
            _expensesSub = null;
            _isSubscribedToExpenses = false;
            _expenses = const <TripExpense>[];
            _hasExpenses = true;
            _expensesError = null;
            _recomputeTimeline();
          } else {
            _invalidateItemCache();
          }

          if (!_isSubscribing) {
            setState(() {});
          }
        },
        onError: (_) {
          // Keep falling back to initial/widget group data if group stream fails.
        },
      );

      _subscribeActivities(userId);

      _debtsSub = _groupService.streamDebts(widget.group.id).listen(
        (debts) {
          if (!mounted) return;
          if (_hasDebts &&
              _debtsError == null &&
              identical(_debts, debts)) {
            return;
          }
          _debts = debts;
          _hasDebts = true;
          _debtsError = null;
          _recomputeTimeline();
          if (!_isSubscribing) {
            setState(() {});
          }
        },
        onError: (Object error) {
          if (!mounted) return;
          _hasDebts = true;
          _debtsError = error;
          _recomputeTimeline();
          if (!_isSubscribing) {
            setState(() {});
          }
        },
      );

      _paymentsSub = _groupService.streamPayments(widget.group.id).listen(
        (payments) {
          if (!mounted) return;
          if (_hasPayments &&
              _paymentsError == null &&
              identical(_payments, payments)) {
            return;
          }
          _payments = payments;
          _hasPayments = true;
          _paymentsError = null;
          _recomputeTimeline();
          if (!_isSubscribing) {
            setState(() {});
          }
        },
        onError: (Object error) {
          if (!mounted) return;
          _hasPayments = true;
          _paymentsError = error;
          _recomputeTimeline();
          if (!_isSubscribing) {
            setState(() {});
          }
        },
      );

      if (isTrip) {
        _subscribeExpenses();
      }
    } finally {
      _isSubscribing = false;
    }
  }

  void _subscribeActivities(String? userId) {
    _activitiesSub?.cancel();
    _subscribedUserId = userId;
    _activitiesSub = _groupService
        .streamActivities(widget.group.id, userId: userId)
        .listen(
      (activities) {
        if (!mounted) return;
        if (_hasActivities &&
            _activitiesError == null &&
            identical(_activities, activities)) {
          return;
        }
        _activities = activities;
        _hasActivities = true;
        _activitiesError = null;
        _recomputeTimeline();
        if (!_isSubscribing) {
          setState(() {});
        }
      },
      onError: (Object error) {
        if (!mounted) return;
        _hasActivities = true;
        _activitiesError = error;
        _recomputeTimeline();
        if (!_isSubscribing) {
          setState(() {});
        }
      },
    );
  }

  void _subscribeExpenses() {
    _expensesSub?.cancel();
    _isSubscribedToExpenses = true;
    _expensesSub = _groupService.streamExpenses(_group.id).listen(
      (expenses) {
        if (!mounted) return;
        if (_hasExpenses &&
            _expensesError == null &&
            identical(_expenses, expenses)) {
          return;
        }
        _expenses = expenses;
        _hasExpenses = true;
        _expensesError = null;
        _recomputeTimeline();
        if (!_isSubscribing) {
          setState(() {});
        }
      },
      onError: (Object error) {
        if (!mounted) return;
        _hasExpenses = true;
        _expensesError = error;
        _recomputeTimeline();
        if (!_isSubscribing) {
          setState(() {});
        }
      },
    );
  }

  bool get _isActivityRulesPending {
    final sourceError = _debtsError ?? _paymentsError ?? _expensesError;
    final activityError = _activitiesError;
    return activityError is FirebaseException &&
        activityError.code == 'permission-denied' &&
        sourceError == null;
  }

  void _recomputeTimeline() {
    final isTrip = _group.kind == GroupKind.trip;
    final isRulesPending = _isActivityRulesPending;
    final recordedActivities = _activities ?? const <GroupActivity>[];
    final debts = _debts ?? const <Debt>[];
    final expenses =
        isTrip ? (_expenses ?? const <TripExpense>[]) : const <TripExpense>[];
    final payments = _payments ?? const <Payment>[];

    if (_lastRulesPending == isRulesPending &&
        identical(_lastRecordedActivities, recordedActivities) &&
        identical(_lastDebts, debts) &&
        identical(_lastExpenses, expenses) &&
        identical(_lastPayments, payments)) {
      return;
    }

    _lastRulesPending = isRulesPending;
    _lastRecordedActivities = recordedActivities;
    _lastDebts = debts;
    _lastExpenses = expenses;
    _lastPayments = payments;
    _timelineNow = (widget.now?.call() ?? DateTime.now()).toLocal();
    _cachedTimeline = GroupActivity.buildTimeline(
      recordedActivities: isRulesPending ? const [] : recordedActivities,
      debts: debts,
      expenses: expenses,
      payments: payments,
    );
    _invalidateItemCache();
  }

  _ActivityListItem _getListItem(int index) {
    final existing = _itemCache[index];
    if (existing != null) return existing;

    final activity = _cachedTimeline[index];
    final style = _styleForActivity(
      _group,
      activity,
      _group.effectiveCurrency,
    );
    final timeLabel = formatActivityTimestamp(
      activity.createdAt,
      now: _timelineNow,
    );
    final rawNote = activity.note?.trim();
    final trimmedNote =
        (rawNote != null && rawNote.isNotEmpty) ? rawNote : null;
    final built = _ActivityListItem(
      activity: activity,
      style: style,
      timeLabel: timeLabel,
      trimmedNote: trimmedNote,
    );
    _itemCache[index] = built;
    return built;
  }

  void _retry() {
    setState(() {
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
      return;
    }
    if (widget.now != oldWidget.now) {
      _timelineNow = (widget.now?.call() ?? DateTime.now()).toLocal();
      _invalidateItemCache();
    }
    final nextUserId = _currentUser?.uid;
    if (nextUserId != _subscribedUserId) {
      _clearLabelCaches();
      _invalidateItemCache();
      final cachedActivities = _groupService.getInitialActivities(
        widget.group.id,
        userId: nextUserId,
      );
      _activities = cachedActivities;
      _hasActivities = cachedActivities != null;
      _activitiesError = null;
      _recomputeTimeline();
      _isSubscribing = true;
      try {
        _subscribeActivities(nextUserId);
      } finally {
        _isSubscribing = false;
      }
    } else if (widget.authService != oldWidget.authService) {
      _clearLabelCaches();
      _invalidateItemCache();
    }
  }

  User? get _currentUser => _authService.currentUser;

  bool _isCurrentUser(String? memberId) {
    final uid = _currentUser?.uid;
    return uid != null && memberId != null && memberId.trim() == uid;
  }

  String _resolveName(Group group, String? memberId) {
    if (memberId == null) return 'Member';
    final cleanId = memberId.trim();
    if (cleanId.isEmpty) return 'Member';
    return _memberLabelCache[cleanId] ??= formatMemberLabel(
      memberId: cleanId,
      group: group,
      currentUser: _currentUser,
    );
  }

  String _resolveObjectName(Group group, String? memberId) {
    if (_isCurrentUser(memberId)) return 'you';
    if (memberId == null) return 'Member';
    final cleanId = memberId.trim();
    if (cleanId.isEmpty) return 'Member';
    return _memberObjectLabelCache[cleanId] ??= _resolveName(group, cleanId);
  }

  Widget _buildBody(BuildContext context) {
    final isTrip = _group.kind == GroupKind.trip;
    final sourceError = _debtsError ?? _paymentsError ?? _expensesError;
    final activityError = _activitiesError;
    final isActivityRulesPending = _isActivityRulesPending;
    final error = sourceError ?? (isActivityRulesPending ? null : activityError);

    if (error != null) {
      return _buildErrorState(context, error);
    }

    final isLoading = (!isActivityRulesPending && !_hasActivities) ||
        !_hasDebts ||
        !_hasPayments ||
        (isTrip && !_hasExpenses);

    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.ink),
      );
    }

    final timeline = _cachedTimeline;
    if (timeline.isEmpty) {
      return Column(
        children: [
          if (isActivityRulesPending) _buildRulesPendingBanner(context),
          Expanded(child: _buildEmptyState(context)),
        ],
      );
    }

    final bottomPadding = AppBottomNavBar.bottomScrollPadding(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isActivityRulesPending) _buildRulesPendingBanner(context),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPadding),
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            addAutomaticKeepAlives: false,
            itemCount: timeline.length,
            itemBuilder: (context, index) {
              final item = _getListItem(index);
              final card = _ActivityCard(
                item: item,
                onTap: () => _showActivityDetails(
                  context,
                  item.activity,
                  item.style,
                  item.timeLabel,
                ),
              );
              if (index == timeline.length - 1) return card;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: card,
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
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
              _group.name,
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
      body: _buildBody(context),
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

  _ActivityPresentation _styleForActivity(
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

class _ActivityListItem {
  const _ActivityListItem({
    required this.activity,
    required this.style,
    required this.timeLabel,
    required this.trimmedNote,
  });

  final GroupActivity activity;
  final _ActivityPresentation style;
  final String timeLabel;
  final String? trimmedNote;
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.item,
    required this.onTap,
  });

  final _ActivityListItem item;
  final VoidCallback onTap;

  static final BoxDecoration _cardDecoration = AppColors.cardDecoration(
    radius: 16,
  );
  static const BoxDecoration _iconBoxDecoration = BoxDecoration(
    color: AppColors.subtleSurface,
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );
  static const EdgeInsets _cardPadding = EdgeInsets.symmetric(
    horizontal: 14,
    vertical: 11,
  );
  static const TextStyle _headlineStyle = TextStyle(
    fontWeight: FontWeight.w600,
    fontSize: 13.5,
    color: AppColors.ink,
  );
  static const TextStyle _detailStyle = TextStyle(
    fontSize: 12,
    color: AppColors.muted,
  );
  static const TextStyle _timeStyle = TextStyle(
    fontSize: 11.5,
    color: AppColors.muted,
  );
  static const TextStyle _noteStyle = TextStyle(
    fontSize: 11.5,
    fontStyle: FontStyle.italic,
    color: AppColors.muted,
  );
  static const TextStyle _amountInkStyle = TextStyle(
    fontWeight: FontWeight.w700,
    fontSize: 13.5,
    color: AppColors.ink,
  );
  static const TextStyle _amountPositiveStyle = TextStyle(
    fontWeight: FontWeight.w700,
    fontSize: 13.5,
    color: AppColors.positive,
  );
  static const TextStyle _amountMutedStyle = TextStyle(
    fontWeight: FontWeight.w700,
    fontSize: 13.5,
    color: AppColors.muted,
  );

  static TextStyle _amountStyleFor(Color accentColor) {
    if (accentColor == AppColors.ink) return _amountInkStyle;
    if (accentColor == AppColors.positive) return _amountPositiveStyle;
    if (accentColor == AppColors.muted) return _amountMutedStyle;
    return TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 13.5,
      color: accentColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = item.style;
    final amountBadge = style.amountBadge;
    final trimmedNote = item.trimmedNote;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: _cardDecoration,
        child: Padding(
          padding: _cardPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 34,
                height: 34,
                child: DecoratedBox(
                  decoration: _iconBoxDecoration,
                  child: Center(
                    child: Icon(
                      style.icon,
                      size: 17,
                      color: style.accentColor,
                    ),
                  ),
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
                            style: _headlineStyle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (amountBadge != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            amountBadge,
                            style: _amountStyleFor(style.accentColor),
                          ),
                        ],
                      ],
                    ),
                    if (style.detail.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        style.detail,
                        style: _detailStyle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(item.timeLabel, style: _timeStyle),
                    if (trimmedNote != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        trimmedNote,
                        style: _noteStyle,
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
    );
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
