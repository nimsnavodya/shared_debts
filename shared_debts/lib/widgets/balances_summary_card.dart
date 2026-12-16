import 'dart:async';

import 'package:flutter/material.dart';

import '../models/debt.dart';
import '../models/group.dart';
import '../models/payment.dart';
import '../models/trip_expense.dart';
import '../services/group_service.dart';
import '../theme/app_theme.dart';
import '../utils/currencies.dart';
import '../utils/formatters.dart';

/// Per-currency "You owe" and "Owed to you" totals for the signed-in user.
class CurrencyBalanceSummary {
  const CurrencyBalanceSummary({
    required this.currency,
    required this.youOwe,
    required this.owedToYou,
  });

  final String currency;
  final double youOwe;
  final double owedToYou;

  bool get hasOpenBalance => youOwe > 0.005 || owedToYou > 0.005;

  /// Scale ceiling for this currency's two comparison bars (never compared
  /// against other currencies).
  double get maxAmount => youOwe > owedToYou ? youOwe : owedToYou;

  double get oweBarFraction =>
      (maxAmount > 0.005 && youOwe > 0.005)
          ? (youOwe / maxAmount).clamp(0.0, 1.0)
          : 0.0;

  double get owedBarFraction =>
      (maxAmount > 0.005 && owedToYou > 0.005)
          ? (owedToYou / maxAmount).clamp(0.0, 1.0)
          : 0.0;
}

/// Calculates per-currency totals for [userId] across [groups] by reusing
/// [Debt.calculateBalances] for each group.
///
/// - Uses each group's current net balance for [userId], so individual debts,
///   trip expenses, and confirmed payments inside a group are never
///   double-counted.
/// - Combines amounts only across groups that share the same currency (no
///   currency conversion).
/// - Keeps "You owe" (negative group net balances) and "Owed to you" (positive
///   group net balances) as separate totals without offsetting them across
///   groups.
List<CurrencyBalanceSummary> calculateCurrencyBalanceSummaries({
  required String userId,
  required List<Group> groups,
  required Map<String, List<Debt>> debtsByGroup,
  required Map<String, List<Payment>> paymentsByGroup,
  required Map<String, List<TripExpense>> expensesByGroup,
}) {
  final cleanUserId = userId.trim();
  if (groups.isEmpty || cleanUserId.isEmpty) {
    return const [];
  }

  final Map<String, double> youOweByCurrency = {};
  final Map<String, double> owedToYouByCurrency = {};

  for (final group in groups) {
    final currency = group.effectiveCurrency;
    youOweByCurrency.putIfAbsent(currency, () => 0.0);
    owedToYouByCurrency.putIfAbsent(currency, () => 0.0);

    final balances = Debt.calculateBalances(
      group.memberIds,
      debtsByGroup[group.id] ?? const [],
      payments: paymentsByGroup[group.id] ?? const [],
      expenses: group.kind == GroupKind.trip
          ? (expensesByGroup[group.id] ?? const [])
          : const [],
    );

    final net = balances[cleanUserId] ?? 0.0;
    if (net < -0.005) {
      youOweByCurrency[currency] = youOweByCurrency[currency]! + (-net);
    } else if (net > 0.005) {
      owedToYouByCurrency[currency] = owedToYouByCurrency[currency]! + net;
    }
  }

  final currencies = youOweByCurrency.keys.toList()
    ..sort((a, b) {
      final ai = supportedCurrencies.indexWhere((c) => c.code == a);
      final bi = supportedCurrencies.indexWhere((c) => c.code == b);
      if (ai != -1 && bi != -1) return ai.compareTo(bi);
      if (ai != -1) return -1;
      if (bi != -1) return 1;
      return a.compareTo(b);
    });

  double cleanRound(double value) {
    if (value.abs() < 0.005) return 0.0;
    return double.parse(value.toStringAsFixed(2));
  }

  return [
    for (final code in currencies)
      CurrencyBalanceSummary(
        currency: code,
        youOwe: cleanRound(youOweByCurrency[code] ?? 0.0),
        owedToYou: cleanRound(owedToYouByCurrency[code] ?? 0.0),
      ),
  ];
}

/// Compact "Your balances" summary card displayed above "Your groups" on the
/// Groups home screen. Subscribes live to each group's debts, payments, and
/// (for Trip groups) expenses so totals update automatically.
class BalancesSummarySection extends StatefulWidget {
  const BalancesSummarySection({
    super.key,
    required this.userId,
    required this.groups,
    required this.groupService,
  });

  final String userId;
  final List<Group> groups;
  final GroupService groupService;

  @override
  State<BalancesSummarySection> createState() => _BalancesSummarySectionState();
}

class _BalancesSummarySectionState extends State<BalancesSummarySection> {
  final Map<String, List<Debt>> _debtsByGroup = {};
  final Map<String, List<Payment>> _paymentsByGroup = {};
  final Map<String, List<TripExpense>> _expensesByGroup = {};

