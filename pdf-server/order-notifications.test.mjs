import assert from 'node:assert/strict';
import test from 'node:test';

import { deleteApp, initializeApp } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';

import { deliverOrderNotifications } from './order-notifications.mjs';

test('the worker sends only the latest price alert and keeps pickup alerts', async (t) => {
  assert.match(
    process.env.FIRESTORE_EMULATOR_HOST ?? '',
    /^127\.0\.0\.1:\d+$/,
    'Run this test with the local Firestore emulator.',
  );
  const app = initializeApp({ projectId: 'demo-printpal-notifications' });
  const db = getFirestore(app);
  t.after(async () => {
    await db.terminate();
    await deleteApp(app);
  });

  const now = Date.now();
  const retryAt = Timestamp.fromMillis(now + 5 * 60_000);
  const batch = db.batch();
  const pickup = '2026-12-14T10:30:00.000Z';
  const stageOrder = (orderId, ownerId, deviceId, latestId, extras = {}) => {
    batch.set(db.doc(`orders/${orderId}`), {
      ownerId, status: 'accepted', revisedTotal: 60, revisionApproved: false,
      notificationId: latestId, ...extras,
    });
    batch.set(db.doc(`notificationDevices/${deviceId}`), { ownerId });
  };
  const stageNotice = (id, orderId, ownerId, kind, value, offset, delayed) => {
    const createdAt = Timestamp.fromMillis(now - 10_000 + offset * 1000);
    batch.set(db.doc(`orderNotifications/${id}`), {
      orderId, ownerId, kind, value, createdAt, sendAfter: delayed ? retryAt : createdAt,
    });
  };

  const orderId = 'PP-23456789';
  const ownerId = 'test-customer';
  const latestPriceId = 'PriceFixture00000005';
  const pickupId = 'PickUpFixture0000001';
  stageOrder(orderId, ownerId, 'FixtureDevice000000001', pickupId, { confirmedPickup: pickup });
  stageNotice('PriceFixture00000001', orderId, ownerId, 'priceApproval', 60, 0, false);
  stageNotice('PriceFixture00000002', orderId, ownerId, 'priceApproval', 80, 1, false);
  stageNotice('PriceFixture00000003', orderId, ownerId, 'priceApproval', 60, 2, true);
  stageNotice('PriceFixture00000004', orderId, ownerId, 'priceApproval', 80, 3, false);
  stageNotice(latestPriceId, orderId, ownerId, 'priceApproval', 60, 4, false);
  stageNotice(pickupId, orderId, ownerId, 'pickupChanged', pickup, 5, false);

  const delayedOrderId = 'PP-ABCDEFGH';
  const delayedOwnerId = 'another-test-customer';
  const delayedPriceId = 'PriceFixture00000008';
  stageOrder(delayedOrderId, delayedOwnerId, 'FixtureDevice000000002', delayedPriceId);
  stageNotice('PriceFixture00000006', delayedOrderId, delayedOwnerId, 'priceApproval', 60, 0, false);
  stageNotice('PriceFixture00000007', delayedOrderId, delayedOwnerId, 'priceApproval', 80, 1, false);
  stageNotice(delayedPriceId, delayedOrderId, delayedOwnerId, 'priceApproval', 60, 2, true);
  await batch.commit();

  const delivered = [];
  const messaging = {
    async sendEachForMulticast(message) {
      delivered.push(message.data.notificationId);
      return { responses: message.fids.map(() => ({ success: true })) };
    },
  };
  await deliverOrderNotifications(db, messaging);
  assert.deepEqual(delivered.sort(), [pickupId, latestPriceId].sort());
  const queue = db.collection('orderNotifications');
  assert.deepEqual((await queue.get()).docs.map(doc => doc.id), [delayedPriceId]);

  await queue.doc(delayedPriceId).update({ sendAfter: Timestamp.now() });
  delivered.length = 0;
  await deliverOrderNotifications(db, messaging);
  assert.deepEqual(delivered, [delayedPriceId]);
  assert.equal((await queue.get()).empty, true);
});
