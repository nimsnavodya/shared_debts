import '../models/debt.dart';
import '../models/group.dart';
import '../models/payment.dart';
import '../models/trip_expense.dart';
import 'currencies.dart';
import 'formatters.dart';

/// A distinct person (matched strictly by Firebase UID) who shares at least one
/// group with the signed-in user.
class SharedPersonSummary {
  const SharedPersonSummary({
    required this.memberId,
    required this.firstName,
    required this.sharedGroups,
  });

  final String memberId;
  final String firstName;
  final List<Group> sharedGroups;

  int get sharedGroupCount => sharedGroups.length;
}

/// Read-only per-currency summary between the signed-in user and another member
/// across all shared groups using [currency].
class PersonalCurrencyBalance {
  const PersonalCurrencyBalance({
    required this.currency,
    required this.youNeedToPay,
    required this.otherNeedsToPayYou,
  });

  final String currency;

  /// Sum of remaining unpaid amounts the signed-in user needs to pay the other
  /// person across shared groups in [currency].
  final double youNeedToPay;

  /// Sum of remaining unpaid amounts the other person needs to pay the
  /// signed-in user across shared groups in [currency].
  final double otherNeedsToPayYou;

  /// Positive means the signed-in user needs to pay the other person;
  /// negative means the other person needs to pay the signed-in user;
  /// zero means no net balance.
  double get netAmount {
    final diff = youNeedToPay - otherNeedsToPayYou;
    if (diff.abs() < 0.005) return 0.0;
    return double.parse(diff.toStringAsFixed(2));
  }

  bool get hasOpenDebts => youNeedToPay > 0.005 || otherNeedsToPayYou > 0.005;

  /// True when open unpaid debts exist in both directions in the same currency,
  /// so the net balance offsets opposite debts across groups.
  bool get hasOppositeDebts =>
      youNeedToPay > 0.005 && otherNeedsToPayYou > 0.005;

  bool get isZeroNet => netAmount.abs() < 0.005;
}

/// An individual original debt (or trip expense share) between the signed-in
/// user and the other person inside a specific shared group.
class PersonalDebtItem {
  const PersonalDebtItem({
    required this.id,
    required this.groupId,
    required this.currency,
    required this.debtorId,
    required this.creditorId,
    required this.originalAmount,
    required this.remainingAmount,
    required this.statusLabel,
    required this.isSettled,
    required this.isPartial,
    this.offsetAmount = 0.0,
    this.isSettledByOffset = false,
    this.isExpenseShare = false,
    this.title,
    this.note,
    this.createdAt,
  });

  final String id;
  final String groupId;
  final String currency;
  final String debtorId;
  final String creditorId;
  final double originalAmount;
  final double remainingAmount;
  final String statusLabel;
  final bool isSettled;
  final bool isPartial;
  final double offsetAmount;
  final bool isSettledByOffset;
  final bool isExpenseShare;
  final String? title;
  final String? note;
  final DateTime? createdAt;
}

/// Per-group breakdown of debts/expense shares and payment history between the
/// signed-in user and the other person.
class PersonalGroupBreakdown {
  const PersonalGroupBreakdown({
    required this.group,
    required this.currency,
    required this.items,
    required this.payments,
    required this.youNeedToPay,
    required this.otherNeedsToPayYou,
  });

  final Group group;
  final String currency;
  final List<PersonalDebtItem> items;
  final List<Payment> payments;
  final double youNeedToPay;
  final double otherNeedsToPayYou;

  /// Positive means the signed-in user needs to pay the other person in this
  /// group; negative means the other person needs to pay the signed-in user;
  /// zero means no net balance.
  double get netAmount {
    final diff = youNeedToPay - otherNeedsToPayYou;
    if (diff.abs() < 0.005) return 0.0;
    return double.parse(diff.toStringAsFixed(2));
  }

  bool get isZeroNet => netAmount.abs() < 0.005;

  bool get hasAnyRecords => items.isNotEmpty || payments.isNotEmpty;
}

/// Complete read-only report for the signed-in user and one other person across
/// all groups they share.
class PersonalPersonReport {
  const PersonalPersonReport({
    required this.person,
    required this.currencyBalances,
    required this.groupBreakdowns,
  });

