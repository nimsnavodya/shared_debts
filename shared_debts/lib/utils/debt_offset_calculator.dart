import 'dart:math' as math;

import '../models/debt.dart';
import '../models/debt_offset_request.dart';
import '../models/group.dart';
import '../models/payment.dart';
import 'currencies.dart';
import 'formatters.dart';

double _roundToCurrency(double value, String currency) {
  final minorUnits = currencyMinorUnits(currency);
  final factor = math.pow(10, minorUnits).toDouble();
  final rounded = (value * factor).round() / factor;
  if (rounded.abs() < 0.005) return 0.0;
  return double.parse(rounded.toStringAsFixed(minorUnits));
}

String _resolveMemberFirstName(String memberId, List<Group> groups) {
  for (final group in groups) {
    final name = extractFirstName(
      group.memberNames[memberId],
      userId: memberId,
    );
    if (name != null) return name;
  }
  return 'Member';
}

class _LiveDebtCandidate {
  const _LiveDebtCandidate({
    required this.group,
    required this.debt,
    required this.remainingAmount,
  });

  final Group group;
  final Debt debt;
  final double remainingAmount;
}

/// Finds all valid three-person circular debt offset proposals involving both
/// [currentUserId] and [focusOtherUserId] across all groups in [allGroups] that
/// all three participants belong to.
///
/// Each currency is evaluated strictly in isolation, using only currently open
/// direct debts minus confirmed partial payments (settled debts, cancelled
/// payments, and debts locked by active pending offset requests are excluded).
List<DebtOffsetProposal> findCircularOffsetProposals({
  required String currentUserId,
  required String focusOtherUserId,
  required List<Group> allGroups,
  required Map<String, List<Debt>> debtsByGroup,
  required Map<String, List<Payment>> paymentsByGroup,
  List<DebtOffsetRequest> pendingRequests = const [],
}) {
  final cleanCurrent = currentUserId.trim();
  final cleanOther = focusOtherUserId.trim();
  if (cleanCurrent.isEmpty ||
      cleanOther.isEmpty ||
      cleanCurrent == cleanOther) {
    return const [];
  }

  // Do not reuse debts already reserved in any active pending offset request
  final lockedDebtKeys = <String>{};
  for (final req in pendingRequests) {
    if (!req.isPending) continue;
    lockedDebtKeys.addAll(req.affectedDebtKeys);
    for (final alloc in req.allocations) {
      lockedDebtKeys.add(alloc.debtKey);
    }
  }

  // Collect all groups accessible to currentUserId that also include focusOtherUserId
  final pairSharedGroups = allGroups
      .where(
        (g) =>
            g.memberIds.contains(cleanCurrent) &&
            g.memberIds.contains(cleanOther),
      )
      .toList();
  if (pairSharedGroups.isEmpty) return const [];

  // Candidate third members who share at least one group with BOTH users
  final thirdMemberIds = <String>{};
  for (final group in pairSharedGroups) {
    for (final rawId in group.memberIds) {
      final id = rawId.trim();
      if (id.isNotEmpty && id != cleanCurrent && id != cleanOther) {
        thirdMemberIds.add(id);
      }
    }
  }
  if (thirdMemberIds.isEmpty) return const [];

  final sortedThirdIds = thirdMemberIds.toList()..sort();
  final proposals = <DebtOffsetProposal>[];

  for (final thirdId in sortedThirdIds) {
    // Only groups where ALL THREE participants are members can be included
    // without exposing debt details to non-members.
    final tripleGroups = allGroups
        .where(
          (g) =>
              g.memberIds.contains(cleanCurrent) &&
              g.memberIds.contains(cleanOther) &&
              g.memberIds.contains(thirdId),
        )
        .toList();
    if (tripleGroups.isEmpty) continue;

    // Partition strictly by currency (never convert or combine currencies)
    final groupsByCurrency = <String, List<Group>>{};
    for (final group in tripleGroups) {
      groupsByCurrency
          .putIfAbsent(group.effectiveCurrency, () => [])
          .add(group);
    }

    for (final entry in groupsByCurrency.entries) {
      final currency = entry.key;
      final currencyGroups = entry.value;

      // Collect live open debts among the 3 participants in this currency
      final liveCandidates = <_LiveDebtCandidate>[];
      final participantSet = {cleanCurrent, cleanOther, thirdId};

      for (final group in currencyGroups) {
        final debts = debtsByGroup[group.id] ?? const <Debt>[];
        final payments = paymentsByGroup[group.id] ?? const <Payment>[];
        final remainingById = Debt.calculateRemainingDebtAmounts(
          debts,
          payments,
        );

        for (final debt in debts) {
          if (!debt.isOpen) continue;
          if (!participantSet.contains(debt.debtorId) ||
              !participantSet.contains(debt.creditorId) ||
              debt.debtorId == debt.creditorId) {
            continue;
          }
          if (lockedDebtKeys.contains('${group.id}/${debt.id}')) continue;

          final remaining = remainingById[debt.id] ?? debt.effectiveOpenAmount;
          final roundedRemaining = _roundToCurrency(remaining, currency);
          if (roundedRemaining <= 0.005) continue;

          liveCandidates.add(
            _LiveDebtCandidate(
              group: group,
              debt: debt,
              remainingAmount: roundedRemaining,
            ),
          );
        }
      }

      if (liveCandidates.isEmpty) continue;

      // Evaluate both cycle directions around the three people:
      // 1) A -> B -> C -> A
      // 2) A -> C -> B -> A
      final cycles = [
        [cleanCurrent, cleanOther, thirdId],
        [cleanCurrent, thirdId, cleanOther],
      ];

      for (final cycle in cycles) {
        final proposal = _buildProposalForCycle(
          cycle: cycle,
          currency: currency,
          tripleGroups: tripleGroups,
          currencyGroups: currencyGroups,
          candidates: liveCandidates,
        );
        if (proposal != null) {
          proposals.add(proposal);
        }
      }
    }
  }

  proposals.sort((a, b) {
    final amtCmp = b.offsetAmount.compareTo(a.offsetAmount);
    if (amtCmp != 0) return amtCmp;
    return a.currency.compareTo(b.currency);
  });

  return proposals;
}

