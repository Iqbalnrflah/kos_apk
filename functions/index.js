/**
 * Cloud Functions KostPay
 *
 *  A) MIDTRANS
 *     - buatPembayaran : dipanggil aplikasi, membuat transaksi Snap di Midtrans
 *     - midtransNotif  : webhook dari Midtrans, mencatat pembayaran bila LUNAS
 *
 *  B) NOTIFIKASI (FCM)
 *     - notifPembayaran   : pembayaran masuk -> pemilik
 *     - notifPesanLaporan : keluhan / balasan chat
 *
 * Server key Midtrans disimpan sebagai secret (BUKAN di kode / aplikasi):
 *   firebase functions:secrets:set MIDTRANS_SERVER_KEY
 */

const crypto = require('crypto');
const logger = require('firebase-functions/logger');
const { onCall, onRequest, HttpsError } = require('firebase-functions/v2/https');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { setGlobalOptions } = require('firebase-functions/v2');
const { defineSecret } = require('firebase-functions/params');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');

// GANTI region sesuai lokasi database Firestore-mu
// (Firebase Console > Firestore Database > lihat "Location").
// Contoh: 'asia-southeast2' (Jakarta), 'us-central1', 'asia-southeast1'.
// Region yang sama harus dipakai di aplikasi Flutter (detail_tagihan.dart).
setGlobalOptions({ region: 'asia-southeast2', maxInstances: 5 });

initializeApp();
const db = getFirestore();

const MIDTRANS_SERVER_KEY = defineSecret('MIDTRANS_SERVER_KEY');
const MIDTRANS_SIGNATURE_SECRET_KEY = defineSecret(
  'MIDTRANS_SIGNATURE_SECRET_KEY'
);

const rp = (n) => 'Rp.' + Number(n || 0).toLocaleString('id-ID');
const potong = (t, n) => {
  const s = String(t || '');
  return s.length > n ? s.slice(0, n) + '…' : s;
};

// ============================================================
// A) MIDTRANS
// ============================================================

// Server key sandbox diawali "SB-", production tidak.
function snapUrl(serverKey) {
  return serverKey.startsWith('SB-')
    ? 'https://app.sandbox.midtrans.com/snap/v1/transactions'
    : 'https://app.midtrans.com/snap/v1/transactions';
}

// Nama metode untuk riwayat pembayaran.
function namaMetode(n) {
  const tipe = n.payment_type;
  if (tipe === 'qris') return 'QRIS';
  if (tipe === 'gopay') return 'E-Wallet - GoPay';
  if (tipe === 'shopeepay') return 'E-Wallet - ShopeePay';
  if (tipe === 'bank_transfer') {
    const bank = (n.va_numbers && n.va_numbers[0] && n.va_numbers[0].bank) || n.bank || '';
    return bank ? `Transfer Bank - ${String(bank).toUpperCase()}` : 'Transfer Bank';
  }
  if (tipe === 'echannel') return 'Transfer Bank - Mandiri';
  if (tipe === 'credit_card') return 'Kartu Kredit';
  if (tipe === 'cstore') return 'Gerai';
  return tipe || 'Midtrans';
}

// ------------------------------------------------------------
// 1) Membuat transaksi (dipanggil dari aplikasi penghuni)
//    Input : { kosId, kamarId, jumlah }
//    Output: { orderId, redirectUrl }
// ------------------------------------------------------------
exports.buatPembayaran = onCall({ secrets: [MIDTRANS_SERVER_KEY] }, async (request) => {
  if (!request.auth) {
    throw new HttpsError('unauthenticated', 'Silakan login terlebih dahulu.');
  }
  const uid = request.auth.uid;

  const { kosId, kamarId } = request.data || {};
  const jumlah = Math.round(Number(request.data && request.data.jumlah));
  if (!kosId || !kamarId || !jumlah || jumlah <= 0) {
    throw new HttpsError('invalid-argument', 'Data pembayaran tidak lengkap.');
  }

  // Tagihan dibaca dari server, bukan dari aplikasi.
  const kamarSnap = await db.collection('kost').doc(kosId).collection('kamar').doc(kamarId).get();
  const kamar = kamarSnap.data();
  if (!kamar || kamar.penghuniId !== uid) {
    throw new HttpsError('permission-denied', 'Kamar ini bukan milik Anda.');
  }

  const harga = Number(kamar.harga) || 0;
  const sisa = Number(kamar.sisa_tagihan) || 0;
  const total = sisa > 0 ? sisa : harga;
  if (total <= 0) throw new HttpsError('failed-precondition', 'Tidak ada tagihan.');
  if (jumlah > total) {
    throw new HttpsError('invalid-argument', 'Jumlah bayar melebihi total tagihan.');
  }

  const kost = (await db.collection('kost').doc(kosId).get()).data() || {};
  const noKamar = String(kamar.No_Kamar || '-');
  const namaKos = kost.nama_kos || kamar.nama_kos || 'Kost';
  const orderId = `KOSPAY-${kamarId}-${Date.now()}`.slice(0, 50);

  const serverKey = MIDTRANS_SERVER_KEY.value();
  const res = await fetch(snapUrl(serverKey), {
    method: 'POST',
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json',
      Authorization: 'Basic ' + Buffer.from(serverKey + ':').toString('base64'),
    },
    body: JSON.stringify({
      transaction_details: { order_id: orderId, gross_amount: jumlah },
      item_details: [
        {
          id: kamarId,
          price: jumlah,
          quantity: 1,
          name: `Sewa ${namaKos} Kamar ${noKamar}`.slice(0, 50),
        },
      ],
      customer_details: {
        first_name: kamar.penghuni_nama || 'Penghuni',
        phone: kamar.penghuni_phone || '',
      },
    }),
  });

  const hasil = await res.json().catch(() => ({}));
  if (!res.ok || !hasil.redirect_url) {
    logger.error('Midtrans gagal', res.status, hasil);
    throw new HttpsError('internal', 'Gagal membuat transaksi pembayaran.');
  }

  // Simpan transaksi (status awal: pending). Hanya server yang menulis ini.
  await db.collection('transaksi').doc(orderId).set({
    userId: uid,
    ownerId: kost.owner_id || kamar.ownerId || '',
    kosId,
    kamarId,
    nama_kos: namaKos,
    nama_kamar: `Kamar ${noKamar}`,
    penghuni_nama: kamar.penghuni_nama || '',
    penghuni_phone: kamar.penghuni_phone || '',
    jumlah_bayar: jumlah,
    total_tagihan: total,
    status: 'pending',
    created_at: FieldValue.serverTimestamp(),
  });

  return { orderId, redirectUrl: hasil.redirect_url };
});