  final SharedPersonSummary person;
  final List<PersonalCurrencyBalance> currencyBalances;
  final List<PersonalGroupBreakdown> groupBreakdowns;

  bool get hasAnyOppositeOffsetting =>
      currencyBalances.any((b) => b.hasOppositeDebts);

  bool get hasAnyOpenBalance =>
      currencyBalances.any((b) => b.hasOpenDebts);
}

double _cleanRound(double value) {
  if (value.abs() < 0.005) return 0.0;
  return double.parse(value.toStringAsFixed(2));
}

String _resolveSharedPersonFirstName(String memberId, List<Group> groups) {
  for (final group in groups) {
    final name = extractFirstName(
      group.memberNames[memberId],
      userId: memberId,
    );
    if (name != null) return name;
  }
  return 'Member';
}

/// Lists every distinct other member (matched by member ID, never by name) who
/// shares at least one group with [currentUserId].
///
/// The signed-in user is never included in the returned list.
List<SharedPersonSummary> buildSharedPeopleList({
  required String currentUserId,
  required List<Group> groups,
}) {
  final cleanCurrentId = currentUserId.trim();
  if (cleanCurrentId.isEmpty) return const [];

  final groupsByMemberId = <String, List<Group>>{};
  for (final group in groups) {
    if (!group.memberIds.contains(cleanCurrentId)) continue;
    final seenInGroup = <String>{};
    for (final rawId in group.memberIds) {
      final memberId = rawId.trim();
      if (memberId.isEmpty || memberId == cleanCurrentId) continue;
      if (!seenInGroup.add(memberId)) continue;
      groupsByMemberId.putIfAbsent(memberId, () => []).add(group);
    }
  }

  final people = <SharedPersonSummary>[];
  groupsByMemberId.forEach((memberId, sharedGroups) {
    people.add(
      SharedPersonSummary(
        memberId: memberId,
        firstName: _resolveSharedPersonFirstName(memberId, sharedGroups),
        sharedGroups: List.unmodifiable(sharedGroups),
      ),
    );
  });

  people.sort((a, b) {
    final nameCmp = a.firstName.toLowerCase().compareTo(
          b.firstName.toLowerCase(),
        );
    if (nameCmp != 0) return nameCmp;
    return a.memberId.compareTo(b.memberId);
  });

  return people;
}

