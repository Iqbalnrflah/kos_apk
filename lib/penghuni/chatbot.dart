import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class ChatbotWidget extends StatefulWidget {
  final VoidCallback onClose;

  const ChatbotWidget({
    super.key,
    required this.onClose,
  });

  @override
  State<ChatbotWidget> createState() => _ChatbotWidgetState();
}

class _ChatbotWidgetState extends State<ChatbotWidget> {
  static const Color warnaMerah = Color(0xFF9E182B);
  static const Color warnaPink = Color(0xFFF3DADF);

  final TextEditingController controller = TextEditingController();
  final ScrollController _scroll = ScrollController();

  // Data penghuni & kamar
  String namaUser = "pengguna";
  String noKamar = "-";
  int hargaKamar = 0;
  String? _kosId;
  String? _kamarId;
  String? _ownerId;
  String _namaKos = '';

  // Pesan lokal: sapaan dan tanya-jawab sebelum ada laporan.
  List<Map<String, dynamic>> messages = [];

  // Pesan dari Firestore setelah laporan dibuat.
  List<Map<String, dynamic>> _remote = [];

  String? _laporanId;
  String _modeChat = 'ai'; // 'ai' = dibantu AI, 'pemilik' = chat dengan pemilik
  bool _modeLapor = false; // pesan berikutnya dijadikan laporan
  bool _mengirim = false;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subPesan;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subLaporan;

  @override
  void initState() {
    super.initState();
    loadUserData();
  }