// ------------------------------------------------------------
// 2) Webhook dari Midtrans
//    Isi URL fungsi ini di Midtrans: Settings > Payment Notification URL
// ------------------------------------------------------------
exports.midtransNotif = onRequest(
  {
    secrets: [
      MIDTRANS_SERVER_KEY,
      MIDTRANS_SIGNATURE_SECRET_KEY,
    ],
  },
  async (req, res) => {
  try {
    const n = req.body || {};
    const { order_id, status_code, gross_amount, signature_key } = n;
    if (!order_id || !signature_key) return res.status(400).send('bad request');

    // Verifikasi tanda tangan: SHA512(order_id + status_code + gross_amount + server_key)
    // Verifikasi tanda tangan menggunakan Signature Secret Key.
    const seharusnya = crypto
          .createHash('sha512')
          .update(
            `${order_id}${status_code}${gross_amount}${MIDTRANS_SIGNATURE_SECRET_KEY.value()}`
          )
          .digest('hex');
        
        const signatureDiterima = Buffer.from(
          String(signature_key).toLowerCase(),
          'hex'
        );
        
        const signatureSeharusnya = Buffer.from(seharusnya, 'hex');
        
        const valid =
          signatureDiterima.length === signatureSeharusnya.length &&
          crypto.timingSafeEqual(signatureDiterima, signatureSeharusnya);
        
        if (!valid) {
          logger.warn('Signature Midtrans tidak valid', order_id);
          return res.status(403).send('invalid signature');
        }

    const ref = db.collection('transaksi').doc(order_id);
    const status = n.transaction_status;
    const lunas =
      status === 'settlement' || (status === 'capture' && n.fraud_status === 'accept');
    const gagal = ['deny', 'cancel', 'expire', 'failure'].includes(status);

    const dibayar = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      if (!snap.exists) return null; // bukan transaksi kita
      const t = snap.data();

      // Sudah diproses sebelumnya (Midtrans bisa mengirim berkali-kali).
      if (t.status === 'settlement') return null;

      // Nominal harus sama dengan yang kita buat.
      if (Math.round(Number(gross_amount)) !== t.jumlah_bayar) {
        logger.error('Nominal tidak cocok', order_id, gross_amount, t.jumlah_bayar);
        return null;
      }

      if (lunas) {
        const sisa = Math.max(0, t.total_tagihan - t.jumlah_bayar);
        const penuh = sisa === 0;

        const pembayaranRef = db.collection('pembayaran').doc(order_id);
        const kamarRef = db.collection('kost').doc(t.kosId).collection('kamar').doc(t.kamarId);

        tx.set(pembayaranRef, {
          penghuni_nama: t.penghuni_nama,
          penghuni_phone: t.penghuni_phone,
          kosId: t.kosId,
          userId: t.userId,
          ownerId: t.ownerId,
          kamarId: t.kamarId,
          nama_kos: t.nama_kos,
          nama_kamar: t.nama_kamar,
          jumlah_bayar: t.jumlah_bayar,
          total_tagihan: t.total_tagihan,
          sisa_tagihan: sisa,
          status: penuh ? 'Lunas' : 'Belum Lunas',
          metode: namaMetode(n),
          order_id,
          tanggal_bayar: FieldValue.serverTimestamp(),
        });
        tx.update(kamarRef, {
          status_pembayaran: penuh ? 'Lunas' : 'Belum Lunas',
          status_bayar: penuh ? 'lunas' : 'belum lunas',
          sisa_tagihan: sisa,
          update_at: FieldValue.serverTimestamp(),
        });
        tx.update(ref, { status: 'settlement', metode: namaMetode(n) });
        return t;
      }

      tx.update(ref, { status: gagal ? status : 'pending', metode: namaMetode(n) });
      return null;
    });

    // Beri tahu penghuni bahwa pembayarannya berhasil.
    // (Pemilik diberi tahu oleh notifPembayaran saat dokumen pembayaran dibuat.)
    if (dibayar) {
      await kirim(
        dibayar.userId,
        'Pembayaran Berhasil',
        `Pembayaran ${rp(dibayar.jumlah_bayar)} untuk ${dibayar.nama_kamar} telah diterima.`,
        { tipe: 'pembayaran' }
      );
    }

    return res.status(200).send('OK');
  } catch (e) {
    logger.error('midtransNotif error', e);
    return res.status(500).send('error'); // Midtrans akan mencoba lagi
  }
});

