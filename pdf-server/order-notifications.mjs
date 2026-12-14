import { randomUUID } from 'node:crypto';
import { Timestamp } from 'firebase-admin/firestore';

const pollInterval = 30_000;
const deliveryLease = 5 * 60_000;
const notificationLifetime = 24 * 60 * 60_000;
const maxAttempts = 8;
const maxSupersededPriceNotices = 100;
const invalidRegistrations = new Set([
  'messaging/invalid-registration-token',
  'messaging/registration-token-not-registered',
]);

const messages = {
  readyForPickup: 'Your print order is ready for pickup.',
  priceApproval: 'Review the updated price for your print order.',
  pickupChanged: 'The shop changed your pickup time.',
};

function appliesToOrder(notice, order, guestOrder) {
  if (!order || order.ownerId !== notice.ownerId || order.deleting ||
      ['completed', 'rejected'].includes(order.status) ||
      (guestOrder && guestOrder.orderId !== notice.orderId)) {
    return false;
  }
  switch (notice.kind) {
    case 'readyForPickup':
      return order.status === 'readyForPickup';
    case 'priceApproval':
      return ['pending', 'accepted'].includes(order.status) &&
        order.revisionApproved === false && order.revisedTotal === notice.value;
    case 'pickupChanged':
      return order.confirmedPickup === notice.value;
    default:
      return false;
  }
}

async function coalescePriceNotices(db, transaction, ref, orderId) {
  const queued = await transaction.get(
    db.collection('orderNotifications').where('orderId', '==', orderId),
  );
  const priceNotices = queued.docs.filter(entry => entry.get('kind') === 'priceApproval');
  if (priceNotices.length < 2) return true;

  const order = (await transaction.get(db.collection('orders').doc(orderId))).data();
  const rank = entry => {
    if (entry.id === order?.notificationId) return 2;
    return Number(entry.get('value') === order?.revisedTotal);
  };
  priceNotices.sort((a, b) => {
    const aTime = a.get('createdAt');
    const bTime = b.get('createdAt');
    return bTime.seconds - aTime.seconds || bTime.nanoseconds - aTime.nanoseconds ||
      rank(b) - rank(a) || a.id.localeCompare(b.id);
  });
  const [latest, ...superseded] = priceNotices;
  if (latest.id !== ref.id) {
    transaction.delete(ref);
    return false;
  }

  // Retire older retries before the latest notice can be sent and removed.
  for (const older of superseded.slice(0, maxSupersededPriceNotices)) {
    transaction.delete(older.ref);
  }
  return superseded.length <= maxSupersededPriceNotices;
}

async function claim(db, ref, lease) {
  return db.runTransaction(async transaction => {
    const notice = (await transaction.get(ref)).data();
    const now = Date.now();
    if (!notice || notice.sendAfter.toMillis() > now) return null;
    if (notice.kind === 'priceApproval' &&
        !await coalescePriceNotices(db, transaction, ref, notice.orderId)) return null;
    const attempts = (notice.attempts ?? 0) + 1;
    transaction.update(ref, {
      lease,
      attempts,
      sendAfter: Timestamp.fromMillis(now + deliveryLease),
    });
    return { ...notice, attempts };
  });
}

async function finish(db, ref, lease, retry) {
  await db.runTransaction(async transaction => {
    const current = (await transaction.get(ref)).data();
    if (current?.lease !== lease) return;
    if (retry) transaction.update(ref, retry);
    else transaction.delete(ref);
  });
}

async function sendNotice(db, messaging, ref, lease, notice) {
  const [claimed, order, guestOrder] = await db.getAll(
    ref,
    db.collection('orders').doc(notice.orderId),
    db.collection('guestOrders').doc(notice.ownerId),
  );
  if (claimed.get('lease') !== lease ||
      !appliesToOrder(notice, order.data(), guestOrder.data())) return [];

  const registry = await db.collection('notificationDevices')
    .where('ownerId', '==', notice.ownerId)
    .get();
  const retryOnly = notice.retryDevices ? new Set(notice.retryDevices) : null;
  const devices = registry.docs.filter(device => !retryOnly || retryOnly.has(device.id));
  const retryDevices = [];
  for (let start = 0; start < devices.length; start += 500) {
    const batch = devices.slice(start, start + 500);
    const fids = batch.map(device => device.id);
    let result;
    try {
      result = await messaging.sendEachForMulticast({
        fids,
        notification: { title: 'PrintPal', body: messages[notice.kind] },
        data: {
          type: 'printpalOrderUpdate',
          notificationId: ref.id,
          orderId: notice.orderId,
          ownerId: notice.ownerId,
          kind: notice.kind,
        },
        android: {
          priority: 'high',
          ttl: 6 * 60 * 60_000,
          notification: { channelId: 'order_updates', tag: ref.id },
        },
      });
    } catch {
      retryDevices.push(...fids);
      continue;
    }
    for (const [index, response] of result.responses.entries()) {
      if (response.success) continue;
      const device = batch[index];
      if (invalidRegistrations.has(response.error?.code)) {
        // A device may have re-registered while this notification was being sent.
        await device.ref.delete({ lastUpdateTime: device.updateTime }).catch(() => {});
      } else {
        retryDevices.push(device.id);
      }
    }
  }
  return retryDevices;
}

export async function deliverOrderNotifications(db, messaging) {
  const pending = await db.collection('orderNotifications')
    .where('sendAfter', '<=', Timestamp.now())
    .limit(25)
    .get();
  for (const { ref } of pending.docs) {
    try {
      const lease = randomUUID();
      const notice = await claim(db, ref, lease);
      if (!notice) continue;
      const age = Date.now() - notice.createdAt.toMillis();
      if (age >= notificationLifetime || notice.attempts > maxAttempts) {
        await finish(db, ref, lease, null);
        continue;
      }
      let retryDevices;
      try {
        retryDevices = await sendNotice(db, messaging, ref, lease, notice);
      } catch {
        // Re-check the order and its registered devices on the next attempt.
        retryDevices = notice.retryDevices ?? null;
      }
      const shouldRetry = retryDevices == null || retryDevices.length > 0;
      if (shouldRetry && notice.attempts < maxAttempts) {
        const delay = Math.min(pollInterval * 2 ** notice.attempts, 15 * 60_000);
        await finish(db, ref, lease, {
          retryDevices,
          sendAfter: Timestamp.fromMillis(Date.now() + delay),
        });
      } else {
        if (shouldRetry) console.error('PrintPal could not deliver an order notification.');
        await finish(db, ref, lease, null);
      }
    } catch {
      console.error('PrintPal could not process an order notification. It will be retried.');
    }
  }
}

export async function scheduleOrderNotifications(db, messaging) {
  try {
    await deliverOrderNotifications(db, messaging);
  } catch {
    console.error('PrintPal could not check for order notifications.');
  } finally {
    setTimeout(() => void scheduleOrderNotifications(db, messaging), pollInterval).unref();
  }
}
