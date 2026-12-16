import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/debt.dart';
import '../models/group.dart';
import '../models/payment.dart';
import '../models/trip_expense.dart';
import '../services/auth_service.dart';
import '../services/group_service.dart';
import '../services/reminder_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/personal_debts_calculator.dart';
import 'group_details_screen.dart';

/// Lists every distinct other member who shares at least one group with the
/// signed-in user so they can view a read-only personal debt summary by person.
class PersonalDebtsScreen extends StatefulWidget {
  const PersonalDebtsScreen({
    super.key,
    this.authService,
    this.groupService,
    this.reminderService,
  });

  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;

  @override
  State<PersonalDebtsScreen> createState() => _PersonalDebtsScreenState();
}

class _PersonalDebtsScreenState extends State<PersonalDebtsScreen> {
  late AuthService _authService;
  late GroupService _groupService;
  late ReminderService _reminderService;
  int _retryCounter = 0;

  @override
  void initState() {
    super.initState();
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();
  }

  @override
  void didUpdateWidget(covariant PersonalDebtsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authService != oldWidget.authService) {
      _authService = widget.authService ?? AuthService();
    }
    if (widget.groupService != oldWidget.groupService) {
      _groupService = widget.groupService ?? GroupService();
    }
    if (widget.reminderService != oldWidget.reminderService) {
      _reminderService = widget.reminderService ?? ReminderService();
    }
  }

  User? get _currentUser => _authService.currentUser;

  void _openPersonDetail(SharedPersonSummary person) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PersonDebtDetailScreen(
          otherUserId: person.memberId,
          initialFirstName: person.firstName,
          authService: _authService,
          groupService: _groupService,
          reminderService: _reminderService,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveUserId = _currentUser?.uid ?? 'guest_user';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Personal debts'),
      ),
      body: StreamBuilder<List<Group>>(
        key: ValueKey(_retryCounter),
        initialData: _groupService.getInitialGroups(effectiveUserId),
        stream: _groupService.streamGroups(effectiveUserId),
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
            return _CenteredStatusCard(
              icon: Icons.error_outline,
              iconColor: AppColors.negative,
              title: 'Could not load people',
              subtitle: 'Please check your connection and try again.',
              actionLabel: 'Retry',
              onAction: () => setState(() => _retryCounter++),
            );
          }

          final groups = snapshot.data ?? const <Group>[];
          final people = buildSharedPeopleList(
            currentUserId: effectiveUserId,
            groups: groups,
          );

          if (people.isEmpty) {
            return const _CenteredStatusCard(
              icon: Icons.people_outline,
              iconColor: AppColors.ink,
              title: 'No shared group members found',
              subtitle:
                  'When you share a group with someone else, they will appear here.',
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            itemCount: people.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final person = people[index];
              final initial = person.firstName.isNotEmpty
                  ? String.fromCharCode(person.firstName.runes.first)
                      .toUpperCase()
                  : 'M';
              final groupCountText =
                  '${person.sharedGroupCount} '
                  '${person.sharedGroupCount == 1 ? 'shared group' : 'shared groups'}';

              return Container(
                decoration: AppColors.cardDecoration(radius: 18),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _openPersonDetail(person),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 19,
                            backgroundColor: AppColors.ink,
                            child: Text(
                              initial,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  person.firstName,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.ink,
                                    letterSpacing: -0.2,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  groupCountText,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.muted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: AppColors.hint,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Read-only detail screen showing the signed-in user's overall per-currency
/// balance and group-by-group debt and payment history with one other member.
class PersonDebtDetailScreen extends StatefulWidget {
  const PersonDebtDetailScreen({
    super.key,
    required this.otherUserId,
    required this.initialFirstName,
    this.authService,
    this.groupService,
    this.reminderService,
  });

  final String otherUserId;
  final String initialFirstName;
  final AuthService? authService;
  final GroupService? groupService;
  final ReminderService? reminderService;

  @override
  State<PersonDebtDetailScreen> createState() => _PersonDebtDetailScreenState();
}

class _PersonDebtDetailScreenState extends State<PersonDebtDetailScreen> {
  late AuthService _authService;
  late GroupService _groupService;
  late ReminderService _reminderService;

  StreamSubscription<List<Group>>? _groupsSub;
  final Map<String, StreamSubscription<List<Debt>>> _debtSubs = {};
  final Map<String, StreamSubscription<List<Payment>>> _paymentSubs = {};
  final Map<String, StreamSubscription<List<TripExpense>>> _expenseSubs = {};

  List<Group> _allGroups = const [];
  bool _groupsLoaded = false;
  String? _errorMessage;

  final Map<String, List<Debt>> _debtsByGroup = {};
  final Map<String, List<Payment>> _paymentsByGroup = {};
  final Map<String, List<TripExpense>> _expensesByGroup = {};

  final Set<String> _debtsLoaded = {};
  final Set<String> _paymentsLoaded = {};
  final Set<String> _expensesLoaded = {};

  @override
  void initState() {
    super.initState();
    _authService = widget.authService ?? AuthService();
    _groupService = widget.groupService ?? GroupService();
    _reminderService = widget.reminderService ?? ReminderService();
    _subscribeAll();
  }

  @override
  void didUpdateWidget(covariant PersonDebtDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.authService != oldWidget.authService ||
        widget.groupService != oldWidget.groupService ||
        widget.otherUserId != oldWidget.otherUserId) {
      _authService = widget.authService ?? AuthService();
      _groupService = widget.groupService ?? GroupService();
      _reminderService = widget.reminderService ?? ReminderService();
      _clearSubscriptions();
      _subscribeAll();
    }
  }

  @override
  void dispose() {
    _clearSubscriptions();
    super.dispose();
  }

  String get _effectiveUserId => _authService.currentUser?.uid ?? 'guest_user';

  void _clearSubscriptions() {
    _groupsSub?.cancel();
    _groupsSub = null;
    for (final sub in _debtSubs.values) {
      sub.cancel();
    }
    for (final sub in _paymentSubs.values) {
      sub.cancel();
    }
    for (final sub in _expenseSubs.values) {
      sub.cancel();
    }
    _debtSubs.clear();
    _paymentSubs.clear();
    _expenseSubs.clear();
    _debtsByGroup.clear();
    _paymentsByGroup.clear();
    _expensesByGroup.clear();
    _debtsLoaded.clear();
    _paymentsLoaded.clear();
    _expensesLoaded.clear();
    _groupsLoaded = false;
    _errorMessage = null;
  }

  void _subscribeAll() {
    final userId = _effectiveUserId;
    final initialGroups = _groupService.getInitialGroups(userId);
    if (initialGroups != null) {
      _allGroups = initialGroups;
      _groupsLoaded = true;
      _syncSharedGroupStreams(initialGroups);
    }

    _groupsSub = _groupService.streamGroups(userId).listen(
      (groups) {
        if (!mounted) return;
        setState(() {
          _allGroups = groups;
          _groupsLoaded = true;
          _errorMessage = null;
        });
        _syncSharedGroupStreams(groups);
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _groupsLoaded = true;
          _errorMessage = 'Could not load shared groups. Please try again.';
        });
      },
    );
  }

  void _syncSharedGroupStreams(List<Group> groups) {
    final userId = _effectiveUserId;
    final sharedGroups = groups
        .where(
          (g) =>
              g.memberIds.contains(userId) &&
              g.memberIds.contains(widget.otherUserId),
        )
        .toList();
    final activeIds = sharedGroups.map((g) => g.id).toSet();

    for (final id in _debtSubs.keys.toList()) {
      if (!activeIds.contains(id)) {
        _debtSubs.remove(id)?.cancel();
        _paymentSubs.remove(id)?.cancel();
        _expenseSubs.remove(id)?.cancel();
        _debtsByGroup.remove(id);
        _paymentsByGroup.remove(id);
        _expensesByGroup.remove(id);
        _debtsLoaded.remove(id);
        _paymentsLoaded.remove(id);
        _expensesLoaded.remove(id);
      }
    }

    for (final group in sharedGroups) {
      final id = group.id;
      if (!_debtSubs.containsKey(id)) {
        final initialDebts = _groupService.getInitialDebts(id);
        if (initialDebts != null) {
          _debtsByGroup[id] = initialDebts;
          _debtsLoaded.add(id);
        }
        _debtSubs[id] = _groupService.streamDebts(id).listen(
          (debts) {
            if (!mounted) return;
            setState(() {
              _debtsByGroup[id] = debts;
              _debtsLoaded.add(id);
            });
          },
          onError: (_) {
            if (!mounted) return;
            setState(() {
              _debtsLoaded.add(id);
              _errorMessage ??= 'Some group records could not be loaded.';
            });
          },
        );
      }

      if (!_paymentSubs.containsKey(id)) {
        final initialPayments = _groupService.getInitialPayments(id);
        if (initialPayments != null) {
          _paymentsByGroup[id] = initialPayments;
          _paymentsLoaded.add(id);
        }
        _paymentSubs[id] = _groupService.streamPayments(id).listen(
          (payments) {
            if (!mounted) return;
            setState(() {
              _paymentsByGroup[id] = payments;
              _paymentsLoaded.add(id);
            });
          },
          onError: (_) {
            if (!mounted) return;
            setState(() {
              _paymentsLoaded.add(id);
              _errorMessage ??= 'Some payment records could not be loaded.';
            });
          },
        );
      }

      if (group.kind == GroupKind.trip) {
        if (!_expenseSubs.containsKey(id)) {
          final initialExpenses = _groupService.getInitialExpenses(id);
          if (initialExpenses != null) {
            _expensesByGroup[id] = initialExpenses;
            _expensesLoaded.add(id);
          }
          _expenseSubs[id] = _groupService.streamExpenses(id).listen(
            (expenses) {
              if (!mounted) return;
              setState(() {
                _expensesByGroup[id] = expenses;
                _expensesLoaded.add(id);
              });
            },
            onError: (_) {
              if (!mounted) return;
              setState(() {
                _expensesLoaded.add(id);
                _errorMessage ??= 'Some expense records could not be loaded.';
              });
            },
          );
        }
      } else {
        _expenseSubs.remove(id)?.cancel();
        _expensesByGroup.remove(id);
        _expensesLoaded.add(id);
      }
    }
  }

  bool get _isLoading {
    if (!_groupsLoaded) return true;
    final userId = _effectiveUserId;
    final sharedGroups = _allGroups.where(
      (g) =>
          g.memberIds.contains(userId) &&
          g.memberIds.contains(widget.otherUserId),
    );
    for (final group in sharedGroups) {
      if (!_debtsLoaded.contains(group.id) ||
          !_paymentsLoaded.contains(group.id)) {
        return true;
      }
      if (group.kind == GroupKind.trip && !_expensesLoaded.contains(group.id)) {
        return true;
      }
    }
    return false;
  }

  void _openOriginalGroup(Group group) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupDetailsScreen(
          group: group,
          groupService: _groupService,
          authService: _authService,
          reminderService: _reminderService,
        ),
      ),
    );
  }

  void _retry() {
    setState(() {
      _clearSubscriptions();
      _subscribeAll();
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = calculatePersonalPersonReport(
      currentUserId: _effectiveUserId,
      otherUserId: widget.otherUserId,
      allGroups: _allGroups,
      debtsByGroup: _debtsByGroup,
      paymentsByGroup: _paymentsByGroup,
      expensesByGroup: _expensesByGroup,
    );

    final personName = report.person.sharedGroups.isNotEmpty
        ? report.person.firstName
        : widget.initialFirstName;
    final sharedCount = report.person.sharedGroupCount;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              personName,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
                letterSpacing: -0.3,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (sharedCount > 0)
              Text(
                '$sharedCount ${sharedCount == 1 ? 'shared group' : 'shared groups'}',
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
      body: () {
        if (_isLoading) {
          return const Center(
            child: CircularProgressIndicator(color: AppColors.ink),
          );
        }

        if (_errorMessage != null && report.groupBreakdowns.isEmpty) {
          return _CenteredStatusCard(
            icon: Icons.error_outline,
            iconColor: AppColors.negative,
            title: 'Could not load balances',
            subtitle: _errorMessage!,
            actionLabel: 'Retry',
            onAction: _retry,
          );
        }

        if (sharedCount == 0) {
          return const _CenteredStatusCard(
            icon: Icons.people_outline,
            iconColor: AppColors.ink,
            title: 'No shared groups',
            subtitle: 'You do not currently share any groups with this member.',
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (_errorMessage != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  border: Border.all(color: AppColors.warningBorder),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _retry,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],

            // ---------------------------------------------------------------
            // Overall balance across shared groups (separated by currency)
            // ---------------------------------------------------------------
            const Text(
              'Overall balance',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 8),
            if (!report.hasAnyOpenBalance)
              Container(
                decoration: AppColors.cardDecoration(radius: 18),
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      size: 20,
                      color: AppColors.positive,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'No open debts with $personName',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              for (int i = 0; i < report.currencyBalances.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _CurrencyBalanceCard(
                  balance: report.currencyBalances[i],
                  otherFirstName: personName,
                ),
              ],

            // ---------------------------------------------------------------
            // Group-by-group breakdown
            // ---------------------------------------------------------------
            const SizedBox(height: 20),
            const Text(
              'By group',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 8),
            if (report.groupBreakdowns.isEmpty)
              Container(
                decoration: AppColors.cardDecoration(radius: 18),
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No debts or payments recorded between you and $personName yet.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: AppColors.muted,
                  ),
                ),
              )
            else
              for (int i = 0; i < report.groupBreakdowns.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _GroupBreakdownCard(
                  breakdown: report.groupBreakdowns[i],
                  currentUserId: _effectiveUserId,
                  otherFirstName: personName,
                  onOpenGroup: () =>
                      _openOriginalGroup(report.groupBreakdowns[i].group),
                ),
              ],
          ],
        );
      }(),
    );
  }
}

