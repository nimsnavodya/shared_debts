import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/activity/models/group_activity.dart';
import 'package:shared_debts/features/debts/models/debt.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/groups/models/group.dart';
import 'package:shared_debts/features/personal_debts/models/debt_offset_request.dart';
import 'package:shared_debts/features/personal_debts/utils/debt_offset_calculator.dart';

Future<({GroupService service, Group g1, Group g2, Group privateGroup})>
    _seedThreePersonCircle() async {
  final service = GroupService();

  final g1 = await service.createGroup(
    name: 'Ella Trip',
    kind: GroupKind.trip,
    creatorId: 'uid_ahas',
    creatorName: 'Ahas Gawwa',
    currency: 'LKR',
  );
  final t1b =
      await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1b, 'uid_nimsara', userName: 'Nimsara Navodya');
  final t1c =
      await service.createInvitation(groupId: g1.id, creatorId: 'uid_ahas');
  await service.joinGroupWithToken(t1c, 'uid_pramod', userName: 'Pramod Perera');

  final g2 = await service.createGroup(
    name: 'Hostel',
    kind: GroupKind.shared,
    creatorId: 'uid_nimsara',
    creatorName: 'Nimsara Navodya',
    currency: 'LKR',
  );
  final t2a =
      await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2a, 'uid_ahas', userName: 'Ahas Gawwa');
  final t2c =
      await service.createInvitation(groupId: g2.id, creatorId: 'uid_nimsara');
  await service.joinGroupWithToken(t2c, 'uid_pramod', userName: 'Pramod Perera');

  final privateGroup = await service.createGroup(
    name: 'Pair Secret',
    kind: GroupKind.shared,
    creatorId: 'uid_ahas',
    creatorName: 'Ahas Gawwa',
    currency: 'LKR',
  );
  final t3 = await service.createInvitation(
    groupId: privateGroup.id,
    creatorId: 'uid_ahas',
  );
  await service.joinGroupWithToken(t3, 'uid_nimsara', userName: 'Nimsara Navodya');

  await service.addDebt(
    groupId: g1.id,
    debtorId: 'uid_ahas',
    creditorId: 'uid_nimsara',
    amount: 100,
    note: 'Taxi',
    creatorId: 'uid_nimsara',
  );
  await service.addDebt(
    groupId: g2.id,
    debtorId: 'uid_nimsara',
    creditorId: 'uid_pramod',
    amount: 80,
    note: 'Lunch',
    creatorId: 'uid_pramod',
  );
  await service.addDebt(
    groupId: g1.id,
    debtorId: 'uid_pramod',
    creditorId: 'uid_ahas',
    amount: 70,
    note: 'Tickets',
    creatorId: 'uid_ahas',
  );

  await service.addDebt(
    groupId: privateGroup.id,
    debtorId: 'uid_nimsara',
    creditorId: 'uid_ahas',
    amount: 500,
    creatorId: 'uid_ahas',
  );

  return (service: service, g1: g1, g2: g2, privateGroup: privateGroup);
}

