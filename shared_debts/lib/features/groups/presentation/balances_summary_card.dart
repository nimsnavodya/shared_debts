import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/currencies.dart';
import '../../../core/utils/money_utils.dart';
import '../../../shared/utils/formatters.dart';
import '../../debts/models/debt.dart';
import '../../expenses/models/trip_expense.dart';
import '../../payments/models/payment.dart';
import '../data/group_service.dart';
import '../models/group.dart';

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

  double get totalAmount => youOwe + owedToYou;

  double get paySliceFraction =>
      (totalAmount > 0.005 && youOwe > 0.005)
          ? (youOwe / totalAmount).clamp(0.0, 1.0)
          : 0.0;

  double get receiveSliceFraction =>
      (totalAmount > 0.005 && owedToYou > 0.005)
          ? (owedToYou / totalAmount).clamp(0.0, 1.0)
          : 0.0;
}

/// Filters [summaries] to currencies with non-zero balance data and places
/// [preferredCurrency] first when it has balance data.
List<CurrencyBalanceSummary> orderBalanceSummariesForDisplay(
  List<CurrencyBalanceSummary> summaries, {
  required String preferredCurrency,
}) {
  final active = summaries.where((s) => s.hasOpenBalance).toList();
  if (active.length <= 1) return active;

  final normalizedPreferred =
      normalizeCurrencyCode(preferredCurrency) ?? defaultCurrency;
  final preferredIndex =
      active.indexWhere((s) => s.currency == normalizedPreferred);
  if (preferredIndex <= 0) return active;

  final preferred = active.removeAt(preferredIndex);
  return [preferred, ...active];
}

/// Draws a two-part pie chart comparing "You need to pay" and
/// "You will receive" for a single currency without converting currencies.
class BalancePieChartPainter extends CustomPainter {
  const BalancePieChartPainter({
    required this.payFraction,
    required this.receiveFraction,
    this.payColor = AppColors.ink,
    this.receiveColor = AppColors.hint,
    this.dividerColor = AppColors.surface,
  });

  final double payFraction;
  final double receiveFraction;
  final Color payColor;
  final Color receiveColor;
  final Color dividerColor;

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = math.min(size.width, size.height);
    if (diameter <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final radius = diameter / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final hasPay = payFraction > 0.0001;
    final hasReceive = receiveFraction > 0.0001;

    if (!hasPay && !hasReceive) return;

    if (hasPay && !hasReceive) {
      canvas.drawCircle(center, radius, Paint()..color = payColor);
      return;
    }

    if (!hasPay && hasReceive) {
      canvas.drawCircle(center, radius, Paint()..color = receiveColor);
      return;
    }

    const startAngle = -math.pi / 2;
    final paySweep = 2 * math.pi * payFraction.clamp(0.0, 1.0);
    final receiveSweep = 2 * math.pi - paySweep;
    final splitAngle = startAngle + paySweep;

    canvas.drawArc(
      rect,
      startAngle,
      paySweep,
      true,
      Paint()..color = payColor,
    );
    canvas.drawArc(
      rect,
      splitAngle,
      receiveSweep,
      true,
      Paint()..color = receiveColor,
    );

    final dividerPaint = Paint()
      ..color = dividerColor
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt;

    canvas.drawLine(
      center,
      Offset(
        center.dx + radius * math.cos(startAngle),
        center.dy + radius * math.sin(startAngle),
      ),
      dividerPaint,
    );
    canvas.drawLine(
      center,
      Offset(
        center.dx + radius * math.cos(splitAngle),
        center.dy + radius * math.sin(splitAngle),
      ),
      dividerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant BalancePieChartPainter oldDelegate) {
    return oldDelegate.payFraction != payFraction ||
        oldDelegate.receiveFraction != receiveFraction ||
        oldDelegate.payColor != payColor ||
        oldDelegate.receiveColor != receiveColor ||
        oldDelegate.dividerColor != dividerColor;
  }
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

  return [
    for (final code in currencies)
      CurrencyBalanceSummary(
        currency: code,
        youOwe: roundCurrencyAmount(youOweByCurrency[code] ?? 0.0),
        owedToYou: roundCurrencyAmount(owedToYouByCurrency[code] ?? 0.0),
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
    this.preferredCurrency,
  });

  final String userId;
  final List<Group> groups;
  final GroupService groupService;
  final String? preferredCurrency;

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

  StreamSubscription<String>? _defaultCurrencySub;
  String? _defaultCurrencyValue;
  PageController? _pageControllerInstance;
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);
  List<CurrencyBalanceSummary> _cachedCharts = const [];
  bool _chartsDirty = true;
  bool _wasLoadingInitial = true;

  String get _defaultCurrency =>
      normalizeCurrencyCode(widget.preferredCurrency) ??
      _defaultCurrencyValue ??
      defaultCurrency;
  int get _currentPage => _currentPageNotifier.value;

  PageController get _pageController =>
      _pageControllerInstance ??= PageController();

