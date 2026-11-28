
require("dotenv").config();

const express = require("express");
const cors = require("cors");
const crypto = require("crypto");

const {
  initializeApp,
  cert,
  getApps,
} = require("firebase-admin/app");

const {
  getAuth,
} = require("firebase-admin/auth");

const {
  getFirestore,
  FieldValue,
  Timestamp,
} = require("firebase-admin/firestore");

const midtransClient = require("midtrans-client");

// ========================================
// INISIALISASI EXPRESS
// ========================================

const app = express();

app.use(cors());
app.use(express.json());

// ========================================
// KONEKSI FIREBASE ADMIN SDK
// ========================================


let serviceAccount;

if (process.env.FIREBASE_SERVICE_ACCOUNT_BASE64) {
  serviceAccount = JSON.parse(
    Buffer.from(
      process.env.FIREBASE_SERVICE_ACCOUNT_BASE64,
      "base64"
    ).toString("utf8")
  );
} else {
  serviceAccount = require("./ServiceAkunKey.json");
}

const firebaseApp =
  getApps().length > 0
    ? getApps()[0]
    : initializeApp({
        credential: cert(serviceAccount),
      });

const db = getFirestore(firebaseApp);
const auth = getAuth(firebaseApp);

console.log("Firebase Admin SDK berhasil diinisialisasi");

// ========================================
// INISIALISASI MIDTRANS SANDBOX
// ========================================

const snap = new midtransClient.Snap({
  isProduction: process.env.MIDTRANS_IS_PRODUCTION === "true",
  serverKey: process.env.MIDTRANS_SERVER_KEY,
  clientKey: process.env.MIDTRANS_CLIENT_KEY,
});

const coreApi = new midtransClient.CoreApi({
  isProduction: process.env.MIDTRANS_IS_PRODUCTION === "true",
  serverKey: process.env.MIDTRANS_SERVER_KEY,
  clientKey: process.env.MIDTRANS_CLIENT_KEY,
});

// ========================================
// FUNGSI TANGGAL INDONESIA
// ========================================

function tanggalIndonesia(date) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Jakarta",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(date);

  const hasil = {};

  parts.forEach((part) => {
    hasil[part.type] = part.value;
  });

  return {
    tahun: Number(hasil.year),
    bulan: Number(hasil.month),
    hari: Number(hasil.day),
  };
}

// Membuat tanggal kalender
function tanggalKalender(tahun, bulan, hari) {
  return new Date(Date.UTC(tahun, bulan - 1, hari));
}

// Mengubah tanggal kalender menjadi tengah malam WIB
function tanggalWIB(date) {
  return new Date(
    Date.UTC(
      date.getUTCFullYear(),
      date.getUTCMonth(),
      date.getUTCDate(),
      -7
    )
  );
}

// ========================================
// MENGHITUNG PERIODE TAGIHAN
// ========================================

function periodeBerikutnya(tanggalAwal, index, jenisSewa) {
  const tahun = tanggalAwal.getUTCFullYear();
  const bulan = tanggalAwal.getUTCMonth() + 1;
  const hari = tanggalAwal.getUTCDate();

  // Sewa mingguan
  if (jenisSewa === "Minggu") {
    const hasil = new Date(tanggalAwal);
    hasil.setUTCDate(hasil.getUTCDate() + index * 7);

    return hasil;
  }

  // Sewa bulanan
  if (jenisSewa === "Bulan") {
    const totalBulan = bulan - 1 + index;

    const tahunBaru = tahun + Math.floor(totalBulan / 12);
    const bulanBaru = (totalBulan % 12) + 1;

    const hariTerakhir = new Date(
      Date.UTC(tahunBaru, bulanBaru, 0)
    ).getUTCDate();

    return tanggalKalender(
      tahunBaru,
      bulanBaru,
      Math.min(hari, hariTerakhir)
    );
  }

  throw new Error("Jenis sewa harus Minggu atau Bulan");
}

// ========================================
// GENERATE TAGIHAN PENGHUNI
// ========================================

