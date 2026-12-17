import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/models/debt.dart';
import 'package:shared_debts/models/group.dart';
import 'package:shared_debts/models/payment.dart';
import 'package:shared_debts/models/trip_expense.dart';
import 'package:shared_debts/screens/groups_screen.dart';
import 'package:shared_debts/services/auth_service.dart';
import 'package:shared_debts/services/group_service.dart';
import 'package:shared_debts/services/reminder_service.dart';
import 'package:shared_debts/theme/app_theme.dart';
import 'package:shared_debts/widgets/balances_summary_card.dart';

void main() {
  group('calculateCurrencyBalanceSummaries', () {
    test(
      'uses each group net balance, sums same-currency groups separately without offsetting, and scales bars per currency',
      () {
        // Group 1 (LKR, Trip): user_a owes net 14300 (multiple entries inside same group must net out)
        const g1 = Group(
          id: 'g1',
          name: 'Lets Go',
          kind: GroupKind.trip,
          memberCount: 2,
          creatorId: 'user_a',
          memberIds: ['user_a', 'user_b'],
          currency: 'LKR',
        );
        // Group 2 (LKR, Shared): user_a is owed net 5000 (must NOT offset g1's -14300!)
        const g2 = Group(
          id: 'g2',
          name: 'Ella Trip',
          kind: GroupKind.shared,
          memberCount: 2,
          creatorId: 'user_a',
          memberIds: ['user_a', 'user_b'],
          currency: null, // legacy group defaults to LKR
        );
        // Group 3 (EUR, Shared): user_a owes net 350, owedToYou is 0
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
              // user_a owes 1000, user_b owes 700 -> net for user_a from debts = -300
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
              // Confirmed payment of 1000 reduces g2 net to +5000
              const Payment(
                id: 'p1',
                groupId: 'g2',
                payerId: 'user_b',
                recipientId: 'user_a',
                amount: 1000,
                status: 'confirmed',
                createdBy: 'user_b',
              ),
              // Pending payment must NOT affect balance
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
              // Hotel 28000 paid by user_b, split 2 ways -> user_a owes 14000 more -> g1 net = -14300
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
        // Independent scale for EUR: 350 fills 100% of EUR row, 0 has 0.0 bar/slice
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

        // Default currency EUR has balance data -> EUR first, USD excluded
        final eurFirst = orderBalanceSummariesForDisplay(
          summaries,
          preferredCurrency: 'EUR',
        );
        expect(eurFirst.map((s) => s.currency).toList(), ['EUR', 'LKR', 'AUD']);

        // Default currency USD has only zero balances -> falls back to first active (LKR)
        final fallback = orderBalanceSummariesForDisplay(
          summaries,
          preferredCurrency: 'USD',
        );
        expect(fallback.map((s) => s.currency).toList(), ['LKR', 'EUR', 'AUD']);

        // All zero balances -> empty list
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

  group('GroupsScreen Your balances UI', () {
    testWidgets(
      'shows "No balances yet." when user has no groups or all balances are settled',
      (tester) async {
        final service = GroupService();
        final auth = _TestAuthService(
          testUser: _FakeUser(uid: 'alice', displayName: 'Alice'),
        );

        // 1. No groups
        await tester.pumpWidget(
          MaterialApp(
            home: GroupsScreen(
              authService: auth,
              groupService: service,
              reminderService: ReminderService(
                scheduler: _FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Your balances'), findsOneWidget);
        expect(find.text('No balances yet.'), findsOneWidget);

        // 2. Group exists with no debts -> still "No balances yet." above "Your groups"
        await service.createGroup(
          name: 'Empty Group',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Alice',
        );
        await tester.pumpAndSettle();

        expect(find.text('Your balances'), findsOneWidget);
        expect(find.text('No balances yet.'), findsOneWidget);
        expect(find.text('Your groups'), findsOneWidget);
        expect(find.text('Empty Group'), findsOneWidget);
      },
    );

    testWidgets(
      'displays swipeable per-currency pie charts ordered by default currency, hides zero-only currencies, updates live, and fits narrow phones',
      (tester) async {
        // Test on a narrow 320px phone viewport
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = GroupService();
        final auth = _TestAuthService(
          testUser: _FakeUser(uid: 'alice', displayName: 'Ahas Gawwa'),
        );

        // Group 1 (LKR Trip): Alice owes 14000
        final g1 = await service.createGroup(
          name: 'Lets Go',
          kind: GroupKind.trip,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final tok1 =
            await service.createInvitation(groupId: g1.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok1, 'bob', userName: 'Nimsara');
        await service.addExpense(
          groupId: g1.id,
          title: 'Hotel',
          amount: 28000,
          paidById: 'bob',
          participantIds: const ['alice', 'bob'],
          creatorId: 'bob',
        );

        // Group 2 (LKR Shared): Alice is owed 5000 (kept separate from 14000)
        final g2 = await service.createGroup(
          name: 'Ella Trip',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'LKR',
        );
        final tok2 =
            await service.createInvitation(groupId: g2.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok2, 'bob', userName: 'Nimsara');
        await service.addDebt(
          groupId: g2.id,
          debtorId: 'bob',
          creditorId: 'alice',
          amount: 5000,
          creatorId: 'alice',
        );

        // Group 3 (EUR Shared): Alice owes 350, owed to Alice = 0
        final g3 = await service.createGroup(
          name: 'Hawagala Trip',
          kind: GroupKind.shared,
          creatorId: 'alice',
          creatorName: 'Ahas Gawwa',
          currency: 'EUR',
        );
        final tok3 =
            await service.createInvitation(groupId: g3.id, creatorId: 'alice');
        await service.joinGroupWithToken(tok3, 'bob', userName: 'Nimsara');
        await service.addDebt(
          groupId: g3.id,
          debtorId: 'alice',
          creditorId: 'bob',
          amount: 350,
          creatorId: 'alice',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: GroupsScreen(
              authService: auth,
              groupService: service,
              reminderService: ReminderService(
                scheduler: _FakeNotificationScheduler(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // "Your balances" is placed above "Your groups"
        final balancesTop = tester.getTopLeft(find.text('Your balances')).dy;
        final groupsTop = tester.getTopLeft(find.text('Your groups')).dy;
        expect(balancesTop, lessThan(groupsTop));

        final summarySection = find.byType(BalancesSummarySection);
        BalancePieChartPainter findActivePiePainter() {
          final paints = tester.widgetList<CustomPaint>(
            find.descendant(
              of: summarySection,
              matching: find.byWidgetPredicate(
                (w) => w is CustomPaint && w.painter is BalancePieChartPainter,
              ),
            ),
          );
          return paints.single.painter! as BalancePieChartPainter;
        }

        // Only ONE currency chart is shown initially (saved default LKR first)
        expect(
          find.descendant(of: summarySection, matching: find.text('LKR')),
          findsOneWidget,
        );
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('You need to pay'), findsOneWidget);
        expect(find.text('You will receive'), findsOneWidget);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('LKR 5000'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'LKR balance chart: You need to pay LKR 14000, You will receive LKR 5000',
          ),
          findsOneWidget,
        );

        final lkrPainter = findActivePiePainter();
        expect(lkrPainter.payFraction, closeTo(14000 / 19000, 0.0001));
        expect(lkrPainter.receiveFraction, closeTo(5000 / 19000, 0.0001));
        expect(lkrPainter.payColor, AppColors.ink);
        expect(lkrPainter.receiveColor, AppColors.hint);
        expect(lkrPainter.payColor, isNot(AppColors.negative));
        expect(lkrPainter.receiveColor, isNot(AppColors.positive));
        expect(
          tester.widget<Text>(find.text('LKR 14000')).style?.color,
          AppColors.ink,
        );
        expect(
          tester.widget<Text>(find.text('LKR 5000')).style?.color,
          AppColors.ink,
        );

        // Swipe horizontally to see EUR chart (zero receive takes NO pie slice)
        await tester.drag(find.byType(PageView), const Offset(-250, 0));
        await tester.pumpAndSettle();

        expect(find.text('2 of 2'), findsOneWidget);
        expect(find.text('EUR 350'), findsOneWidget);
        expect(find.text('EUR 0'), findsOneWidget);
        expect(find.text('LKR 14000'), findsNothing);
        expect(
          find.bySemanticsLabel(
            'EUR balance chart: You need to pay EUR 350, You will receive EUR 0',
          ),
          findsOneWidget,
        );
        final eurPainter = findActivePiePainter();
        expect(eurPainter.payFraction, 1.0);
        expect(eurPainter.receiveFraction, 0.0);

        // Changing saved default currency to EUR makes EUR the first chart
        await service.setDefaultCurrency(userId: 'alice', currency: 'EUR');
        await tester.pumpAndSettle();
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('EUR 350'), findsOneWidget);
        expect(find.text('LKR 14000'), findsNothing);

        // Changing saved default currency to AUD (no balance data) falls back to LKR first
        await service.setDefaultCurrency(userId: 'alice', currency: 'AUD');
        await tester.pumpAndSettle();
        expect(find.text('1 of 2'), findsOneWidget);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);

        // Live update when group currency changes (EUR -> USD)
        await service.setGroupCurrency(
          groupId: g3.id,
          userId: 'alice',
          currency: 'USD',
        );
        await tester.pumpAndSettle();
        await tester.drag(find.byType(PageView), const Offset(-250, 0));
        await tester.pumpAndSettle();

        expect(find.text('2 of 2'), findsOneWidget);
        expect(find.text('USD 350'), findsOneWidget);
        expect(find.text('USD 0'), findsOneWidget);
        expect(find.text('EUR 350'), findsNothing);

        // Live update when payment is confirmed for USD group -> USD becomes 0
        // and its chart is removed (leaving only LKR with no page indicator)
        final pay = await service.requestPayment(
          groupId: g3.id,
          payerId: 'alice',
          recipientId: 'bob',
          amount: 350,
        );
        await service.confirmPayment(
          groupId: g3.id,
          paymentId: pay.id,
          userId: 'bob',
        );
        await tester.pumpAndSettle();

        expect(find.text('USD 350'), findsNothing);
        expect(find.text('USD 0'), findsNothing);
        expect(find.text('LKR 14000'), findsOneWidget);
        expect(find.text('1 of 2'), findsNothing);
        expect(find.text('2 of 2'), findsNothing);
      },
    );
  });
}

class _TestAuthService extends AuthService {
  _TestAuthService({this.testUser});

  final User? testUser;

  @override
  User? get currentUser => testUser;

  @override
  Stream<User?> get authStateChanges => Stream.value(testUser);
}

class _FakeUser implements User {
  _FakeUser({required this.uid, this.displayName});

  @override
  final String uid;

  @override
  final String? displayName;

  @override
  String? get email => null;

  @override
  String? get photoURL => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationScheduler implements NotificationScheduler {
  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
  }) async {}

  @override
  Future<void> cancelReminder(int id) async {}

  @override
  Future<void> cancelAll() async {}
}
