
require("dotenv").config();

const express = require("express");
const cors = require("cors");

const {
  initializeApp,
  cert,
  getApps,
} = require("firebase-admin/app");

const {
  getAuth,
  getFirestore,
  FieldValue,
  Timestamp,
} = require("firebase-admin");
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
// TES BACKEND
// ========================================

app.get("/", (req, res) => {
  res.json({
    status: "OK",
    message: "KostPay Backend Running",
  });
});

// ========================================
// TES KONEKSI FIRESTORE
// ========================================

app.get("/firebase-test", async (req, res) => {
  try {
    const snapshot = await db
      .collection("kost")
      .limit(1)
      .get();

    res.json({
      status: "connected",
      message: "Firebase Firestore berhasil terhubung",
      dataFound: !snapshot.empty,
    });

  } catch (error) {
    console.error("Firebase error:", error.message);

    res.status(500).json({
      status: "error",
      message: "Koneksi Firebase gagal",
    });
  }
});

// ========================================
// TES KONFIGURASI MIDTRANS
// ========================================

app.get("/midtrans-test", (req, res) => {
  const configured =
    !!process.env.MIDTRANS_SERVER_KEY &&
    !!process.env.MIDTRANS_CLIENT_KEY;

  res.json({
    status: configured ? "configured" : "not_configured",
    environment:
      process.env.MIDTRANS_IS_PRODUCTION === "true"
        ? "production"
        : "sandbox",
  });
});

// ========================================
// JALANKAN SERVER
// ========================================

const PORT = process.env.PORT || 3000;

app.listen(PORT, "0.0.0.0", () => {
  console.log(`KostPay Backend berjalan di port ${PORT}`);
});
