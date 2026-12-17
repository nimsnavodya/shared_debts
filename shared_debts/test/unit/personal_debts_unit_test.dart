import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/expenses/models/trip_expense.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/payments/models/payment.dart';
import 'package:shared_debts/features/personal_debts/utils/personal_debts_calculator.dart';

void main() {
  group('PersonalDebtsCalculator unit tests', () {
    test(
        'matches people strictly by member ID, deduplicates across groups, excludes signed-in user, and uses first names',
        () {
      final groups = [
        const Group(
          id: 'g1',
          name: 'Trip 1',
          kind: GroupKind.trip,
          memberCount: 2,
          creatorId: 'uid_me',
          memberIds: ['uid_me', 'uid_pramod_1'],
          memberNames: {
            'uid_me': 'Ahas Gawwa',
            'uid_pramod_1': 'Pramod Perera',
          },
          currency: 'LKR',
        ),
        const Group(
          id: 'g2',
          name: 'House',
          kind: GroupKind.shared,
          memberCount: 3,
          creatorId: 'uid_me',
          memberIds: ['uid_me', 'uid_pramod_1', 'uid_pramod_2'],
          memberNames: {
            'uid_pramod_2': 'Pramod Silva',
          },
          currency: 'LKR',
        ),
        const Group(
          id: 'g3',
          name: 'Unrelated Group',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'uid_other',
          memberIds: ['uid_other', 'uid_stranger'],
          memberNames: {'uid_stranger': 'Stranger'},
        ),
      ];

      final people = buildSharedPeopleList(
        currentUserId: 'uid_me',
        groups: groups,
      );

      expect(people.any((p) => p.memberId == 'uid_me'), isFalse);
      expect(people.any((p) => p.memberId == 'uid_stranger'), isFalse);
      expect(people.length, 2);

      final pramod1 = people.firstWhere((p) => p.memberId == 'uid_pramod_1');
      final pramod2 = people.firstWhere((p) => p.memberId == 'uid_pramod_2');
      expect(pramod1.firstName, 'Pramod');
      expect(pramod1.sharedGroupCount, 2);
      expect(pramod2.firstName, 'Pramod');
      expect(pramod2.sharedGroupCount, 1);
    });

    test(
        'calculates separate per-currency totals, offsets opposite LKR debts cleanly, and preserves EUR separately',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Kandy Trip',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod Perera'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'Office Lunch',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_pramod',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );
      const g3 = Group(
        id: 'g3',
        name: 'Berlin Trip',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'EUR',
      );

      final report = calculatePersonalPersonReport(
        currentUserId: 'uid_me',
        otherUserId: 'uid_pramod',
        allGroups: const [g1, g2, g3],
        debtsByGroup: {
          'g1': [
            Debt(
              id: 'd1',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 1000,
              note: 'Fuel',
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 10),
            ),
          ],
          'g2': [
            Debt(
              id: 'd2',
              groupId: 'g2',
              debtorId: 'uid_pramod',
              creditorId: 'uid_me',
              amount: 400,
              note: 'Rice',
              creatorId: 'uid_me',
              createdAt: DateTime(2026, 12, 11),
            ),
          ],
          'g3': [
            Debt(
              id: 'd3',
              groupId: 'g3',
              debtorId: 'uid_pramod',
              creditorId: 'uid_me',
              amount: 50,
              note: 'Train',
              creatorId: 'uid_me',
              createdAt: DateTime(2026, 12, 12),
            ),
          ],
        },
        paymentsByGroup: const {},
        expensesByGroup: const {},
      );

      expect(report.currencyBalances.length, 2);

      final lkr = report.currencyBalances.firstWhere((c) => c.currency == 'LKR');
      expect(lkr.youNeedToPay, 1000.0);
      expect(lkr.otherNeedsToPayYou, 400.0);
      expect(lkr.netAmount, 600.0);
      expect(lkr.hasOppositeDebts, isTrue);

      final eur = report.currencyBalances.firstWhere((c) => c.currency == 'EUR');
      expect(eur.youNeedToPay, 0.0);
      expect(eur.otherNeedsToPayYou, 50.0);
      expect(eur.netAmount, -50.0);
      expect(eur.hasOppositeDebts, isFalse);

      expect(report.groupBreakdowns.length, 3);
      expect(report.hasAnyOppositeOffsetting, isTrue);

      final g1Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g1');
      final g2Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g2');
      final g3Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g3');
      expect(g1Breakdown.netAmount, 1000.0);
      expect(g1Breakdown.isZeroNet, isFalse);
      expect(g2Breakdown.netAmount, -400.0);
      expect(g2Breakdown.isZeroNet, isFalse);
      expect(g3Breakdown.netAmount, -50.0);
      expect(g3Breakdown.isZeroNet, isFalse);
    });

    test(
        'counts only remaining unpaid amount for partially paid debts/expenses and never double-counts settled records or payments',
        () {
      const g1 = Group(
        id: 'g1',
        name: 'Shared House',
        kind: GroupKind.shared,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );
      const g2 = Group(
        id: 'g2',
        name: 'Beach Trip',
        kind: GroupKind.trip,
        memberCount: 2,
        creatorId: 'uid_me',
        memberIds: ['uid_me', 'uid_pramod'],
        memberNames: {'uid_pramod': 'Pramod'},
        currency: 'LKR',
      );

      final report = calculatePersonalPersonReport(
        currentUserId: 'uid_me',
        otherUserId: 'uid_pramod',
        allGroups: const [g1, g2],
        debtsByGroup: {
          'g1': [
            Debt(
              id: 'd_settled',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 200,
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 1),
            ),
            Debt(
              id: 'd_partial',
              groupId: 'g1',
              debtorId: 'uid_me',
              creditorId: 'uid_pramod',
              amount: 1000,
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 2),
            ),
          ],
          'g2': const [],
        },
        paymentsByGroup: {
          'g1': [
            Payment(
              id: 'p_conf',
              groupId: 'g1',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 350,
              status: 'confirmed',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 3),
            ),
            Payment(
              id: 'p_pend',
              groupId: 'g1',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 500,
              status: 'pending',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
          'g2': [
            Payment(
              id: 'p_trip_partial',
              groupId: 'g2',
              payerId: 'uid_me',
              recipientId: 'uid_pramod',
              amount: 400,
              status: 'confirmed',
              createdBy: 'uid_me',
              createdAt: DateTime(2026, 12, 5),
            ),
          ],
        },
        expensesByGroup: {
          'g2': [
            TripExpense(
              id: 'e1',
              groupId: 'g2',
              title: 'Hotel',
              amount: 2000,
              paidById: 'uid_pramod',
              participantIds: const ['uid_me', 'uid_pramod'],
              shares: const {'uid_me': 1000, 'uid_pramod': 1000},
              creatorId: 'uid_pramod',
              createdAt: DateTime(2026, 12, 4),
            ),
          ],
        },
      );

      final lkr = report.currencyBalances.single;
      expect(lkr.youNeedToPay, 1450.0);
      expect(lkr.otherNeedsToPayYou, 0.0);
      expect(lkr.netAmount, 1450.0);

      final g1Breakdown =
          report.groupBreakdowns.firstWhere((b) => b.group.id == 'g1');
      expect(g1Breakdown.payments.length, 2);
      final settledItem =
          g1Breakdown.items.firstWhere((i) => i.id == 'd_settled');
      final partialItem =
          g1Breakdown.items.firstWhere((i) => i.id == 'd_partial');
      expect(settledItem.isSettled, isTrue);
      expect(settledItem.remainingAmount, 0.0);
      expect(partialItem.isPartial, isTrue);
      expect(partialItem.remainingAmount, 850.0);
    });
  });
}
