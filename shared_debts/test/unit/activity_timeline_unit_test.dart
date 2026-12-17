import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/models/group_activity.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/expenses/models/trip_expense.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/payments/models/payment.dart';
import 'package:shared_debts/shared/utils/formatters.dart';

void main() {
  group('GroupActivity model & timeline ordering', () {
    test(
        'builds chronological timeline newest first and deduplicates recorded items',
        () {
      final t1 = DateTime(2026, 12, 10, 9, 0);
      final t2 = DateTime(2026, 12, 11, 10, 0);
      final t3 = DateTime(2026, 12, 12, 11, 0);
      final t4 = DateTime(2026, 12, 13, 12, 0);
      final t5 = DateTime(2026, 12, 14, 13, 0);
      final t6 = DateTime(2026, 12, 15, 14, 0);

      final legacyDebt = Debt(
        id: 'debt_legacy',
        groupId: 'g1',
        debtorId: 'u2',
        creditorId: 'u1',
        amount: 60,
        note: 'Tickets',
        creatorId: 'u1',
        createdAt: t1,
      );

      final newDebt = Debt(
        id: 'debt_new',
        groupId: 'g1',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 45,
        creatorId: 'u1',
        createdAt: t3,
      );
      final recordedDebtActivity = GroupActivity(
        id: GroupActivity.documentId(GroupActivityType.debtAdded, 'debt_new'),
        groupId: 'g1',
        type: GroupActivityType.debtAdded,
        actorId: 'u1',
        recordId: 'debt_new',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 45,
        createdAt: t3,
      );

      final legacyExpense = TripExpense(
        id: 'exp_legacy',
        groupId: 'g1',
        title: 'Hotel',
        amount: 200,
        paidById: 'u1',
        participantIds: const ['u1', 'u2'],
        shares: const {'u1': 100, 'u2': 100},
        creatorId: 'u1',
        createdAt: t2,
      );

      final legacyPayment = Payment(
        id: 'pay_legacy',
        groupId: 'g1',
        payerId: 'u2',
        recipientId: 'u1',
        amount: 50,
        status: 'confirmed',
        createdBy: 'u2',
        createdAt: t4,
        confirmedBy: 'u1',
        confirmedAt: t5,
      );

      final memberJoin = GroupActivity(
        id: GroupActivity.documentId(GroupActivityType.memberJoined, 'tok_1'),
        groupId: 'g1',
        type: GroupActivityType.memberJoined,
        actorId: 'u3',
        recordId: 'tok_1',
        createdAt: t6,
      );

      final timeline = GroupActivity.buildTimeline(
        recordedActivities: [recordedDebtActivity, memberJoin],
        debts: [legacyDebt, newDebt],
        expenses: [legacyExpense],
        payments: [legacyPayment],
      );

      expect(timeline.length, 6);
      expect(
        timeline.map((e) => e.type).toList(),
        [
          GroupActivityType.memberJoined,
          GroupActivityType.paymentConfirmed,
          GroupActivityType.paymentRequested,
          GroupActivityType.debtAdded,
          GroupActivityType.expenseAdded,
          GroupActivityType.debtAdded,
        ],
      );

      expect(timeline[3].isBackfilled, isFalse);
      expect(timeline[5].isBackfilled, isTrue);
    });

    test(
        'same-millisecond payment confirmation sorts above request and null timestamps sort last',
        () {
      final sameTime = DateTime(2026, 12, 15, 10, 0);
      final payment = Payment(
        id: 'p1',
        groupId: 'g1',
        payerId: 'u1',
        recipientId: 'u2',
        amount: 25,
        status: 'confirmed',
        createdBy: 'u1',
        createdAt: sameTime,
        confirmedBy: 'u2',
        confirmedAt: sameTime,
      );
      final timelessDebt = Debt(
        id: 'd_old',
        groupId: 'g1',
        debtorId: 'u1',
        creditorId: 'u2',
        amount: 10,
        creatorId: 'u1',
        createdAt: null,
      );

      final timeline = GroupActivity.buildTimeline(
        debts: [timelessDebt],
        payments: [payment],
      );

      expect(timeline.length, 3);
      expect(timeline[0].type, GroupActivityType.paymentConfirmed);
      expect(timeline[1].type, GroupActivityType.paymentRequested);
      expect(timeline[2].type, GroupActivityType.debtAdded);
      expect(timeline[2].createdAt, isNull);
    });

    test('unsupported edit/delete activity types are ignored by fromMap', () {
      expect(
        GroupActivity.fromMap('a1', {
          'groupId': 'g1',
          'type': 'debt_edited',
          'actorId': 'u1',
          'recordId': 'd1',
        }),
        isNull,
      );
      expect(
        GroupActivity.fromMap('a2', {
          'groupId': 'g1',
          'type': 'debt_deleted',
          'actorId': 'u1',
          'recordId': 'd1',
        }),
        isNull,
      );
      expect(
        GroupActivity.fromMap('a3', {
          'groupId': 'g1',
          'type': 'expense_deleted',
          'actorId': 'u1',
          'recordId': 'e1',
        }),
        isNull,
      );
    });
  });

  group('Profile name formatting (no raw UIDs)', () {
    test(
        'uses first names and clean Member fallback without exposing raw UIDs, emails, or placeholders',
        () {
      const group = Group(
        id: 'g1',
        name: 'Friends',
        kind: GroupKind.shared,
        memberCount: 5,
        creatorId: 'firebase_uid_creator_12345',
        memberIds: [
          'firebase_uid_creator_12345',
          'firebase_uid_member2_67890',
          'firebase_uid_member3_abcde',
          'firebase_uid_member4_email',
          'firebase_uid_member5_placeholder',
        ],
        memberNames: {
          'firebase_uid_member2_67890': 'Nimsara Navodya',
          'firebase_uid_member4_email': 'kasun@example.com',
          'firebase_uid_member5_placeholder': 'Member 2',
        },
      );

      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member2_67890',
          group: group,
        ),
        'Nimsara',
      );

      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_creator_12345',
          group: group,
        ),
        'Member',
      );
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member3_abcde',
          group: group,
        ),
        'Member',
      );
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member4_email',
          group: group,
        ),
        'Member',
      );
      expect(
        formatMemberLabel(
          memberId: 'firebase_uid_member5_placeholder',
          group: group,
        ),
        'Member',
      );

      final unknownLabel = formatMemberLabel(
        memberId: 'xYz987654321secretUid',
        group: group,
      );
      expect(unknownLabel, 'Member');
      expect(unknownLabel.contains('xYz987'), isFalse);
    });
  });
}
