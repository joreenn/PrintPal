import { createHash, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { v2 as cloudinary } from 'cloudinary';
import { applicationDefault, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';
import { scheduleOrderNotifications } from './order-notifications.mjs';

const { FIREBASE_PROJECT_ID, CLOUDINARY_URL } = process.env;
if (!FIREBASE_PROJECT_ID || !CLOUDINARY_URL) {
  throw new Error('Set FIREBASE_PROJECT_ID and CLOUDINARY_URL in the PDF server environment.');
}

const app = initializeApp({
  credential: applicationDefault(),
  projectId: FIREBASE_PROJECT_ID,
});
const db = getFirestore(app);
const maxPdfBytes = 10_000_000;
const cloudinaryOptions = { resource_type: 'raw', type: 'authenticated' };
const uploadLifetime = 24 * 60 * 60 * 1000;
const reconcileInterval = 15 * 60 * 1000;
const pdfStorageSettings = db.doc('settings/pdfStorage');

class RequestError extends Error {
  constructor(status) {
    super(`PDF request failed with status ${status}`);
    this.status = status;
  }
}

function assetId(uid, id, generation) {
  const owner = createHash('sha256').update(uid).digest('hex');
  const file = generation ? `${id}-${generation}.pdf` : `${id}.pdf`;
  return `printpal/${FIREBASE_PROJECT_ID}/${owner}/${file}`;
}

function finished(order) {
  return ['completed', 'rejected'].includes(order.status);
}

function hasIndividualStaffGrant(snapshot) {
  return snapshot.get('individualAccount') === true;
}

async function authenticate(request) {
  const token = request.headers.authorization?.match(/^Bearer (\S+)$/i)?.[1];
  if (!token) throw new RequestError(401);
  try {
    const identity = await getAuth(app).verifyIdToken(token, true);
    return {
      uid: identity.uid,
      guest: identity.firebase.sign_in_provider === 'anonymous',
    };
  } catch {
    throw new RequestError(401);
  }
}

async function readUpload(request) {
  const format = request.headers['content-type']?.split(';')[0].trim();
  if (format !== 'application/pdf') {
    throw new RequestError(415);
  }
  if (Number(request.headers['content-length']) > maxPdfBytes) {
    throw new RequestError(413);
  }
  const chunks = [];
  let total = 0;
  for await (const chunk of request.iterator({ destroyOnReturn: false })) {
    total += chunk.length;
    if (total > maxPdfBytes) throw new RequestError(413);
    chunks.push(chunk);
  }
  const pdf = Buffer.concat(chunks, total);
  if (pdf.subarray(0, 5).toString('ascii') !== '%PDF-') {
    throw new RequestError(415);
  }
  return pdf;
}

function uploadPdf(publicId, pdf) {
  return new Promise((resolve, reject) => {
    const upload = cloudinary.uploader.upload_stream(
      { ...cloudinaryOptions, public_id: publicId, overwrite: false, timeout: 45_000 },
      (error, result) => error ? reject(error) : resolve(result),
    );
    upload.on('error', reject);
    upload.end(pdf);
  });
}

async function removePdf(publicId) {
  const { result } = await cloudinary.uploader.destroy(publicId, {
    ...cloudinaryOptions, invalidate: true, timeout: 45_000,
  });
  if (result !== 'ok' && result !== 'not found') throw new RequestError(502);
}

async function put(request, uid, id, order, receipt, staff, guestOrder) {
  if (staff && hasIndividualStaffGrant(await staff.get())) throw new RequestError(403);
  const pdf = await readUpload(request);
  const generation = randomUUID();
  const publicId = assetId(uid, id, generation);
  await db.runTransaction(async (transaction) => {
    const [existingOrder, existingReceipt, settings] =
      await transaction.getAll(order, receipt, pdfStorageSettings);
    if (settings.get('backend') !== 'cloudinary') throw new RequestError(503);
    if (existingOrder.exists || existingReceipt.exists) throw new RequestError(409);
    if (guestOrder) {
      const latestId = (await transaction.get(guestOrder)).get('orderId');
      if (latestId) {
        const latest = await transaction.get(db.collection('orders').doc(latestId));
        if (latest.exists && !finished(latest.data())) throw new RequestError(409);
      }
    }
    transaction.create(receipt, {
      ownerId: uid,
      state: 'uploading',
      generation,
      expiresAt: Timestamp.fromMillis(Date.now() + uploadLifetime),
    });
  });

  // If Cloudinary or Firestore loses the response, retain the receipt so the
  // reconciliation pass can safely clean up the asset after the upload expires.
  await uploadPdf(publicId, pdf);
  const ready = await db.runTransaction(async (transaction) => {
    const upload = (await transaction.get(receipt)).data();
    if (upload?.generation !== generation || upload.state !== 'uploading') {
      return false;
    }
    transaction.update(receipt, { state: 'ready' });
    return true;
  });
  if (!ready) {
    await removePdf(publicId);
    throw new RequestError(409);
  }
}

async function get(response, uid, id, orderRef, receipt, staff) {
  if (!staff) throw new RequestError(403);
  const order = (await orderRef.get()).data();
  if (!order || order.pdfBackend !== 'cloudinary' || order.deleting) {
    throw new RequestError(404);
  }
  if (order.ownerId !== uid && !hasIndividualStaffGrant(await staff.get())) {
    throw new RequestError(403);
  }
  const upload = (await receipt.get()).data();
  if (upload?.state !== 'ready' || upload.ownerId !== order.ownerId) {
    throw new RequestError(404);
  }
  // Download through Cloudinary's authenticated API and return only PDF bytes.
  const url = cloudinary.utils.private_download_url(
    assetId(order.ownerId, id, upload.generation),
    null, // Raw assets include the extension in their public ID.
    { ...cloudinaryOptions, expires_at: Math.floor(Date.now() / 1000) + 60 },
  );
  const file = await fetch(url, { signal: AbortSignal.timeout(45_000) });
  if (!file.ok || !file.body) throw new RequestError(file.status === 404 ? 404 : 502);
  response.writeHead(200, { 'Content-Type': 'application/pdf' });
  await pipeline(Readable.fromWeb(file.body), response);
}

async function remove(uid, id, orderRef, receipt, staff) {
  const upload = await db.runTransaction(async (transaction) => {
    const [orderSnapshot, receiptSnapshot] = await transaction.getAll(orderRef, receipt);
    const order = orderSnapshot.data();
    const upload = receiptSnapshot.data();
    if (order) {
      if (!staff || !hasIndividualStaffGrant(await transaction.get(staff)) ||
          order.pdfBackend !== 'cloudinary' || !order.deleting || !finished(order) ||
          (upload && upload.ownerId !== order.ownerId)) {
        throw new RequestError(403);
      }
    } else if (upload && (upload.ownerId !== uid || upload.state === 'uploading')) {
      throw new RequestError(403);
    }
    if (!upload) return null;
    // Changing the receipt blocks a simultaneous Firestore order creation.
    transaction.update(receipt, { state: 'deleting' });
    return upload;
  });
  if (upload) await finishRemoval(id, receipt, upload);
}

async function finishRemoval(id, receipt, upload) {
  await removePdf(assetId(upload.ownerId, id, upload.generation));
  await db.runTransaction(async (transaction) => {
    const current = (await transaction.get(receipt)).data();
    if (current?.state === 'deleting' && current.ownerId === upload.ownerId &&
        current.generation === upload.generation) {
      transaction.delete(receipt);
    }
  });
}

async function reconcileUploads() {
  const now = Timestamp.now();
  const { docs } = await db.collection('pdfUploads')
    .where('expiresAt', '<=', now)
    .limit(25)
    .get();

  for (const { id, ref } of docs) {
    try {
      const order = db.collection('orders').doc(id);
      const upload = await db.runTransaction(async (transaction) => {
        const [orderSnapshot, receipt] = await transaction.getAll(order, ref);
        const current = receipt.data();
        if (!current?.expiresAt || current.expiresAt.toMillis() > now.toMillis()) {
          return null;
        }
        const orderData = orderSnapshot.data();
        if (orderData?.pdfBackend === 'cloudinary' && orderData.ownerId === current.ownerId) {
          transaction.update(ref, { expiresAt: FieldValue.delete() });
          return null;
        }
        transaction.update(ref, { state: 'deleting' });
        return current;
      });
      if (upload) await finishRemoval(id, ref, upload);
    } catch {
      console.error('An expired PDF upload could not be cleaned up. It will be retried.');
    }
  }
}

async function scheduleReconciliation() {
  try {
    await reconcileUploads();
  } catch {
    console.error('Could not check for expired PDF uploads.');
  } finally {
    setTimeout(scheduleReconciliation, reconcileInterval).unref();
  }
}

const server = createServer({ requestTimeout: 60_000 }, async (request, response) => {
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('X-Content-Type-Options', 'nosniff');
  try {
    const id = request.url?.match(/^\/pdfs\/(PP-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{8})$/)?.[1];
    if (!id) throw new RequestError(404);
    if (!['GET', 'PUT', 'DELETE'].includes(request.method)) throw new RequestError(405);
    const { uid, guest } = await authenticate(request);
    const order = db.collection('orders').doc(id);
    const receipt = db.collection('pdfUploads').doc(id);
    const staff = guest ? null : db.collection('staff').doc(uid);
    if (request.method === 'GET') {
      await get(response, uid, id, order, receipt, staff);
      return;
    }
    if (request.method === 'PUT') {
      const guestOrder = guest ? db.collection('guestOrders').doc(uid) : null;
      await put(request, uid, id, order, receipt, staff, guestOrder);
    }
    else await remove(uid, id, order, receipt, staff);
    response.writeHead(204).end();
  } catch (error) {
    if (response.headersSent) {
      response.destroy();
      return;
    }
    const status = error instanceof RequestError ? error.status : 502;
    if (status >= 500) console.error('The PDF service could not complete a request.');
    response.writeHead(status, { 'Connection': 'close' }).end();
  }
});

const port = Number(process.env.PORT || 8787);
const host = process.env.HOST || '127.0.0.1';
server.listen(port, host, () => {
  console.log(`PrintPal PDF server listening on ${host}:${port}`);
  void scheduleReconciliation();
  if (!process.env.FIRESTORE_EMULATOR_HOST) {
    void scheduleOrderNotifications(db, getMessaging(app));
  }
});