async function sinkronkanTagihan(kosId, kamarId, uid) {
  // Ambil data kamar
  const kamarRef = db
    .collection("kost")
    .doc(kosId)
    .collection("kamar")
    .doc(kamarId);

  const [kamarSnap, kostSnap] = await Promise.all([
    kamarRef.get(),
    db.collection("kost").doc(kosId).get(),
  ]);

  if (!kamarSnap.exists || !kostSnap.exists) {
    throw new Error("Data kos atau kamar tidak ditemukan.");
  }

  const kamar = kamarSnap.data();
  const kost = kostSnap.data();

  // Validasi pemilik kamar
  if (kamar.penghuniId !== uid) {
    throw new Error("Kamar bukan milik akun penghuni ini.");
  }

  if (!kamar.tanggal_masuk) {
    throw new Error("Tanggal masuk penghuni belum tersedia.");
  }

  if (kamar.status !== "terisi") {
    throw new Error("Kamar belum berstatus terisi.");
  }

  const jenisSewa = kost.sewa;
  const harga = Number(kamar.harga ?? kost.harga);

  if (!["Minggu", "Bulan"].includes(jenisSewa)) {
    throw new Error("Jenis sewa harus Minggu atau Bulan.");
  }

  if (!Number.isFinite(harga) || harga <= 0) {
    throw new Error("Harga sewa tidak valid.");
  }

  // Tanggal masuk penghuni
  const tanggalMasukParts = tanggalIndonesia(
    kamar.tanggal_masuk.toDate()
  );

  const tanggalAwal = tanggalKalender(
    tanggalMasukParts.tahun,
    tanggalMasukParts.bulan,
    tanggalMasukParts.hari
  );

  // Tanggal hari ini berdasarkan WIB
  const hariIniParts = tanggalIndonesia(new Date());

  const hariIni = tanggalKalender(
    hariIniParts.tahun,
    hariIniParts.bulan,
    hariIniParts.hari
  );

  let dibuat = 0;
  let sudahAda = 0;

  // Maksimal 400 periode untuk satu kali proses
  for (let i = 0; i < 400; i++) {
    const mulaiPeriode = periodeBerikutnya(
      tanggalAwal,
      i,
      jenisSewa
    );

    // Jangan membuat tagihan untuk masa depan
    if (mulaiPeriode > hariIni) {
      break;
    }

    const akhirPeriode = periodeBerikutnya(
      tanggalAwal,
      i + 1,
      jenisSewa
    );

    const tahun = mulaiPeriode.getUTCFullYear();

    const bulan = String(
      mulaiPeriode.getUTCMonth() + 1
    ).padStart(2, "0");

    const hari = String(
      mulaiPeriode.getUTCDate()
    ).padStart(2, "0");

    const periode = `${tahun}-${bulan}-${hari}`;

    // ID unik setiap kamar dan periode
    const tagihanId = `${kamarId}_${periode}`;

    const tagihanRef = db
      .collection("tagihan")
      .doc(tagihanId);

    // Transaksi untuk mencegah tagihan duplikat
    const berhasilDibuat = await db.runTransaction(
      async (transaction) => {
        const tagihanSnap = await transaction.get(tagihanRef);

        if (tagihanSnap.exists) {
          return false;
        }

        transaction.create(tagihanRef, {
          kosId: kosId,
          kamarId: kamarId,
          userId: uid,
          ownerId: kamar.ownerId || kost.owner_id || "",

          nama_kos: kost.nama_kos || "",
          nama_kamar: kamar.nama_kamar || "",

          periode: periode,
          jenis_sewa: jenisSewa,

          harga_per_periode: harga,
          total_tagihan: harga,
          jumlah_dibayar: 0,
          sisa_tagihan: harga,

          status: "belum_bayar",

          tanggal_mulai: Timestamp.fromDate(
            tanggalWIB(mulaiPeriode)
          ),

          tanggal_akhir: Timestamp.fromDate(
            new Date(
              tanggalWIB(akhirPeriode).getTime() - 1
            )
          ),

          jatuh_tempo: Timestamp.fromDate(
            tanggalWIB(mulaiPeriode)
          ),

          created_at: FieldValue.serverTimestamp(),
        });

        return true;
      }
    );

    if (berhasilDibuat) {
      dibuat++;
    } else {
      sudahAda++;
    }
  }

  return {
    kamarId: kamarId,
    jenisSewa: jenisSewa,
    harga: harga,
    dibuat: dibuat,
    sudahAda: sudahAda,
  };
}

// ========================================
// ENDPOINT GENERATE TAGIHAN
// ========================================