void main() {
  group('GroupService Debt Offset lifecycle', () {
    test(
        'send -> first accept keeps debts unchanged -> final accept atomically offsets debts and writes activity',
        () async {
      final setup = await _seedThreePersonCircle();
      final service = setup.service;

      final proposals = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
          setup.privateGroup.id:
              service.getInitialDebts(setup.privateGroup.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
          setup.privateGroup.id:
              service.getInitialPayments(setup.privateGroup.id)!,
        },
      );
      expect(proposals.length, 1);

      final req = await service.createDebtOffsetRequest(
        proposal: proposals.single,
        requesterId: 'uid_ahas',
      );
      expect(req.status, DebtOffsetStatus.pending);
      expect(req.approvals, {
        'uid_ahas': 'accepted',
        'uid_nimsara': 'pending',
        'uid_pramod': 'pending',
      });
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      final res1 = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_nimsara',
        accept: true,
      );
      expect(res1.outcome, DebtOffsetActionOutcome.acceptedPending);
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      final res2 = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_pramod',
        accept: true,
      );
      expect(res2.outcome, DebtOffsetActionOutcome.applied);

      final g1Debts = service.getInitialDebts(setup.g1.id)!;
      final dAB = g1Debts.firstWhere((d) => d.debtorId == 'uid_ahas');
      final dCA = g1Debts.firstWhere((d) => d.debtorId == 'uid_pramod');
      expect(dAB.amount, 100.0);
      expect(dAB.offsetAmount, 70.0);
      expect(dAB.effectiveOpenAmount, 30.0);
      expect(dAB.status, 'open');

      expect(dCA.amount, 70.0);
      expect(dCA.offsetAmount, 70.0);
      expect(dCA.effectiveOpenAmount, 0.0);
      expect(dCA.status, 'settled_by_offset');
      expect(dCA.settledBy, 'debt_offset');

      final g2Debts = service.getInitialDebts(setup.g2.id)!;
      final dBC = g2Debts.single;
      expect(dBC.amount, 80.0);
      expect(dBC.offsetAmount, 70.0);
      expect(dBC.effectiveOpenAmount, 10.0);
      expect(dBC.status, 'open');

      final latestG1 = service.getInitialGroup(setup.g1.id)!;
      final g1Balances = Debt.calculateBalances(latestG1.memberIds, g1Debts);
      expect(g1Balances['uid_ahas'], -30.0);
      expect(g1Balances['uid_nimsara'], 30.0);
      expect(g1Balances['uid_pramod'], 0.0);

      final g1Acts =
          service.getInitialActivities(setup.g1.id, userId: 'uid_ahas')!;
      final g2Acts =
          service.getInitialActivities(setup.g2.id, userId: 'uid_ahas')!;
      expect(
        g1Acts.where((a) => a.type == GroupActivityType.debtOffset),
        hasLength(1),
      );
      expect(
        g2Acts.where((a) => a.type == GroupActivityType.debtOffset),
        hasLength(1),
      );

      expect(
        service.getInitialDebts(setup.privateGroup.id)!.single.offsetAmount,
        0.0,
      );
    });

    test(
        'marks request outdated and leaves debts unchanged if an affected debt receives a confirmed payment while pending',
        () async {
      final setup = await _seedThreePersonCircle();
      final service = setup.service;

      final proposal = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
        },
      ).single;

      final req = await service.createDebtOffsetRequest(
        proposal: proposal,
        requesterId: 'uid_ahas',
      );

      final payment = await service.requestPayment(
        groupId: setup.g1.id,
        payerId: 'uid_pramod',
        recipientId: 'uid_ahas',
        amount: 20,
      );
      await service.confirmPayment(
        groupId: setup.g1.id,
        paymentId: payment.id,
        userId: 'uid_ahas',
      );

      final result = await service.respondToDebtOffsetRequest(
        requestId: req.id,
        userId: 'uid_nimsara',
        accept: true,
      );
      expect(result.outcome, DebtOffsetActionOutcome.outdated);
      expect(result.message.toLowerCase(), contains('out of date'));
      expect(
        service.getInitialDebts(setup.g1.id)!.every((d) => !d.hasOffset),
        isTrue,
      );

      final recalculated = findCircularOffsetProposals(
        currentUserId: 'uid_ahas',
        focusOtherUserId: 'uid_nimsara',
        allGroups: service.getInitialGroups('uid_ahas')!,
        debtsByGroup: {
          setup.g1.id: service.getInitialDebts(setup.g1.id)!,
          setup.g2.id: service.getInitialDebts(setup.g2.id)!,
        },
        paymentsByGroup: {
          setup.g1.id: service.getInitialPayments(setup.g1.id)!,
          setup.g2.id: service.getInitialPayments(setup.g2.id)!,
        },
        pendingRequests: service.getInitialDebtOffsetRequests('uid_ahas')!,
      );
      expect(recalculated.single.offsetAmount, 50.0);
    });
  });
}
