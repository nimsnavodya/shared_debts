import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  resolvePaymentCreatedNotifications,
  resolvePaymentUpdatedNotifications,
  resolveDebtCreatedNotifications,
} = require('../notification_logic.js');

const group = {
  name: 'Ella Trip',
  currency: 'LKR',
  memberIds: ['alice', 'bob', 'carol'],
  memberNames: {
    alice: 'Alice',
    bob: 'Bob',
    carol: 'Carol',
  },
};

describe('Cloud Functions notification recipient resolution', () => {
  it('notifies only the named recipient when a payment request is sent', () => {
    const result = resolvePaymentCreatedNotifications({
      groupId: 'g1',
      paymentId: 'p1',
      group,
      payment: {
        status: 'pending',
        payerId: 'bob',
        recipientId: 'alice',
        createdBy: 'bob',
        amount: 500,
      },
    });

    assert.ok(result);
    assert.deepEqual(result.recipientIds, ['alice']);
    assert.equal(result.data.type, 'payment_requested');
    assert.equal(result.data.groupId, 'g1');
    assert.equal(result.data.paymentId, 'p1');
    assert.ok(!result.recipientIds.includes('bob'));
    assert.ok(!result.recipientIds.includes('carol'));
    assert.ok(result.body.includes('LKR 500'));
  });

  it('never notifies when recipient is actor or not in group', () => {
    assert.equal(
      resolvePaymentCreatedNotifications({
        groupId: 'g1',
        paymentId: 'p1',
        group,
        payment: { status: 'pending', payerId: 'alice', recipientId: 'alice', createdBy: 'alice', amount: 100 },
      }),
      null
    );
    assert.equal(
      resolvePaymentCreatedNotifications({
        groupId: 'g1',
        paymentId: 'p1',
        group,
        payment: { status: 'pending', payerId: 'bob', recipientId: 'outsider', createdBy: 'bob', amount: 100 },
      }),
      null
    );
  });

  it('notifies only payer on confirmation and only recipient on manual cancellation', () => {
    const confirmed = resolvePaymentUpdatedNotifications({
      groupId: 'g1',
      paymentId: 'p1',
      group,
      before: { status: 'pending', payerId: 'bob', recipientId: 'alice', amount: 500 },
      after: { status: 'confirmed', payerId: 'bob', recipientId: 'alice', confirmedBy: 'alice', amount: 500 },
    });
    assert.deepEqual(confirmed.recipientIds, ['bob']);
    assert.equal(confirmed.data.type, 'payment_confirmed');

    const cancelled = resolvePaymentUpdatedNotifications({
      groupId: 'g1',
      paymentId: 'p1',
      group,
      before: { status: 'pending', payerId: 'bob', recipientId: 'alice', amount: 500 },
      after: { status: 'cancelled', payerId: 'bob', recipientId: 'alice', cancelledBy: 'bob', amount: 500 },
    });
    assert.deepEqual(cancelled.recipientIds, ['alice']);
    assert.equal(cancelled.data.type, 'payment_cancelled');

    const cancelledForDebt = resolvePaymentUpdatedNotifications({
      groupId: 'g1',
      paymentId: 'p1',
      group,
      before: { status: 'pending', payerId: 'bob', recipientId: 'alice', amount: 500 },
      after: {
        status: 'cancelled',
        payerId: 'bob',
        recipientId: 'alice',
        cancelledBy: 'alice',
        cancelledForDebtId: 'd1',
        amount: 500,
      },
    });
    assert.equal(cancelledForDebt, null);
  });

  it('notifies only relevant non-actor member(s) when a debt is added', () => {
    const byCreditor = resolveDebtCreatedNotifications({
      groupId: 'g1',
      debtId: 'd1',
      group,
      debt: { status: 'open', creatorId: 'alice', debtorId: 'bob', creditorId: 'alice', amount: 250, note: 'Dinner' },
    });
    assert.deepEqual(byCreditor.recipientIds, ['bob']);
    assert.equal(byCreditor.data.debtId, 'd1');

    const byDebtor = resolveDebtCreatedNotifications({
      groupId: 'g1',
      debtId: 'd2',
      group,
      debt: { status: 'open', creatorId: 'bob', debtorId: 'bob', creditorId: 'alice', amount: 250 },
    });
    assert.deepEqual(byDebtor.recipientIds, ['alice']);

    const byThird = resolveDebtCreatedNotifications({
      groupId: 'g1',
      debtId: 'd3',
      group: { ...group, memberIds: ['alice', 'bob', 'carol', 'dave'] },
      debt: { status: 'open', creatorId: 'carol', debtorId: 'bob', creditorId: 'alice', amount: 300 },
    });
    assert.deepEqual(byThird.recipientIds.sort(), ['alice', 'bob']);
    assert.ok(!byThird.recipientIds.includes('carol'));
    assert.ok(!byThird.recipientIds.includes('dave'));
  });
});
