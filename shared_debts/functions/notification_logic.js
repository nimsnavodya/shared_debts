'use strict';

/**
 * Formats a numeric amount with currency code for push notification text.
 */
function formatMoney(amount, currency) {
  const num = Number(amount);
  const code = typeof currency === 'string' && currency.trim()
    ? currency.trim().toUpperCase()
    : 'LKR';
  if (!Number.isFinite(num)) return `${code} 0`;
  const rounded = Math.round(num * 100) / 100;
  const text = Number.isInteger(rounded) ? String(rounded) : rounded.toFixed(2);
  return `${code} ${text}`;
}

/**
 * Resolves a member's first name from the group's trusted memberNames map.
 */
function resolveMemberName(group, uid) {
  const names = (group && typeof group.memberNames === 'object' && group.memberNames)
    ? group.memberNames
    : {};
  const raw = typeof names[uid] === 'string' ? names[uid].trim() : '';
  if (!raw || raw === uid || raw.includes('@')) return 'A member';
  return raw;
}

function getGroupMembers(group) {
  return Array.isArray(group?.memberIds) ? group.memberIds : [];
}

function isMember(group, uid) {
  return typeof uid === 'string' && uid.length > 0 && getGroupMembers(group).includes(uid);
}

/**
 * Determines who should receive a push notification when a payment request is created.
 * Only notifies the named recipient (never the actor or unrelated group members).
 */
function resolvePaymentCreatedNotifications({ groupId, paymentId, payment, group }) {
  if (!groupId || !paymentId || !payment || !group) return null;
  if (payment.status !== 'pending') return null;

  const actorId = payment.createdBy || payment.payerId;
  const recipientId = payment.recipientId;
  if (!isMember(group, recipientId) || recipientId === actorId) return null;

  const actorName = resolveMemberName(group, payment.payerId || actorId);
  const amountText = formatMoney(payment.amount, group.currency);
  const groupName = typeof group.name === 'string' && group.name.trim()
    ? group.name.trim()
    : 'your group';

  return {
    recipientIds: [recipientId],
    title: `Payment request in ${groupName}`,
    body: `${actorName} marked a payment of ${amountText} to you. Tap to review.`,
    data: {
      type: 'payment_requested',
      groupId: String(groupId),
      paymentId: String(paymentId),
      channelId: 'sharevel_payments',
    },
  };
}

/**
 * Determines who should receive a push notification when a pending payment is
 * confirmed or cancelled. Never notifies the actor or unrelated members.
 */
function resolvePaymentUpdatedNotifications({ groupId, paymentId, before, after, group }) {
  if (!groupId || !paymentId || !before || !after || !group) return null;
  if (before.status !== 'pending') return null;

  const groupName = typeof group.name === 'string' && group.name.trim()
    ? group.name.trim()
    : 'your group';
  const amountText = formatMoney(after.amount ?? before.amount, group.currency);

  if (after.status === 'confirmed') {
    const actorId = after.confirmedBy || after.recipientId;
    const targetId = after.payerId || before.payerId;
    if (!isMember(group, targetId) || targetId === actorId) return null;

    const actorName = resolveMemberName(group, actorId);
    return {
      recipientIds: [targetId],
      title: `Payment confirmed in ${groupName}`,
      body: `${actorName} confirmed your payment of ${amountText}.`,
      data: {
        type: 'payment_confirmed',
        groupId: String(groupId),
        paymentId: String(paymentId),
        channelId: 'sharevel_payments',
      },
    };
  }

  if (after.status === 'cancelled') {
    // Do not send cancellation push when automatically cancelled due to debt deletion.
    if (after.cancelledForDebtId) return null;
    const actorId = after.cancelledBy || after.payerId;
    const targetId = after.recipientId || before.recipientId;
    if (!isMember(group, targetId) || targetId === actorId) return null;

    const actorName = resolveMemberName(group, actorId);
    return {
      recipientIds: [targetId],
      title: `Payment request cancelled in ${groupName}`,
      body: `${actorName} cancelled the payment request of ${amountText}.`,
      data: {
        type: 'payment_cancelled',
        groupId: String(groupId),
        paymentId: String(paymentId),
        channelId: 'sharevel_payments',
      },
    };
  }

  return null;
}

/**
 * Determines who should receive a push notification when a debt is added.
 * - If creditor created it -> notify debtor only.
 * - If debtor created it -> notify creditor only.
 * - If a 3rd member created it -> notify debtor and creditor (never creator or unrelated members).
 */
function resolveDebtCreatedNotifications({ groupId, debtId, debt, group }) {
  if (!groupId || !debtId || !debt || !group) return null;
  if (debt.status && debt.status !== 'open') return null;

  const actorId = debt.creatorId;
  const debtorId = debt.debtorId;
  const creditorId = debt.creditorId;

  const candidates = new Set();
  if (isMember(group, debtorId) && debtorId !== actorId) {
    candidates.add(debtorId);
  }
  if (isMember(group, creditorId) && creditorId !== actorId) {
    candidates.add(creditorId);
  }

  const recipientIds = [...candidates];
  if (recipientIds.length === 0) return null;

  const actorName = resolveMemberName(group, actorId);
  const amountText = formatMoney(debt.amount, group.currency);
  const groupName = typeof group.name === 'string' && group.name.trim()
    ? group.name.trim()
    : 'your group';
  const noteText = typeof debt.note === 'string' && debt.note.trim()
    ? ` (${debt.note.trim()})`
    : '';

  return {
    recipientIds,
    title: `New payment added in ${groupName}`,
    body: `${actorName} added ${amountText}${noteText}.`,
    data: {
      type: 'debt_added',
      groupId: String(groupId),
      debtId: String(debtId),
      channelId: 'sharevel_payments',
    },
  };
}

module.exports = {
  formatMoney,
  resolveMemberName,
  resolvePaymentCreatedNotifications,
  resolvePaymentUpdatedNotifications,
  resolveDebtCreatedNotifications,
};