class _CurrencyBalanceCard extends StatelessWidget {
  const _CurrencyBalanceCard({
    required this.balance,
    required this.otherFirstName,
  });

  final PersonalCurrencyBalance balance;
  final String otherFirstName;

  @override
  Widget build(BuildContext context) {
    final code = balance.currency;
    final youPayText = formatAmount(balance.youNeedToPay, currency: code);
    final otherPaysText =
        formatAmount(balance.otherNeedsToPayYou, currency: code);

    final String netHeadline;
    final Color netColor;
    if (balance.isZeroNet) {
      netHeadline = 'No net balance';
      netColor = AppColors.ink;
    } else if (balance.netAmount > 0) {
      netHeadline =
          'You need to pay $otherFirstName ${formatAmount(balance.netAmount, currency: code)}';
      netColor = AppColors.negative;
    } else {
      netHeadline =
          '$otherFirstName needs to pay you ${formatAmount(balance.netAmount.abs(), currency: code)}';
      netColor = AppColors.positive;
    }

    return Container(
      decoration: AppColors.cardDecoration(radius: 18),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.subtleSurface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  code,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Net balance',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            netHeadline,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: netColor,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 10),
          _DirectionRow(
            label: 'You need to pay $otherFirstName',
            amountText: youPayText,
            amountColor: balance.youNeedToPay > 0.005
                ? AppColors.negative
                : AppColors.muted,
          ),
          const SizedBox(height: 6),
          _DirectionRow(
            label: '$otherFirstName needs to pay you',
            amountText: otherPaysText,
            amountColor: balance.otherNeedsToPayYou > 0.005
                ? AppColors.positive
                : AppColors.muted,
          ),
        ],
      ),
    );
  }
}