app.post("/tagihan/generate", async (req, res) => {
  try {
    const { idToken, kosId, kamarId } = req.body;

    if (!idToken || !kosId || !kamarId) {
      return res.status(400).json({
        status: "error",
        message: "idToken, kosId, dan kamarId wajib diisi.",
      });
    }

    // Verifikasi akun Firebase
    const decoded = await auth.verifyIdToken(idToken);

    const uid = decoded.uid;

    // Generate tagihan
    const hasil = await sinkronkanTagihan(
      kosId,
      kamarId,
      uid
    );

    return res.json({
      status: "success",
      message: "Pemeriksaan tagihan berhasil.",
      data: hasil,
    });

  } catch (error) {
    console.error("Generate tagihan error:", error);

    const statusCode =
      error.code === "auth/id-token-expired" ||
      error.code === "auth/argument-error" ||
      error.code === "auth/invalid-id-token"
        ? 401
        : error.message.includes("bukan milik")
          ? 403
          : 500;

    return res.status(statusCode).json({
      status: "error",
      message: error.message,
    });
  }
});


// ========================================
// MEMBUAT PEMBAYARAN MIDTRANS
// ========================================

app.post("/pembayaran/create", async (req, res) => {
  try {
    const { idToken, tagihanId, jumlah } = req.body;

    if (!idToken || !tagihanId || jumlah == null) {
      return res.status(400).json({
        status: "error",
        message: "idToken, tagihanId, dan jumlah wajib diisi.",
      });
    }

    const decoded = await auth.verifyIdToken(idToken);
    const uid = decoded.uid;

    const nominal = Number(jumlah);

    if (!Number.isSafeInteger(nominal) || nominal <= 0) {
      return res.status(400).json({
        status: "error",
        message: "Jumlah pembayaran tidak valid.",
      });
    }

    const tagihanRef = db.collection("tagihan").doc(tagihanId);
    const tagihanSnap = await tagihanRef.get();

    if (!tagihanSnap.exists) {
      return res.status(404).json({
        status: "error",
        message: "Tagihan tidak ditemukan.",
      });
    }

    const tagihan = tagihanSnap.data();

    if (tagihan.userId !== uid) {
      return res.status(403).json({
        status: "error",
        message: "Tagihan bukan milik akun ini.",
      });
    }

    const sisaTagihan = Number(tagihan.sisa_tagihan);

    if (sisaTagihan <= 0) {
      return res.status(400).json({
        status: "error",
        message: "Tagihan sudah lunas.",
      });
    }

    if (nominal > sisaTagihan) {
      return res.status(400).json({
        status: "error",
        message: "Pembayaran melebihi sisa tagihan.",
      });
    }

    const orderId =
      `KOSTPAY-${Date.now()}-${crypto.randomBytes(4).toString("hex")}`;

    const parameter = {
      transaction_details: {
        order_id: orderId,
        gross_amount: nominal,
      },
    };

    const hasil = await snap.createTransaction(parameter);

    // Simpan transaksi di Firestore.
    await db.collection("transaksi").doc(orderId).set({
      orderId: orderId,
      tagihanId: tagihanId,
      userId: uid,
      kosId: tagihan.kosId,
      kamarId: tagihan.kamarId,
      jumlah: nominal,
      status: "pending",
      applied: false,
      redirect_url: hasil.redirect_url,
      created_at: FieldValue.serverTimestamp(),
    });

    return res.json({
      status: "success",
      orderId: orderId,
      redirectUrl: hasil.redirect_url,
    });

  } catch (error) {
    console.error("Create pembayaran error:", error);

    return res.status(500).json({
      status: "error",
      message: error.message,
    });
  }
});

// ========================================
// WEBHOOK NOTIFIKASI MIDTRANS
// ========================================

// Nama metode untuk riwayat
function namaMetode(r) {
  const tipe = r.payment_type;
  if (tipe === "qris") return "QRIS";
  if (tipe === "gopay") return "E-Wallet - GoPay";
  if (tipe === "shopeepay") return "E-Wallet - ShopeePay";
  if (tipe === "bank_transfer") {
    const bank = (r.va_numbers && r.va_numbers[0] && r.va_numbers[0].bank) || "";
    return bank ? `Transfer Bank - ${String(bank).toUpperCase()}` : "Transfer Bank";
  }
  if (tipe === "echannel") return "Transfer Bank - Mandiri";
  return tipe || "Midtrans";
}