  @override
  void dispose() {
    _subPesan?.cancel();
    _subLaporan?.cancel();
    controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  // ==========================================================
  // DATA PENGHUNI
  // ==========================================================
  Future<void> loadUserData() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      final db = FirebaseFirestore.instance;
      String pesanPembuka = "";

      // Nama dari profil (cadangan kalau belum punya kamar)
      final userDoc = await db.collection('users').doc(user.uid).get();
      final namaProfil = userDoc.data()?['nama']?.toString();
      if (namaProfil != null && namaProfil.isNotEmpty) namaUser = namaProfil;

      // Kamar yang sedang ditempati (kamar ada di dalam kost/{id}/kamar)
      final kamarSnapshot = await db
          .collectionGroup('kamar')
          .where('penghuniId', isEqualTo: user.uid)
          .get();

      QueryDocumentSnapshot<Map<String, dynamic>>? aktif;
      for (final d in kamarSnapshot.docs) {
        if (d.data()['status'] == 'terisi') {
          aktif = d;
          break;
        }
      }

      if (aktif != null) {
        final kamar = aktif.data();

        namaUser = (kamar['penghuni_nama'] ?? namaUser).toString();
        noKamar = (kamar['No_Kamar'] ?? "-").toString();
        hargaKamar = _toInt(kamar['harga']);
        _kamarId = aktif.id;
        _kosId = aktif.reference.parent.parent?.id;
        _namaKos = (kamar['nama_kos'] ?? '').toString();
        _ownerId = kamar['ownerId']?.toString();

        // ownerId belum tersimpan di kamar -> ambil dari data kost
        if ((_ownerId == null || _ownerId!.isEmpty) && _kosId != null) {
          final kost = await db.collection('kost').doc(_kosId).get();
          _ownerId = kost.data()?['owner_id']?.toString();
          if (_namaKos.isEmpty) {
            _namaKos = (kost.data()?['nama_kos'] ?? '').toString();
          }
        }

        pesanPembuka = "Halo $namaUser 👋\n\n"
            "🏠 Selamat datang di KostPay\n\n"
            "🚪 Kamar : $noKamar\n"
            "💰 Tagihan : Rp$hargaKamar / bulan\n\n"
            "⚠️ Jangan lupa melakukan pembayaran sebelum jatuh tempo.\n\n"
            "Ada kendala di kamar? Pilih \"Laporkan Masalah\" dan saya akan membantu.";
      } else {
        pesanPembuka = "Halo $namaUser 👋\n\n"
            "Anda belum terdaftar pada kamar kos.\n\n"
            "Ada yang bisa saya bantu?";
      }

      if (!mounted) return;
      setState(() {
        messages = [
          {"pengirim": "ai", "isi": pesanPembuka},
        ];
      });

      // Lanjutkan laporan terakhir (supaya balasan pemilik bisa terbaca).
      final laporanSnap = await db
          .collection('laporan')
          .where('penghuniId', isEqualTo: user.uid)
          .get();

      if (laporanSnap.docs.isNotEmpty && mounted) {
        final docs = [...laporanSnap.docs];
        docs.sort((a, b) {
          final ta = a.data()['created_at'];
          final tb = b.data()['created_at'];
          if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
          return 0;
        });
        _pasangLaporan(docs.first.id);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        messages = [
          {
            "pengirim": "ai",
            "isi": "Halo 👋\n\nTerjadi kesalahan saat mengambil data.",
          }
        ];
      });
    }
  }

  // ==========================================================
  // LAPORAN (Firestore)
  // ==========================================================
  DocumentReference<Map<String, dynamic>> _laporanRef(String id) =>
      FirebaseFirestore.instance.collection('laporan').doc(id);

  // Dengarkan pesan & mode chat laporan secara langsung.
  void _pasangLaporan(String id) {
    _subPesan?.cancel();
    _subLaporan?.cancel();

    setState(() {
      _laporanId = id;
      _modeLapor = false;
    });

    _subPesan = _laporanRef(id)
        .collection('pesan')
        .orderBy('created_at')
        .snapshots()
        .listen((snap) {
      if (!mounted) return;
      setState(() {
        _remote = snap.docs.map((d) => d.data()).toList();
      });
      _gulirKeBawah();
    });

    _subLaporan = _laporanRef(id).snapshots().listen((doc) {
      if (!mounted) return;
      setState(() {
        _modeChat = doc.data()?['mode_chat']?.toString() ?? 'ai';
      });
    });
  }

  // Buat laporan baru dari pesan pertama penghuni.
  Future<void> _buatLaporan(String text) async {
    final user = FirebaseAuth.instance.currentUser!;
    final ref = FirebaseFirestore.instance.collection('laporan').doc();

    await ref.set({
      'owner_id': _ownerId,
      'penghuniId': user.uid,
      'kosId': _kosId,
      'kamarId': _kamarId,
      'nama_penghuni': namaUser,
      'nama_kos': _namaKos,
      'kamar': noKamar,
      'judul': _judulDari(text),
      'deskripsi': text,
      'status': 'Belum Dibalas',
      'mode_chat': 'ai',
      'created_at': Timestamp.now(),
    });

    await ref.collection('pesan').add({
      'pengirim': 'penghuni',
      'isi': text,
      'created_at': Timestamp.now(),
    });

    _pasangLaporan(ref.id);

    await Future.delayed(const Duration(milliseconds: 600));
    await ref.collection('pesan').add({
      'pengirim': 'ai',
      'isi': _balasAi(text, laporanBaru: true),
      'created_at': Timestamp.now(),
    });
  }

  // Kirim pesan ke laporan yang sedang berjalan.
  Future<void> _kirimKeLaporan(String text) async {
    final ref = _laporanRef(_laporanId!);

    await ref.collection('pesan').add({
      'pengirim': 'penghuni',
      'isi': text,
      'created_at': Timestamp.now(),
    });

    if (_modeChat == 'pemilik') {
      // Pemilik perlu membalas lagi.
      await ref.update({'status': 'Belum Dibalas'});
      return;
    }

    // Masih dibantu AI
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    await ref.collection('pesan').add({
      'pengirim': 'ai',
      'isi': _balasAi(text),
      'created_at': Timestamp.now(),
    });
  }

  // Penghuni memilih untuk berbicara langsung dengan pemilik kost.
  Future<void> _chatDenganPemilik() async {
    final id = _laporanId;
    if (id == null) return;

    final yakin = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: const Text('Chat dengan Pemilik Kost?'),
        content: const Text(
          'Percakapan ini akan dialihkan ke pemilik kost. '
          'Asisten AI tidak akan membalas lagi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Ya, Alihkan',
              style: TextStyle(color: warnaMerah),
            ),
          ),
        ],
      ),
    );

    if (yakin != true) return;

    try {
      final ref = _laporanRef(id);
      await ref.update({
        'mode_chat': 'pemilik',
        'status': 'Belum Dibalas',
        'dialihkan_at': Timestamp.now(),
      });
      await ref.collection('pesan').add({
        'pengirim': 'sistem',
        'isi': 'Chat ini telah dialihkan ke Pemilik Kost, yang akan membantumu.',
        'created_at': Timestamp.now(),
      });
    } catch (e) {
      _tambahLokal('Gagal mengalihkan chat: $e', 'ai');
    }
  }

  // Mulai laporan baru (percakapan lama tetap tersimpan).
  void _mulaiLaporanBaru() {
    if (_laporanId == null && _modeLapor) return;

    _subPesan?.cancel();
    _subLaporan?.cancel();

    setState(() {
      _laporanId = null;
      _remote = [];
      _modeChat = 'ai';
      _modeLapor = true;
      messages.add({
        "pengirim": "ai",
        "isi": "Silakan ceritakan masalah yang Anda alami "
            "(contoh: keran kamar mandi bocor). Laporan akan dicatat dan "
            "dapat dilihat oleh pemilik kost.",
      });
    });
    _gulirKeBawah();
  }

  String _judulDari(String text) {
    final t = text.trim().replaceAll('\n', ' ');
    final judul = t.length > 40 ? '${t.substring(0, 40)}…' : t;
    return judul.isEmpty ? judul : judul[0].toUpperCase() + judul.substring(1);
  }

  // ==========================================================
  // KIRIM PESAN
  // ==========================================================
  Future<void> sendMessage() async {
    final text = controller.text.trim();
    if (text.isEmpty || _mengirim) return;
    controller.clear();

    _mengirim = true;
    try {
      if (_laporanId != null) {
        // Sudah ada laporan: semua pesan masuk ke percakapan laporan.
        await _kirimKeLaporan(text);
      } else if (_modeLapor || _isMasalah(text)) {
        // Pesan ini menjadi laporan baru.
        if (_kosId == null || _ownerId == null || _ownerId!.isEmpty) {
          _tambahLokal(text, 'penghuni');
          _balasLokal(
            'Maaf, laporan belum bisa dibuat karena Anda belum terdaftar '
            'pada kamar kos.',
          );
        } else {
          await _buatLaporan(text);
        }
      } else {
        // Pertanyaan biasa (tidak disimpan sebagai laporan).
        _tambahLokal(text, 'penghuni');
        _balasLokal(
          getBotReply(text) ??
              'Maaf, saya belum memahami pertanyaan tersebut. Jika ada '
                  'kendala, pilih "Laporkan Masalah".',
        );
      }
    } catch (e) {
      _tambahLokal('Gagal mengirim pesan: $e', 'ai');
    } finally {
      _mengirim = false;
    }
  }

  void _tambahLokal(String isi, String pengirim) {
    if (!mounted) return;
    setState(() {
      messages.add({"pengirim": pengirim, "isi": isi});
    });
    _gulirKeBawah();
  }

  void _balasLokal(String isi) {
    Future.delayed(const Duration(milliseconds: 500), () {
      _tambahLokal(isi, 'ai');
    });
  }

  void quickMessage(String text) {
    controller.text = text;
    sendMessage();
  }

  void _gulirKeBawah() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  // ==========================================================
  // JAWABAN ASISTEN (berbasis aturan)
  // Ganti isi _balasAi dengan panggilan ke API AI bila sudah ada.
  // ==========================================================

  // Jawaban untuk percakapan laporan.
  String _balasAi(String text, {bool laporanBaru = false}) {
    final t = text.toLowerCase();
    const tombol =
        'Jika masalah belum teratasi, pilih tombol "Chat dengan Pemilik Kost" di atas.';
    const awal =
        'Terima kasih, laporan Anda sudah dicatat dan dapat dilihat oleh pemilik kost.\n\n';

    final saran = _saranMasalah(t);
    if (saran != null) {
      return '${laporanBaru ? awal : ''}$saran\n\n$tombol';
    }

    final umum = getBotReply(text);
    if (umum != null) return umum;

    return laporanBaru
        ? '$awal$tombol'
        : 'Terima kasih, pesan Anda sudah dicatat. $tombol';
  }

  bool _mengandung(String t, {List<String> panjang = const [], List<String> pendek = const []}) {
    if (panjang.any((k) => t.contains(k))) return true;
    if (pendek.isNotEmpty) {
      return RegExp('\\b(${pendek.join('|')})\\b').hasMatch(t);
    }
    return false;
  }

  // Saran awal untuk masalah umum di kost. Null = tidak dikenali.
  String? _saranMasalah(String t) {
    if (_mengandung(t,
        panjang: ['keran', 'bocor', 'menetes', 'pipa', 'mampet', 'toilet', 'kloset', 'shower', 'air mati', 'air tidak'],
        pendek: ['wc'])) {
      return 'Untuk masalah air, coba hal berikut:\n'
          '• Putar keran searah jarum jam sampai rapat.\n'
          '• Jika masih menetes atau bocor, tutup keran utama agar air tidak terbuang.\n'
          '• Untuk saluran mampet, jangan buang tisu atau sampah ke saluran.';
    }
    if (_mengandung(t,
        panjang: ['listrik', 'lampu', 'korslet', 'colokan', 'stop kontak', 'mcb', 'sekring', 'sekering'])) {
      return 'Untuk masalah listrik, coba hal berikut:\n'
          '• Cabut perangkat yang terhubung, lalu periksa apakah MCB turun.\n'
          '• Jangan menyentuh kabel terbuka atau colokan yang basah.\n'
          '• Jika ada percikan atau bau gosong, matikan MCB dan segera hubungi pemilik.';
    }
    if (_mengandung(t, panjang: ['wifi', 'internet', 'jaringan', 'sinyal'])) {
      return 'Untuk masalah WiFi, coba hal berikut:\n'
          '• Matikan router selama 30 detik, lalu nyalakan kembali.\n'
          '• Dekatkan perangkat ke router dan sambungkan ulang jaringan.\n'
          '• Pastikan kabel router terpasang dengan baik.';
    }
    if (_mengandung(t, panjang: ['kipas', 'pendingin'], pendek: ['ac'])) {
      return 'Untuk AC atau kipas, coba hal berikut:\n'
          '• Pastikan remote berfungsi dan baterainya masih baik.\n'
          '• Periksa apakah stopkontak dan MCB dalam keadaan hidup.\n'
          '• Jika AC menetes atau berbunyi keras, matikan dahulu dan tunggu penanganan.';
    }
    if (_mengandung(t, panjang: ['kunci', 'pintu', 'gembok', 'jendela', 'engsel'])) {
      return 'Untuk masalah kunci atau pintu:\n'
          '• Jangan memaksa kunci atau pintu agar tidak semakin rusak.\n'
          '• Periksa apakah ada benda yang menghalangi.\n'
          '• Jika terkunci dari luar, pemilik dapat membantu membukakan.';
    }
    if (_mengandung(t, panjang: ['kecoa', 'tikus', 'semut', 'nyamuk', 'hama', 'kutu'])) {
      return 'Untuk masalah hama:\n'
          '• Simpan makanan di wadah tertutup dan buang sampah setiap hari.\n'
          '• Jaga kebersihan lantai dan saluran air.\n'
          '• Jika hama banyak, pemilik dapat mengatur penyemprotan.';
    }
    return null;
  }

  // Apakah pesan terdengar seperti keluhan/kerusakan?
  bool _isMasalah(String text) {
    final t = text.toLowerCase();
    if (_saranMasalah(t) != null) return true;
    return _mengandung(t, panjang: [
      'rusak', 'macet', 'pecah', 'rembes', 'berisik', 'keluhan', 'lapor', 'masalah',
    ]);
  }

  // Jawaban umum (tagihan, kamar, dll). Null = tidak dikenali.
  String? getBotReply(String text) {
    text = text.toLowerCase();

    if (text.contains("tagihan")) {
      return "Tagihan kamar Anda sebesar Rp$hargaKamar per bulan.";
    }

    if (text.contains("bayar")) {
      return "Untuk melakukan pembayaran silakan buka menu Tagihan lalu tekan tombol Bayar.";
    }

    if (text.contains("kamar")) {
      return "Anda saat ini menempati $noKamar.";
    }

    if (text.contains("lokasi")) {
      return "Silakan lihat alamat kos pada halaman Home.";
    }

    if (text.contains("panduan")) {
      return "Gunakan menu Home, Tagihan, Daftar dan Notif sesuai kebutuhan.";
    }

    return null;
  }

  // ==========================================================
  // TAMPILAN
  // ==========================================================
  Widget _bubble(Map<String, dynamic> m) {
    final String pengirim = (m['pengirim'] ?? 'ai').toString();
    final String isi = (m['isi'] ?? '').toString();

    // Pesan sistem (di tengah)
    if (pengirim == 'sistem') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              isi,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
      );
    }

    final bool isUser = pengirim == 'penghuni';
    final bool dariPemilik = pengirim == 'pemilik';
    final String? label =
        dariPemilik ? 'Pemilik Kost' : (pengirim == 'ai' ? 'Asisten AI' : null);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 260),
        decoration: BoxDecoration(
          color: isUser
              ? warnaMerah
              : (dariPemilik ? warnaPink : Colors.grey.shade200),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (label != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: warnaMerah,
                  ),
                ),
              ),
            Text(
              isi,
              style: TextStyle(color: isUser ? Colors.white : Colors.black),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final semua = [...messages, ..._remote];
    final bool modePemilik = _laporanId != null && _modeChat == 'pemilik';
    final bool bisaAlihkan = _laporanId != null && _modeChat == 'ai';

    return Material(
      borderRadius: BorderRadius.circular(30),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Column(
          children: [
            Row(
              children: [
                const CircleAvatar(
                  backgroundColor: warnaMerah,
                  child: Icon(
                    Icons.smart_toy,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    "KostPay Assistant",
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                ),
              ],
            ),

            const SizedBox(height: 15),

            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  label: const Text("Tagihan"),
                  onPressed: () => quickMessage("tagihan"),
                ),
                ActionChip(
                  label: const Text("Kamar"),
                  onPressed: () => quickMessage("kamar"),
                ),
                ActionChip(
                  label: const Text("Panduan"),
                  onPressed: () => quickMessage("panduan"),
                ),
                ActionChip(
                  avatar: const Icon(Icons.report_problem_outlined,
                      size: 18, color: warnaMerah),
                  label: Text(
                    _laporanId != null ? "Laporan Baru" : "Laporkan Masalah",
                  ),
                  onPressed: _mulaiLaporanBaru,
                ),
                // Pilihan chat dengan pemilik (muncul setelah ada laporan)
                if (bisaAlihkan)
                  ActionChip(
                    avatar: const Icon(Icons.support_agent,
                        size: 18, color: warnaMerah),
                    backgroundColor: warnaPink,
                    label: const Text(
                      "Chat dengan Pemilik Kost",
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    onPressed: _chatDenganPemilik,
                  ),
              ],
            ),

            const SizedBox(height: 15),

            Expanded(
              child: ListView.builder(
                controller: _scroll,
                itemCount: semua.length,
                itemBuilder: (context, index) => _bubble(semua[index]),
              ),
            ),

            if (modePemilik)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: warnaPink,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.support_agent, size: 16, color: warnaMerah),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Anda terhubung dengan Pemilik Kost',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    decoration: InputDecoration(
                      hintText: modePemilik
                          ? "Tulis pesan untuk pemilik..."
                          : "Ketik pesan...",
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    onSubmitted: (_) => sendMessage(),
                  ),
                ),

                const SizedBox(width: 10),

                CircleAvatar(
                  backgroundColor: warnaMerah,
                  child: IconButton(
                    icon: const Icon(
                      Icons.send,
                      color: Colors.white,
                    ),
                    onPressed: sendMessage,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}