  final Set<String> _debtsLoaded = {};
  final Set<String> _paymentsLoaded = {};
  final Set<String> _expensesLoaded = {};

  final Map<String, StreamSubscription<List<Debt>>> _debtSubs = {};
  final Map<String, StreamSubscription<List<Payment>>> _paymentSubs = {};
  final Map<String, StreamSubscription<List<TripExpense>>> _expenseSubs = {};

  @override
  void initState() {
    super.initState();
    _syncSubscriptions();
  }

  @override
  void didUpdateWidget(covariant BalancesSummarySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupService != widget.groupService ||
        oldWidget.userId != widget.userId) {
      _clearAllSubscriptions();
    }
    _syncSubscriptions();
  }

  @override
  void dispose() {
    _clearAllSubscriptions();
    super.dispose();
  }

  void _clearAllSubscriptions() {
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
  }

  void _syncSubscriptions() {
    final activeIds = widget.groups.map((g) => g.id).toSet();

    // Cancel subscriptions for groups no longer present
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

    // Subscribe to newly added groups (and trip expense streams where needed)
    for (final group in widget.groups) {
      final id = group.id;

      if (!_debtSubs.containsKey(id)) {
        final initialDebts = widget.groupService.getInitialDebts(id);
        if (initialDebts != null) {
          _debtsByGroup[id] = initialDebts;
          _debtsLoaded.add(id);
        }
        _debtSubs[id] = widget.groupService.streamDebts(id).listen(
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
            });
          },
        );
      }

      if (!_paymentSubs.containsKey(id)) {
        final initialPayments = widget.groupService.getInitialPayments(id);
        if (initialPayments != null) {
          _paymentsByGroup[id] = initialPayments;
          _paymentsLoaded.add(id);
        }
        _paymentSubs[id] = widget.groupService.streamPayments(id).listen(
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
            });
          },
        );
      }

      if (group.kind == GroupKind.trip) {
        if (!_expenseSubs.containsKey(id)) {
          final initialExpenses = widget.groupService.getInitialExpenses(id);
          if (initialExpenses != null) {
            _expensesByGroup[id] = initialExpenses;
            _expensesLoaded.add(id);
          }
          _expenseSubs[id] = widget.groupService.streamExpenses(id).listen(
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

  bool get _isLoadingInitial {
    if (widget.groups.isEmpty) return false;
    for (final group in widget.groups) {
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

  @override
  Widget build(BuildContext context) {
    final summaries = calculateCurrencyBalanceSummaries(
      userId: widget.userId,
      groups: widget.groups,
      debtsByGroup: _debtsByGroup,
      paymentsByGroup: _paymentsByGroup,
      expensesByGroup: _expensesByGroup,
    );
    final hasAnyOpenBalance = summaries.any((s) => s.hasOpenBalance);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your balances',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          decoration: AppColors.cardDecoration(radius: 18),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: () {
            if (_isLoadingInitial) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.ink,
                      ),
                    ),
                    SizedBox(width: 10),
                    Text(
                      'Loading balances...',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              );
            }

            if (!hasAnyOpenBalance) {
              return const Text(
                'No open balances yet.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < summaries.length; i++) ...[
                  if (i > 0)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: AppColors.divider),
                    ),
                  _CurrencyBalanceRow(summary: summaries[i]),
                ],
              ],
            );
          }(),
        ),
      ],
    );
  }
}

class _CurrencyBalanceRow extends StatelessWidget {
  const _CurrencyBalanceRow({required this.summary});

  final CurrencyBalanceSummary summary;

  @override
  Widget build(BuildContext context) {
    final youOweAmount = formatAmount(summary.youOwe, currency: summary.currency);
    final owedAmount =
        formatAmount(summary.owedToYou, currency: summary.currency);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.subtleSurface,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            summary.currency,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
              letterSpacing: 0.2,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _BalanceMetricLine(
          label: 'You need to pay',
          amountText: youOweAmount,
          amountColor:
              summary.youOwe > 0.005 ? AppColors.negative : AppColors.muted,
          barFraction: summary.oweBarFraction,
          barColor: AppColors.ink,
        ),
        const SizedBox(height: 7),
        _BalanceMetricLine(
          label: 'You will receive',
          amountText: owedAmount,
          amountColor:
              summary.owedToYou > 0.005 ? AppColors.positive : AppColors.muted,
          barFraction: summary.owedBarFraction,
          barColor: const Color(0xFF71717A),
        ),
      ],
    );
  }
}

class _BalanceMetricLine extends StatelessWidget {
  const _BalanceMetricLine({
    required this.label,
    required this.amountText,
    required this.amountColor,
    required this.barFraction,
    required this.barColor,
  });

  final String label;
  final String amountText;
  final Color amountColor;
  final double barFraction;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                amountText,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: amountColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: double.infinity,
              height: 6,
              color: AppColors.subtleSurface,
              alignment: Alignment.centerLeft,
              child: barFraction > 0
                  ? FractionallySizedBox(
                      widthFactor: barFraction,
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