DebtOffsetProposal? _buildProposalForCycle({
  required List<String> cycle,
  required String currency,
  required List<Group> tripleGroups,
  required List<Group> currencyGroups,
  required List<_LiveDebtCandidate> candidates,
}) {
  final legCandidates = <List<_LiveDebtCandidate>>[[], [], []];
  final legTotals = <double>[0.0, 0.0, 0.0];

  for (int leg = 0; leg < 3; leg++) {
    final fromId = cycle[leg];
    final toId = cycle[(leg + 1) % 3];
    final matching = candidates
        .where((c) => c.debt.debtorId == fromId && c.debt.creditorId == toId)
        .toList()
      ..sort((a, b) {
        final aTime = a.debt.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.debt.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final timeCmp = aTime.compareTo(bTime);
        if (timeCmp != 0) return timeCmp;
        final grpCmp = a.group.id.compareTo(b.group.id);
        if (grpCmp != 0) return grpCmp;
        return a.debt.id.compareTo(b.debt.id);
      });

    if (matching.isEmpty) return null;
    double total = 0.0;
    for (final c in matching) {
      total += c.remainingAmount;
    }
    total = _roundToCurrency(total, currency);
    if (total <= 0.005) return null;

    legCandidates[leg] = matching;
    legTotals[leg] = total;
  }

  // Offset amount is the smallest of the three directed unpaid totals
  final minLeg = math.min(legTotals[0], math.min(legTotals[1], legTotals[2]));
  final offsetAmount = _roundToCurrency(minLeg, currency);
  if (offsetAmount <= 0.005) return null;

  final allocations = <DebtOffsetAllocation>[];
  final affectedGroupIds = <String>{};
  final affectedGroupNames = <String, String>{};

  for (int leg = 0; leg < 3; leg++) {
    double remainingToAllocate = offsetAmount;
    for (final item in legCandidates[leg]) {
      if (remainingToAllocate <= 0.005) break;

      final take = item.remainingAmount <= remainingToAllocate + 0.005
          ? item.remainingAmount
          : _roundToCurrency(remainingToAllocate, currency);
      final takeRounded = _roundToCurrency(
        math.min(take, item.remainingAmount),
        currency,
      );
      if (takeRounded <= 0.005) continue;

      final settlesFully =
          (item.remainingAmount - takeRounded).abs() <= 0.005;

      allocations.add(
        DebtOffsetAllocation(
          groupId: item.group.id,
          groupName: item.group.name,
          debtId: item.debt.id,
          debtorId: item.debt.debtorId,
          creditorId: item.debt.creditorId,
          originalDebtAmount: item.debt.amount,
          expectedRemainingAmount: item.remainingAmount,
          expectedPriorOffsetAmount: item.debt.offsetAmount,
          offsetAmount: takeRounded,
          settlesDebtFully: settlesFully,
          note: item.debt.note,
        ),
      );
      affectedGroupIds.add(item.group.id);
      affectedGroupNames[item.group.id] = item.group.name;

      remainingToAllocate = _roundToCurrency(
        remainingToAllocate - takeRounded,
        currency,
      );
    }
  }

  if (allocations.isEmpty) return null;

  final orderedGroupIds = <String>[];
  for (final group in currencyGroups) {
    if (affectedGroupIds.contains(group.id) &&
        !orderedGroupIds.contains(group.id)) {
      orderedGroupIds.add(group.id);
    }
  }

  final participantNames = <String, String>{
    for (final uid in cycle) uid: _resolveMemberFirstName(uid, tripleGroups),
  };

  return DebtOffsetProposal(
    currency: currency,
    offsetAmount: offsetAmount,
    participantIds: List.unmodifiable(cycle),
    participantNames: Map.unmodifiable(participantNames),
    groupIds: List.unmodifiable(orderedGroupIds),
    groupNames: Map.unmodifiable(affectedGroupNames),
    allocations: List.unmodifiable(allocations),
    legTotals: List.unmodifiable(legTotals),
  );
}