app.post("/midtrans/notification", async (req, res) => {
  try {
    const orderId = req.body.order_id;
    if (!orderId) {
      return res.status(400).json({ status: "error", message: "Order ID tidak ditemukan." });
    }

    const transaksiRef = db.collection("transaksi").doc(orderId);

    // Bukan transaksi kita (misalnya tes dari dashboard): balas 200 agar tidak diulang.
    if (!(await transaksiRef.get()).exists) {
      return res.status(200).json({ status: "ignored" });
    }

    // Status asli dari server Midtrans
    const sr = await coreApi.transaction.status(orderId);
    const status = sr.transaction_status;
    const fraudStatus = sr.fraud_status;
    const berhasil =
      status === "settlement" || (status === "capture" && fraudStatus === "accept");

    await db.runTransaction(async (transaction) => {
      // --- SEMUA BACAAN DULU ---
      const transaksiSnap = await transaction.get(transaksiRef);
      if (!transaksiSnap.exists) return;
      const t = transaksiSnap.data();
      if (t.applied === true) return; // jangan proses dua kali

      const tagihanRef = db.collection("tagihan").doc(t.tagihanId);
      const kamarRef = db
        .collection("kost").doc(t.kosId)
        .collection("kamar").doc(t.kamarId);

      const [tagihanSnap, kamarSnap] = await Promise.all([
        transaction.get(tagihanRef),
        transaction.get(kamarRef),
      ]);
      if (!tagihanSnap.exists) throw new Error("Data tagihan tidak ditemukan.");

      const tagihan = tagihanSnap.data();
      const kamar = kamarSnap.exists ? kamarSnap.data() : {};

      // --- BELUM BERHASIL: simpan status saja ---
      if (!berhasil) {
        transaction.update(transaksiRef, {
          status: status,
          fraud_status: fraudStatus || null,
          updated_at: FieldValue.serverTimestamp(),
        });
        return;
      }

      // --- BERHASIL ---
      const jumlah = Number(t.jumlah);

      if (Math.round(Number(sr.gross_amount)) !== jumlah) {
        throw new Error("Nominal Midtrans tidak cocok dengan transaksi.");
      }

      const sisaLama = Number(tagihan.sisa_tagihan);
      if (jumlah > sisaLama) throw new Error("Pembayaran melebihi sisa tagihan.");

      const sisaBaru = sisaLama - jumlah;
      const lunas = sisaBaru <= 0;

      transaction.update(tagihanRef, {
        jumlah_dibayar: Number(tagihan.jumlah_dibayar || 0) + jumlah,
        sisa_tagihan: sisaBaru,
        status: lunas ? "lunas" : "sebagian",
        updated_at: FieldValue.serverTimestamp(),
      });

      transaction.update(transaksiRef, {
        status: status,
        applied: true,
        paid_at: FieldValue.serverTimestamp(),
      });

      // Catatan pembayaran untuk Riwayat & Notifikasi pemilik.
      // Sengaja TANPA jatuh_tempo agar tidak dianggap tagihan jatuh tempo.
      transaction.set(db.collection("pembayaran").doc(orderId), {
        order_id: orderId,
        tagihanId: t.tagihanId,
        periode: tagihan.periode || "",
        penghuni_nama: kamar.penghuni_nama || "",
        penghuni_phone: kamar.penghuni_phone || "",
        kosId: t.kosId,
        kamarId: t.kamarId,
        userId: t.userId,
        ownerId: tagihan.ownerId || "",
        nama_kos: tagihan.nama_kos || "",
        nama_kamar: tagihan.nama_kamar || (kamar.No_Kamar ? `Kamar ${kamar.No_Kamar}` : ""),
        jumlah_bayar: jumlah,
        total_tagihan: Number(tagihan.total_tagihan || 0),
        sisa_tagihan: sisaBaru,
        status: lunas ? "Lunas" : "Belum Lunas",
        metode: namaMetode(sr),
        tanggal_bayar: FieldValue.serverTimestamp(),
      });
    });

    return res.status(200).json({ status: "success", message: "Notifikasi berhasil diproses." });
  } catch (error) {
    console.error("Midtrans notification error:", error);
    return res.status(500).json({ status: "error", message: error.message });
  }
});

// ========================================
// MENJALANKAN SERVER KOSTPAY
// ========================================

const PORT = process.env.PORT || 8080;

app.listen(PORT, "0.0.0.0", () => {
  console.log(`KostPay Backend berjalan di port ${PORT}`);
});