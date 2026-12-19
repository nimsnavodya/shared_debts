'use strict';

const admin = require('firebase-admin');
const { onDocumentCreated, onDocumentUpdated } = require('firebase-functions/v2/firestore');
const {
  resolvePaymentCreatedNotifications,
  resolvePaymentUpdatedNotifications,
  resolveDebtCreatedNotifications,
} = require('./notification_logic');

admin.initializeApp();
const db = admin.firestore();

const INVALID_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

async function sendToRecipients(payload) {
  if (!payload || !Array.isArray(payload.recipientIds) || payload.recipientIds.length === 0) {
    return;
  }

  const tokenEntries = [];
  for (const uid of payload.recipientIds) {
    const snap = await db.collection('users').doc(uid).collection('deviceTokens').get();
    for (const doc of snap.docs) {
      const token = doc.data()?.token;
      if (typeof token === 'string' && token.length >= 10) {
        tokenEntries.push({ ref: doc.ref, token });
      }
    }
  }

  if (tokenEntries.length === 0) return;

  // Send in chunks of 500 (FCM multicast limit).
  for (let i = 0; i < tokenEntries.length; i += 500) {
    const chunk = tokenEntries.slice(i, i + 500);
    const response = await admin.messaging().sendEachForMulticast({
      tokens: chunk.map((e) => e.token),
      notification: {
        title: payload.title,
        body: payload.body,
      },
      data: payload.data,
      android: {
        priority: 'high',
        notification: {
          channelId: 'sharevel_payments',
          priority: 'high',
          defaultSound: true,
        },
      },
    });

    const staleDeletes = [];
    response.responses.forEach((res, idx) => {
      if (!res.success && INVALID_TOKEN_CODES.has(res.error?.code)) {
        staleDeletes.push(chunk[idx].ref.delete().catch(() => {}));
      }
    });
    if (staleDeletes.length > 0) {
      await Promise.all(staleDeletes);
    }
  }
}

exports.onPaymentCreated = onDocumentCreated(
  'groups/{groupId}/payments/{paymentId}',
  async (event) => {
    const payment = event.data?.data();
    if (!payment) return;
    const { groupId, paymentId } = event.params;
    const groupSnap = await db.collection('groups').doc(groupId).get();
    if (!groupSnap.exists) return;

    const payload = resolvePaymentCreatedNotifications({
      groupId,
      paymentId,
      payment,
      group: groupSnap.data(),
    });
    await sendToRecipients(payload);
  }
);

exports.onPaymentUpdated = onDocumentUpdated(
  'groups/{groupId}/payments/{paymentId}',
  async (event) => {
    const before = event.data?.before?.data();
    const after = event.data?.after?.data();
    if (!before || !after) return;
    const { groupId, paymentId } = event.params;
    const groupSnap = await db.collection('groups').doc(groupId).get();
    if (!groupSnap.exists) return;

    const payload = resolvePaymentUpdatedNotifications({
      groupId,
      paymentId,
      before,
      after,
      group: groupSnap.data(),
    });
    await sendToRecipients(payload);
  }
);

exports.onDebtCreated = onDocumentCreated(
  'groups/{groupId}/debts/{debtId}',
  async (event) => {
    const debt = event.data?.data();
    if (!debt) return;
    const { groupId, debtId } = event.params;
    const groupSnap = await db.collection('groups').doc(groupId).get();
    if (!groupSnap.exists) return;

    const payload = resolveDebtCreatedNotifications({
      groupId,
      debtId,
      debt,
      group: groupSnap.data(),
    });
    await sendToRecipients(payload);
  }
);