/// Builds a read-only personal debts report between [currentUserId] and
/// [otherUserId] across all groups that both belong to.
///
/// Reuses [Debt.calculateBalances] and [Debt.calculateRemainingDebtAmounts] so:
/// - Settled debts and completed payments are never counted twice.
/// - Partially paid debts contribute only their remaining unpaid amount.
/// - Totals are separated strictly by each group's currency.
/// - No debt, payment, or group records are created or modified.
PersonalPersonReport calculatePersonalPersonReport({
  required String currentUserId,
  required String otherUserId,
  required List<Group> allGroups,
  required Map<String, List<Debt>> debtsByGroup,
  required Map<String, List<Payment>> paymentsByGroup,
  required Map<String, List<TripExpense>> expensesByGroup,
}) {
  final cleanCurrent = currentUserId.trim();
  final cleanOther = otherUserId.trim();

  final sharedGroups = allGroups
      .where(
        (g) =>
            g.memberIds.contains(cleanCurrent) &&
            g.memberIds.contains(cleanOther),
      )
      .toList();

  final person = SharedPersonSummary(
    memberId: cleanOther,
    firstName: _resolveSharedPersonFirstName(cleanOther, sharedGroups),
    sharedGroups: List.unmodifiable(sharedGroups),
  );

  final youPayByCurrency = <String, double>{};
  final otherPaysByCurrency = <String, double>{};
  final breakdowns = <PersonalGroupBreakdown>[];

  for (final group in sharedGroups) {
    final currency = group.effectiveCurrency;
    final debts = debtsByGroup[group.id] ?? const <Debt>[];
    final payments = paymentsByGroup[group.id] ?? const <Payment>[];
    final expenses = group.kind == GroupKind.trip
        ? (expensesByGroup[group.id] ?? const <TripExpense>[])
        : const <TripExpense>[];

    final balances = Debt.calculateBalances(
      group.memberIds,
      debts,
      payments: payments,
      expenses: expenses,
    );
    final allSettled = balances.values.every((b) => b.abs() < 0.005);
    final remainingByDebtId = Debt.calculateRemainingDebtAmounts(
      debts,
      payments,
    );

    // Track confirmed payment pool already allocated to direct debts so any
    // remaining confirmed payments can be allocated to trip expense shares
    // without ever double-counting a payment.
    final confirmedPoolByPair = <String, double>{};
    for (final payment in payments) {
      if (!payment.isConfirmed) continue;
      final key = '${payment.payerId}->${payment.recipientId}';
      confirmedPoolByPair[key] =
          (confirmedPoolByPair[key] ?? 0.0) + payment.amount;
    }
    for (final debt in debts) {
      if (!debt.isOpen && !debt.isSettledByOffset) continue;
      final openAmt = debt.effectiveOpenAmount;
      if (openAmt <= 0.005) continue;
      final remaining = remainingByDebtId[debt.id] ?? openAmt;
      final consumed = openAmt - remaining;
      if (consumed > 0.005) {
        final key = '${debt.debtorId}->${debt.creditorId}';
        final current = confirmedPoolByPair[key] ?? 0.0;
        confirmedPoolByPair[key] =
            (current - consumed) > 0.005 ? (current - consumed) : 0.0;
      }
    }

    final items = <PersonalDebtItem>[];
    double groupYouPay = 0.0;
    double groupOtherPays = 0.0;

    // 1. Direct debts between currentUser and otherUser
    for (final debt in debts) {
      final isBetweenPair =
          (debt.debtorId == cleanCurrent && debt.creditorId == cleanOther) ||
              (debt.debtorId == cleanOther && debt.creditorId == cleanCurrent);
      if (!isBetweenPair) continue;

      final double rawRemaining = debt.isOpen
          ? (remainingByDebtId[debt.id] ?? debt.effectiveOpenAmount)
          : 0.0;
      final bool isSettled = !debt.isOpen || allSettled || rawRemaining <= 0.005;
      final double effectiveRemaining = isSettled ? 0.0 : _cleanRound(rawRemaining);
      final bool isPartial =
          !isSettled && effectiveRemaining < debt.amount - 0.005;

      final String statusLabel;
      if (debt.isSettledByOffset) {
        statusLabel = 'Settled by debt offset';
      } else if (isSettled) {
        statusLabel = 'Settled';
      } else if (isPartial) {
        statusLabel =
            'Partial (${formatAmount(effectiveRemaining, currency: currency)} left)';
      } else {
        statusLabel = 'Open';
      }

      if (effectiveRemaining > 0.005) {
        if (debt.debtorId == cleanCurrent) {
          groupYouPay += effectiveRemaining;
        } else {
          groupOtherPays += effectiveRemaining;
        }
      }

      items.add(
        PersonalDebtItem(
          id: debt.id,
          groupId: group.id,
          currency: currency,
          debtorId: debt.debtorId,
          creditorId: debt.creditorId,
          originalAmount: debt.amount,
          remainingAmount: effectiveRemaining,
          statusLabel: statusLabel,
          isSettled: isSettled,
          isPartial: isPartial,
          offsetAmount: debt.offsetAmount,
          isSettledByOffset: debt.isSettledByOffset,
          note: debt.note,
          createdAt: debt.createdAt,
        ),
      );
    }

    // 2. Trip expense shares directly between currentUser and otherUser
    if (expenses.isNotEmpty) {
      // Allocate any leftover confirmed payments oldest-first
      final sortedExpenses = List<TripExpense>.from(expenses)
        ..sort((a, b) {
          final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return aTime.compareTo(bTime);
        });

      final expenseItems = <PersonalDebtItem>[];
      for (final expense in sortedExpenses) {
        final String? debtorId;
        final String? creditorId;
        if (expense.paidById == cleanCurrent &&
            (expense.shares[cleanOther] ?? 0.0) > 0.005) {
          debtorId = cleanOther;
          creditorId = cleanCurrent;
        } else if (expense.paidById == cleanOther &&
            (expense.shares[cleanCurrent] ?? 0.0) > 0.005) {
          debtorId = cleanCurrent;
          creditorId = cleanOther;
        } else {
          debtorId = null;
          creditorId = null;
        }
        if (debtorId == null || creditorId == null) continue;

        final shareAmount = _cleanRound(expense.shares[debtorId] ?? 0.0);
        if (shareAmount <= 0.005) continue;

        double remaining = shareAmount;
        if (allSettled) {
          remaining = 0.0;
        } else {
          final key = '$debtorId->$creditorId';
          final available = confirmedPoolByPair[key] ?? 0.0;
          if (available >= shareAmount - 0.005) {
            remaining = 0.0;
            confirmedPoolByPair[key] = available - shareAmount;
          } else if (available > 0.005) {
            remaining = _cleanRound(shareAmount - available);
            confirmedPoolByPair[key] = 0.0;
          }
        }

        final bool isSettled = remaining <= 0.005;
        final bool isPartial =
            !isSettled && remaining < shareAmount - 0.005;

        final String statusLabel;
        if (isSettled) {
          statusLabel = 'Settled';
        } else if (isPartial) {
          statusLabel =
              'Partial (${formatAmount(remaining, currency: currency)} left)';
        } else {
          statusLabel = 'Open';
        }

        if (remaining > 0.005) {
          if (debtorId == cleanCurrent) {
            groupYouPay += remaining;
          } else {
            groupOtherPays += remaining;
          }
        }

        expenseItems.add(
          PersonalDebtItem(
            id: 'expense_${expense.id}_$debtorId',
            groupId: group.id,
            currency: currency,
            debtorId: debtorId,
            creditorId: creditorId,
            originalAmount: shareAmount,
            remainingAmount: remaining,
            statusLabel: statusLabel,
            isSettled: isSettled,
            isPartial: isPartial,
            isExpenseShare: true,
            title: expense.title,
            note: expense.note,
            createdAt: expense.createdAt,
          ),
        );
      }
      // Show newest first alongside debts
      items.addAll(expenseItems.reversed);
    }

    // Sort all items newest-first
    items.sort((a, b) {
      final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });

    // 3. Related payments between currentUser and otherUser (kept separate from unpaid balances)
    final pairPayments = payments
        .where(
          (p) =>
              (p.payerId == cleanCurrent && p.recipientId == cleanOther) ||
              (p.payerId == cleanOther && p.recipientId == cleanCurrent),
        )
        .toList();

    groupYouPay = _cleanRound(groupYouPay);
    groupOtherPays = _cleanRound(groupOtherPays);

    if (groupYouPay > 0.005 || groupOtherPays > 0.005) {
      youPayByCurrency[currency] =
          _cleanRound((youPayByCurrency[currency] ?? 0.0) + groupYouPay);
      otherPaysByCurrency[currency] =
          _cleanRound((otherPaysByCurrency[currency] ?? 0.0) + groupOtherPays);
    }

    final breakdown = PersonalGroupBreakdown(
      group: group,
      currency: currency,
      items: List.unmodifiable(items),
      payments: List.unmodifiable(pairPayments),
      youNeedToPay: groupYouPay,
      otherNeedsToPayYou: groupOtherPays,
    );
    if (breakdown.hasAnyRecords) {
      breakdowns.add(breakdown);
    }
  }

  // Order currencies consistently: LKR first, then matching supportedCurrencies
  final currencySet = <String>{
    ...youPayByCurrency.keys,
    ...otherPaysByCurrency.keys,
  };
  final currencyOrder = [
    for (final c in supportedCurrencies) c.code,
  ];
  final sortedCurrencies = currencySet.toList()
    ..sort((a, b) {
      final ia = currencyOrder.indexOf(a);
      final ib = currencyOrder.indexOf(b);
      if (ia != -1 && ib != -1) return ia.compareTo(ib);
      if (ia != -1) return -1;
      if (ib != -1) return 1;
      return a.compareTo(b);
    });

  final currencyBalances = sortedCurrencies
      .map(
        (code) => PersonalCurrencyBalance(
          currency: code,
          youNeedToPay: _cleanRound(youPayByCurrency[code] ?? 0.0),
          otherNeedsToPayYou: _cleanRound(otherPaysByCurrency[code] ?? 0.0),
        ),
      )
      .toList();

  return PersonalPersonReport(
    person: person,
    currencyBalances: List.unmodifiable(currencyBalances),
    groupBreakdowns: List.unmodifiable(breakdowns),
  );
}
