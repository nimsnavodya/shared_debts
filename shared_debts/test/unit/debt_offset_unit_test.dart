import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/payments/models/payment.dart';
import 'package:shared_debts/features/personal_debts/models/debt_offset_request.dart';
import 'package:shared_debts/features/personal_debts/utils/debt_offset_calculator.dart';

void main() {
  group('DebtOffsetCalculator unit tests', () {
    test(
        'finds 3-person circle across multiple groups using smallest unpaid amount, ignores non-shared groups and separate currencies',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Trip',
        kind: GroupKind.trip,
        memberCount: 3,
        creatorId: 'a',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'House',
        kind: GroupKind.shared,
        memberCount: 3,
        creatorId: 'b',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'LKR',
      );
      const gEur = Group(
        id: 'g_eur',
        name: 'Euro',
        kind: GroupKind.shared,
        memberCount: 3,
        creatorId: 'c',
        memberIds: ['a', 'b', 'c'],
        memberNames: {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        currency: 'EUR',
      );
      const gNoC = Group(
        id: 'g_ab',
        name: 'Only AB',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'a',
        memberIds: ['a', 'b'],
        currency: 'LKR',
      );

      final debtsByGroup = {
        'g1': [
          const Debt(
            id: 'd1',
            groupId: 'g1',
            debtorId: 'a',
            creditorId: 'b',
            amount: 100,
            creatorId: 'b',
          ),
          const Debt(
            id: 'd3',
            groupId: 'g1',
            debtorId: 'c',
            creditorId: 'a',
            amount: 70,
            creatorId: 'a',
          ),
          const Debt(
            id: 'd_settled',
            groupId: 'g1',
            debtorId: 'a',
            creditorId: 'c',
            amount: 999,
            creatorId: 'c',
            status: 'settled_by_offset',
            offsetAmount: 999,
          ),
        ],
        'g2': [
          const Debt(
            id: 'd2',
            groupId: 'g2',
            debtorId: 'b',
            creditorId: 'c',
            amount: 110,
            creatorId: 'c',
          ),
        ],
        'g_eur': [
          const Debt(
            id: 'd_eur',
            groupId: 'g_eur',
            debtorId: 'c',
            creditorId: 'a',
            amount: 200,
            creatorId: 'a',
          ),
        ],
        'g_ab': [
          const Debt(
            id: 'd_private',
            groupId: 'g_ab',
            debtorId: 'a',
            creditorId: 'b',
            amount: 1000,
            creatorId: 'b',
          ),
        ],
      };

      final paymentsByGroup = {
        'g1': [
          const Payment(
            id: 'p_cancel',
            groupId: 'g1',
            payerId: 'a',
            recipientId: 'b',
            amount: 50,
            status: 'cancelled',
            createdBy: 'a',
          ),
        ],
        'g2': [
          const Payment(
            id: 'p_conf',
            groupId: 'g2',
            payerId: 'b',
            recipientId: 'c',
            amount: 30,
            status: 'confirmed',
            createdBy: 'b',
          ),
        ],
        'g_eur': <Payment>[],
        'g_ab': <Payment>[],
      };

      final proposals = findCircularOffsetProposals(
        currentUserId: 'a',
        focusOtherUserId: 'b',
        allGroups: const [g1, g2, gEur, gNoC],
        debtsByGroup: debtsByGroup,
        paymentsByGroup: paymentsByGroup,
      );

      expect(proposals.length, 1);
      final p = proposals.single;
      expect(p.currency, 'LKR');
      expect(p.offsetAmount, 70.0);
      expect(p.participantIds, ['a', 'b', 'c']);
      expect(p.groupIds, ['g1', 'g2']);
      expect(p.allocations.length, 3);

      final aToB = p.allocations.firstWhere((x) => x.debtId == 'd1');
      expect(aToB.offsetAmount, 70.0);
      expect(aToB.settlesDebtFully, isFalse);
      expect(aToB.remainingAfterOffset, 30.0);

      final bToC = p.allocations.firstWhere((x) => x.debtId == 'd2');
      expect(bToC.expectedRemainingAmount, 80.0);
      expect(bToC.offsetAmount, 70.0);
      expect(bToC.settlesDebtFully, isFalse);
      expect(bToC.remainingAfterOffset, 10.0);

      final cToA = p.allocations.firstWhere((x) => x.debtId == 'd3');
      expect(cToA.offsetAmount, 70.0);
      expect(cToA.settlesDebtFully, isTrue);
      expect(cToA.remainingAfterOffset, 0.0);

      final pendingReq = DebtOffsetRequest(
        id: 'req1',
        currency: 'LKR',
        offsetAmount: 70,
        requesterId: 'a',
        participantIds: const ['a', 'b', 'c'],
        participantNames: const {'a': 'Ahas', 'b': 'Nimsara', 'c': 'Pramod'},
        groupIds: const ['g1', 'g2'],
        groupNames: const {'g1': 'Trip', 'g2': 'House'},
        allocations: p.allocations,
        affectedDebtKeys: const ['g1/d1', 'g2/d2', 'g1/d3'],
        approvals: const {'a': 'accepted', 'b': 'pending', 'c': 'pending'},
        status: DebtOffsetStatus.pending,
      );

      final proposalsAfterLock = findCircularOffsetProposals(
        currentUserId: 'a',
        focusOtherUserId: 'b',
        allGroups: const [g1, g2, gEur, gNoC],
        debtsByGroup: debtsByGroup,
        paymentsByGroup: paymentsByGroup,
        pendingRequests: [pendingReq],
      );
      expect(proposalsAfterLock, isEmpty);
    });
  });
}