class _DirectionRow extends StatelessWidget {
  const _DirectionRow({
    required this.label,
    required this.amountText,
    required this.amountColor,
  });

  final String label;
  final String amountText;
  final Color amountColor;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.muted,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            amountText,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: amountColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupBreakdownCard extends StatelessWidget {
  const _GroupBreakdownCard({
    required this.breakdown,
    required this.currentUserId,
    required this.otherFirstName,
    required this.onOpenGroup,
  });

  final PersonalGroupBreakdown breakdown;
  final String currentUserId;
  final String otherFirstName;
  final VoidCallback onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final code = breakdown.currency;

    return Container(
      decoration: AppColors.cardDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Group header with link to open the original group
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        breakdown.group.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.subtleSurface,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          code,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onOpenGroup,
                  tooltip: 'Open group',
                  icon: const Icon(
                    Icons.open_in_new,
                    size: 18,
                    color: AppColors.ink,
                  ),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),

          if (breakdown.items.isNotEmpty) ...[
            const Divider(height: 1, color: AppColors.divider),
            for (int i = 0; i < breakdown.items.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  indent: 14,
                  endIndent: 14,
                  color: AppColors.divider,
                ),
              _DebtBreakdownRow(
                item: breakdown.items[i],
                currentUserId: currentUserId,
                otherFirstName: otherFirstName,
                onTap: onOpenGroup,
              ),
            ],
          ],

