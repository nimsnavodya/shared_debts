import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/expenses/models/trip_expense.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/groups/presentation/balances_summary_card.dart';
import 'package:shared_debts/features/payments/models/payment.dart';

void main() {
  group('calculateCurrencyBalanceSummaries', () {
    test(
      'uses each group net balance, sums same-currency groups separately without offsetting, and scales bars per currency',
      () {
        const g1 = Group(
          id: 'g1',
          name: 'Lets Go',
          kind: GroupKind.trip,
          memberCount: 2,
          creatorId: 'user_a',
          memberIds: ['user_a', 'user_b'],
          currency: 'LKR',
        );
        const g2 = Group(
          id: 'g2',
          name: 'Ella Trip',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'user_a',
          memberIds: ['user_a', 'user_b'],
          currency: null,
        );
        const g3 = Group(
          id: 'g3',
          name: 'Hawagala Trip',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'user_a',
          memberIds: ['user_a', 'user_b'],
          currency: 'EUR',
        );

        final summaries = calculateCurrencyBalanceSummaries(
          userId: 'user_a',
          groups: const [g1, g2, g3],
          debtsByGroup: {
            'g1': [
              const Debt(
                id: 'd1',
                groupId: 'g1',
                debtorId: 'user_a',
                creditorId: 'user_b',
                amount: 1000,
                creatorId: 'user_a',
              ),
              const Debt(
                id: 'd2',
                groupId: 'g1',
                debtorId: 'user_b',
                creditorId: 'user_a',
                amount: 700,
                creatorId: 'user_b',
              ),
            ],
            'g2': [
              const Debt(
                id: 'd3',
                groupId: 'g2',
                debtorId: 'user_b',
                creditorId: 'user_a',
                amount: 6000,
                creatorId: 'user_a',
              ),
            ],
            'g3': [
              const Debt(
                id: 'd4',
                groupId: 'g3',
                debtorId: 'user_a',
                creditorId: 'user_b',
                amount: 350,
                creatorId: 'user_a',
              ),
            ],
          },
          paymentsByGroup: {
            'g2': [
              const Payment(
                id: 'p1',
                groupId: 'g2',
                payerId: 'user_b',
                recipientId: 'user_a',
                amount: 1000,
                status: 'confirmed',
                createdBy: 'user_b',
              ),
              const Payment(
                id: 'p2',
                groupId: 'g2',
                payerId: 'user_b',
                recipientId: 'user_a',
                amount: 2000,
                status: 'pending',
                createdBy: 'user_b',
              ),
            ],
          },
          expensesByGroup: {
            'g1': [
              const TripExpense(
                id: 'e1',
                groupId: 'g1',
                title: 'Hotel',
                amount: 28000,
                paidById: 'user_b',
                participantIds: ['user_a', 'user_b'],
                shares: {'user_a': 14000, 'user_b': 14000},
                creatorId: 'user_b',
              ),
            ],
          },
        );

        expect(summaries.length, 2);

        final lkr = summaries.firstWhere((s) => s.currency == 'LKR');
        expect(lkr.youOwe, 14300.0);
        expect(lkr.owedToYou, 5000.0);
        expect(lkr.oweBarFraction, 1.0);
        expect(lkr.owedBarFraction, closeTo(5000 / 14300, 0.0001));
        expect(lkr.paySliceFraction, closeTo(14300 / 19300, 0.0001));
        expect(lkr.receiveSliceFraction, closeTo(5000 / 19300, 0.0001));

        final eur = summaries.firstWhere((s) => s.currency == 'EUR');
        expect(eur.youOwe, 350.0);
        expect(eur.owedToYou, 0.0);
        expect(eur.oweBarFraction, 1.0);
        expect(eur.owedBarFraction, 0.0);
        expect(eur.paySliceFraction, 1.0);
        expect(eur.receiveSliceFraction, 0.0);
      },
    );

    test('returns empty list when user has no groups', () {
      final summaries = calculateCurrencyBalanceSummaries(
        userId: 'user_a',
        groups: const [],
        debtsByGroup: const {},
        paymentsByGroup: const {},
        expensesByGroup: const {},
      );
      expect(summaries, isEmpty);
    });

    test(
      'orderBalanceSummariesForDisplay filters zero currencies and puts default currency first when active',
      () {
        const summaries = [
          CurrencyBalanceSummary(currency: 'LKR', youOwe: 100, owedToYou: 50),
          CurrencyBalanceSummary(currency: 'USD', youOwe: 0, owedToYou: 0),
          CurrencyBalanceSummary(currency: 'EUR', youOwe: 20, owedToYou: 0),
          CurrencyBalanceSummary(currency: 'AUD', youOwe: 0, owedToYou: 80),
        ];

        final eurFirst = orderBalanceSummariesForDisplay(
          summaries,
          preferredCurrency: 'EUR',
        );
        expect(eurFirst.map((s) => s.currency).toList(), ['EUR', 'LKR', 'AUD']);

        final fallback = orderBalanceSummariesForDisplay(
          summaries,
          preferredCurrency: 'USD',
        );
        expect(fallback.map((s) => s.currency).toList(), ['LKR', 'EUR', 'AUD']);

        final none = orderBalanceSummariesForDisplay(
          const [
            CurrencyBalanceSummary(currency: 'LKR', youOwe: 0, owedToYou: 0),
            CurrencyBalanceSummary(currency: 'EUR', youOwe: 0, owedToYou: 0),
          ],
          preferredCurrency: 'LKR',
        );
        expect(none, isEmpty);
      },
    );
  });
}