/// Validates that every group and debt referenced by [request] still matches the
/// live Firestore/in-memory state (amounts, currency, open status, confirmed
/// partial payments, and membership).
///
/// Returns `null` if [request] can be safely applied, or a user-facing reason
/// explaining why the request is now out of date.
String? validateOffsetRequestAgainstLiveState({
  required DebtOffsetRequest request,
  required Map<String, Group> liveGroupsById,
  required Map<String, List<Debt>> liveDebtsByGroup,
  required Map<String, List<Payment>> livePaymentsByGroup,
}) {
  if (request.participantIds.length != 3 || request.allocations.isEmpty) {
    return 'This debt offset request is no longer valid.';
  }

  final remainingMapsByGroup = <String, Map<String, double>>{};
  final debtsByKey = <String, Debt>{};

  for (final groupId in request.groupIds) {
    final group = liveGroupsById[groupId];
    if (group == null) {
      return 'One of the groups involved no longer exists.';
    }
    if (group.effectiveCurrency != request.currency) {
      return 'The currency for ${group.name} changed while this request was pending.';
    }
    for (final uid in request.participantIds) {
      if (!group.memberIds.contains(uid)) {
        return 'Group membership in ${group.name} changed while this request was pending.';
      }
    }

    final debts = liveDebtsByGroup[groupId] ?? const <Debt>[];
    final payments = livePaymentsByGroup[groupId] ?? const <Payment>[];
    remainingMapsByGroup[groupId] = Debt.calculateRemainingDebtAmounts(
      debts,
      payments,
    );
    for (final debt in debts) {
      debtsByKey['$groupId/${debt.id}'] = debt;
    }
  }

  for (final alloc in request.allocations) {
    final liveDebt = debtsByKey[alloc.debtKey];
    if (liveDebt == null) {
      return 'One of the affected debts in ${alloc.groupName} no longer exists.';
    }
    if (!liveDebt.isOpen) {
      return 'A debt in ${alloc.groupName} was already settled while this request was pending.';
    }
    if ((liveDebt.offsetAmount - alloc.expectedPriorOffsetAmount).abs() >
        0.005) {
      return 'A debt in ${alloc.groupName} was already adjusted by another offset.';
    }
    final liveRemaining =
        remainingMapsByGroup[alloc.groupId]?[alloc.debtId] ?? 0.0;
    final liveRounded = _roundToCurrency(liveRemaining, request.currency);
    if ((liveRounded - alloc.expectedRemainingAmount).abs() > 0.005) {
      return 'A debt in ${alloc.groupName} was partially or fully paid while this request was pending.';
    }
  }

  return null;
}