          if (breakdown.payments.isNotEmpty) ...[
            const Divider(height: 1, color: AppColors.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Payment history',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.muted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (int i = 0; i < breakdown.payments.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _PaymentHistoryRow(
                      payment: breakdown.payments[i],
                      currency: code,
                      currentUserId: currentUserId,
                      otherFirstName: otherFirstName,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DebtBreakdownRow extends StatelessWidget {
  const _DebtBreakdownRow({
    required this.item,
    required this.currentUserId,
    required this.otherFirstName,
    required this.onTap,
  });

  final PersonalDebtItem item;
  final String currentUserId;
  final String otherFirstName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isYouDebtor = item.debtorId == currentUserId;
    final directionText = isYouDebtor
        ? 'You need to pay $otherFirstName'
        : '$otherFirstName needs to pay you';

    final Color statusBg;
    final Color statusBorder;
    final Color statusText;
    if (item.isSettled) {
      statusBg = AppColors.positiveSoft;
      statusBorder = AppColors.positiveBorder;
      statusText = AppColors.positive;
    } else if (item.isPartial) {
      statusBg = AppColors.subtleSurface;
      statusBorder = AppColors.border;
      statusText = AppColors.ink;
    } else {
      statusBg = AppColors.subtleSurface;
      statusBorder = AppColors.border;
      statusText = AppColors.muted;
    }

    final displayedAmount =
        item.isPartial ? item.remainingAmount : item.originalAmount;
    final amountText = formatAmount(
      displayedAmount,
      currency: item.currency,
    );
    final badgeText = item.isPartial
        ? 'Partial (of ${formatAmount(item.originalAmount, currency: item.currency)})'
        : item.statusLabel;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      directionText,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (item.isExpenseShare &&
                        item.title != null &&
                        item.title!.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${item.title!.trim()} · Trip expense',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (item.note != null && item.note!.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.note!.trim(),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                        maxLines: 2,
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
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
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
                      badgeText,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: statusText,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaymentHistoryRow extends StatelessWidget {
  const _PaymentHistoryRow({
    required this.payment,
    required this.currency,
    required this.currentUserId,
    required this.otherFirstName,
  });

  final Payment payment;
  final String currency;
  final String currentUserId;
  final String otherFirstName;

  @override
  Widget build(BuildContext context) {
    final isYouPayer = payment.payerId == currentUserId;
    final label = isYouPayer
        ? 'You paid $otherFirstName'
        : '$otherFirstName paid you';
    final amountText = formatAmount(payment.amount, currency: currency);

    final String statusLabel;
    final Color badgeBg;
    final Color badgeBorder;
    final Color badgeText;
    if (payment.isConfirmed) {
      statusLabel = 'Confirmed';
      badgeBg = AppColors.positiveSoft;
      badgeBorder = AppColors.positiveBorder;
      badgeText = AppColors.positive;
    } else if (payment.isPending) {
      statusLabel = 'Pending';
      badgeBg = AppColors.warningSoft;
      badgeBorder = AppColors.warningBorder;
      badgeText = AppColors.warning;
    } else {
      statusLabel = 'Cancelled';
      badgeBg = AppColors.subtleSurface;
      badgeBorder = AppColors.border;
      badgeText = AppColors.muted;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.ink,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (payment.note != null && payment.note!.trim().isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  payment.note!.trim(),
                  style: const TextStyle(
                    fontSize: 11.5,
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
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
              decoration: BoxDecoration(
                color: badgeBg,
                border: Border.all(color: badgeBorder),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                statusLabel,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: badgeText,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CenteredStatusCard extends StatelessWidget {
  const _CenteredStatusCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: AppColors.cardDecoration(radius: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: iconColor),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