  @override
  void initState() {
    super.initState();
    _pageControllerInstance = PageController();
    _subscribeDefaultCurrency();
    _syncSubscriptions();
    _wasLoadingInitial = _isLoadingInitial;
  }

  @override
  void reassemble() {
    super.reassemble();
    _pageControllerInstance ??= PageController();
    if (widget.preferredCurrency == null && _defaultCurrencySub == null) {
      _subscribeDefaultCurrency();
    }
  }

  @override
  void didUpdateWidget(covariant BalancesSummarySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final serviceOrUserChanged =
        oldWidget.groupService != widget.groupService ||
            oldWidget.userId != widget.userId;
    final preferredChanged =
        oldWidget.preferredCurrency != widget.preferredCurrency;
    final groupsChanged = !identical(oldWidget.groups, widget.groups);

    if (serviceOrUserChanged) {
      _defaultCurrencySub?.cancel();
      _defaultCurrencySub = null;
      _currentPageNotifier.value = 0;
      if (_pageControllerInstance?.hasClients == true) {
        _pageControllerInstance!.jumpToPage(0);
      }
      _subscribeDefaultCurrency();
      _clearAllSubscriptions();
      _chartsDirty = true;
    } else if (preferredChanged) {
      if (widget.preferredCurrency != null) {
        _defaultCurrencySub?.cancel();
        _defaultCurrencySub = null;
      } else if (_defaultCurrencySub == null) {
        _subscribeDefaultCurrency();
      }
      _currentPageNotifier.value = 0;
      if (_pageControllerInstance?.hasClients == true) {
        _pageControllerInstance!.jumpToPage(0);
      }
      _chartsDirty = true;
    } else if (groupsChanged) {
      _chartsDirty = true;
    }

    _syncSubscriptions();
    _wasLoadingInitial = _isLoadingInitial;
  }

  @override
  void dispose() {
    _defaultCurrencySub?.cancel();
    _pageControllerInstance?.dispose();
    _currentPageNotifier.dispose();
    _clearAllSubscriptions();
    super.dispose();
  }

  void _subscribeDefaultCurrency() {
    if (widget.preferredCurrency != null) {
      _defaultCurrencyValue = normalizeCurrencyCode(widget.preferredCurrency);
      return;
    }
    _defaultCurrencyValue = widget.groupService.getInitialDefaultCurrency(
      widget.userId,
    );
    _defaultCurrencySub =
        widget.groupService.streamDefaultCurrency(widget.userId).listen(
      (currency) {
        if (!mounted) return;
        final normalized =
            normalizeCurrencyCode(currency) ?? defaultCurrency;
        if (normalized == _defaultCurrency) return;
        setState(() {
          _defaultCurrencyValue = normalized;
          _chartsDirty = true;
          _currentPageNotifier.value = 0;
        });
        if (_pageControllerInstance?.hasClients == true) {
          _pageControllerInstance!.jumpToPage(0);
        }
      },
      onError: (_) {},
    );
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

  void _onGroupStreamUpdate() {
    _chartsDirty = true;
    final loadingNow = _isLoadingInitial;
    if (!loadingNow || loadingNow != _wasLoadingInitial) {
      _wasLoadingInitial = loadingNow;
      setState(() {});
    }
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
        _chartsDirty = true;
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
          _chartsDirty = true;
        }
        _debtSubs[id] = widget.groupService.streamDebts(id).listen(
          (debts) {
            if (!mounted) return;
            _debtsByGroup[id] = debts;
            _debtsLoaded.add(id);
            _onGroupStreamUpdate();
          },
          onError: (_) {
            if (!mounted) return;
            _debtsLoaded.add(id);
            _onGroupStreamUpdate();
          },
        );
      }

      if (!_paymentSubs.containsKey(id)) {
        final initialPayments = widget.groupService.getInitialPayments(id);
        if (initialPayments != null) {
          _paymentsByGroup[id] = initialPayments;
          _paymentsLoaded.add(id);
          _chartsDirty = true;
        }
        _paymentSubs[id] = widget.groupService.streamPayments(id).listen(
          (payments) {
            if (!mounted) return;
            _paymentsByGroup[id] = payments;
            _paymentsLoaded.add(id);
            _onGroupStreamUpdate();
          },
          onError: (_) {
            if (!mounted) return;
            _paymentsLoaded.add(id);
            _onGroupStreamUpdate();
          },
        );
      }