// ============================================================
// B) NOTIFIKASI (FCM)
// ============================================================

// Kirim notifikasi ke semua perangkat milik satu pengguna.
async function kirim(uid, judul, isi, data = {}) {
  if (!uid) return;

  const userRef = db.collection('users').doc(uid);
  const user = await userRef.get();
  const tokens = (user.data() && user.data().fcm_tokens) || [];
  if (tokens.length === 0) return;

  const hasil = await getMessaging().sendEachForMulticast({
    tokens,
    notification: { title: judul, body: isi },
    data, // semua nilai harus string
    android: { priority: 'high' },
  });

  // Buang token yang sudah tidak berlaku.
  const mati = [];
  hasil.responses.forEach((r, i) => {
    const kode = r.error && r.error.code;
    if (
      kode === 'messaging/registration-token-not-registered' ||
      kode === 'messaging/invalid-registration-token'
    ) {
      mati.push(tokens[i]);
    }
  });
  if (mati.length > 0) {
    await userRef.update({ fcm_tokens: FieldValue.arrayRemove(...mati) });
  }
}

// Pembayaran baru (dibuat oleh webhook Midtrans) -> pemilik
exports.notifPembayaran = onDocumentCreated('pembayaran/{id}', async (event) => {
  const d = event.data && event.data.data();
  if (!d || !d.ownerId) return;

  const nama = d.penghuni_nama || 'Penghuni';
  const status = String(d.status || '').toLowerCase();
  const data = { tipe: 'pembayaran' };

  if (status === 'menunggu konfirmasi') {
    return kirim(
      d.ownerId,
      'Pembayaran Tunai',
      `${nama} memilih bayar tunai ${rp(d.jumlah_bayar)}. Mohon konfirmasi.`,
      data
    );
  }
  if (status === 'lunas') {
    return kirim(
      d.ownerId,
      'Pembayaran Lunas',
      `${nama} telah membayar ${rp(d.jumlah_bayar)} (lunas).`,
      data
    );
  }
  return kirim(d.ownerId, 'Dana Masuk', `${nama} membayar ${rp(d.jumlah_bayar)}.`, data);
});

// Pesan baru di laporan masalah
exports.notifPesanLaporan = onDocumentCreated(
  'laporan/{laporanId}/pesan/{pesanId}',
  async (event) => {
    const p = event.data && event.data.data();
    if (!p) return;

    // Lewati pesan AI, pesan sistem, dan salinan percakapan AI.
    if (p.salinan || p.pengirim === 'ai' || p.pengirim === 'sistem') return;

    const laporanId = event.params.laporanId;
    const lap = (await db.collection('laporan').doc(laporanId).get()).data();
    if (!lap) return;

    const data = { tipe: 'laporan', laporanId };

    // Penghuni -> pemilik (hanya jika percakapan sudah dialihkan ke pemilik)
    if (p.pengirim === 'penghuni' && lap.mode_chat === 'pemilik') {
      const nama = lap.nama_penghuni || 'Penghuni';
      const kamar = lap.kamar || '-';

      if (p.alih) {
        return kirim(
          lap.owner_id,
          'Chat Baru dari Penghuni',
          `${nama} (Kamar ${kamar}) ingin chat langsung dengan Anda.`,
          data
        );
      }
      return kirim(
        lap.owner_id,
        `Keluhan dari ${nama} (Kamar ${kamar})`,
        potong(p.isi, 100),
        data
      );
    }

    // Pemilik -> penghuni
    if (p.pengirim === 'pemilik') {
      return kirim(
        lap.penghuniId,
        'Balasan dari Pemilik Kost',
        potong(p.isi || 'Mengirim foto', 100),
        data
      );
    }
  }
);