      if (group.kind == GroupKind.trip) {
        if (!_expenseSubs.containsKey(id)) {
          final initialExpenses = widget.groupService.getInitialExpenses(id);
          if (initialExpenses != null) {
            _expensesByGroup[id] = initialExpenses;
            _expensesLoaded.add(id);
            _chartsDirty = true;
          }
          _expenseSubs[id] = widget.groupService.streamExpenses(id).listen(
            (expenses) {
              if (!mounted) return;
              _expensesByGroup[id] = expenses;
              _expensesLoaded.add(id);
              _onGroupStreamUpdate();
            },
            onError: (_) {
              if (!mounted) return;
              _expensesLoaded.add(id);
              _onGroupStreamUpdate();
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

  List<CurrencyBalanceSummary> _getCharts() {
    if (_chartsDirty && !_isLoadingInitial) {
      final summaries = calculateCurrencyBalanceSummaries(
        userId: widget.userId,
        groups: widget.groups,
        debtsByGroup: _debtsByGroup,
        paymentsByGroup: _paymentsByGroup,
        expensesByGroup: _expensesByGroup,
      );
      _cachedCharts = orderBalanceSummariesForDisplay(
        summaries,
        preferredCurrency: _defaultCurrency,
      );
      _chartsDirty = false;
    }
    return _cachedCharts;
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
    if (widget.preferredCurrency == null && _defaultCurrencySub == null) {
      _subscribeDefaultCurrency();
    }
    final isLoadingInitial = _isLoadingInitial;
    final charts = isLoadingInitial ? const <CurrencyBalanceSummary>[] : _getCharts();
    final activeIndex =
        charts.isEmpty ? 0 : _currentPage.clamp(0, charts.length - 1);

    if (charts.isNotEmpty &&
        (activeIndex != _currentPage ||
            (_pageController.hasClients &&
                (_pageController.page?.round() ?? 0) >= charts.length))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (activeIndex != _currentPage) {
          _currentPageNotifier.value = activeIndex;
        }
        if (_pageController.hasClients &&
            (_pageController.page?.round() ?? 0) != activeIndex) {
          _pageController.jumpToPage(activeIndex);
        }
      });
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
    final pageHeight = 144.0 * textScale;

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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: () {
            if (isLoadingInitial) {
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

            if (charts.isEmpty) {
              return const Text(
                'No balances yet.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppColors.muted,
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: pageHeight,
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: charts.length,
                    onPageChanged: (index) {
                      if (_currentPageNotifier.value != index) {
                        _currentPageNotifier.value = index;
                      }
                    },
                    itemBuilder: (context, index) => _CurrencyPieChartPage(
                      summary: charts[index],
                      pageIndex: index,
                      totalPages: charts.length,
                    ),
                  ),
                ),
                if (charts.length > 1) ...[
                  const SizedBox(height: 10),
                  ValueListenableBuilder<int>(
                    valueListenable: _currentPageNotifier,
                    builder: (context, currentPage, _) {
                      final selectedIndex = currentPage.clamp(0, charts.length - 1);
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (int i = 0; i < charts.length; i++)
                            Semantics(
                              button: true,
                              selected: i == selectedIndex,
                              label:
                                  'Show ${charts[i].currency} balance chart, ${i + 1} of ${charts.length}',
                              excludeSemantics: true,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  if (_pageController.hasClients) {
                                    _pageController.animateToPage(
                                      i,
                                      duration: const Duration(milliseconds: 220),
                                      curve: Curves.easeOutCubic,
                                    );
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4,
                                  ),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOutCubic,
                                    width: i == selectedIndex ? 18 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: i == selectedIndex
                                          ? AppColors.ink
                                          : AppColors.border,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            );
          }(),
        ),
      ],
    );
  }
}

class _CurrencyPieChartPage extends StatelessWidget {
  const _CurrencyPieChartPage({
    required this.summary,
    required this.pageIndex,
    required this.totalPages,
  });

  final CurrencyBalanceSummary summary;
  final int pageIndex;
  final int totalPages;

  @override
  Widget build(BuildContext context) {
    final youPayAmount = formatAmount(summary.youOwe, currency: summary.currency);
    final receiveAmount =
        formatAmount(summary.owedToYou, currency: summary.currency);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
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
            const Spacer(),
            if (totalPages > 1)
              Text(
                '${pageIndex + 1} of $totalPages',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.muted,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Semantics(
              container: true,
              image: true,
              excludeSemantics: true,
              label:
                  '${summary.currency} balance chart: You need to pay $youPayAmount, You will receive $receiveAmount',
              child: RepaintBoundary(
                child: SizedBox(
                  width: 88,
                  height: 88,
                  child: CustomPaint(
                    painter: BalancePieChartPainter(
                      payFraction: summary.paySliceFraction,
                      receiveFraction: summary.receiveSliceFraction,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PieLegendItem(
                    label: 'You need to pay',
                    amountText: youPayAmount,
                    dotColor: summary.youOwe > 0.005
                        ? AppColors.ink
                        : AppColors.border,
                    amountColor: summary.youOwe > 0.005
                        ? AppColors.ink
                        : AppColors.muted,
                  ),
                  const SizedBox(height: 10),
                  _PieLegendItem(
                    label: 'You will receive',
                    amountText: receiveAmount,
                    dotColor: summary.owedToYou > 0.005
                        ? AppColors.hint
                        : AppColors.border,
                    amountColor: summary.owedToYou > 0.005
                        ? AppColors.ink
                        : AppColors.muted,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PieLegendItem extends StatelessWidget {
  const _PieLegendItem({
    required this.label,
    required this.amountText,
    required this.dotColor,
    required this.amountColor,
  });

  final String label;
  final String amountText;
  final Color dotColor;
  final Color amountColor;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 14),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                amountText,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: amountColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
