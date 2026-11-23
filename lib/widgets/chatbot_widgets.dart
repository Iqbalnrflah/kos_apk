import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'gemini_service.dart';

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

  // Pesan cadangan kalau Gemini gagal (bukan jawaban AI).
  static const String _pesanGagal =
      'Maaf, asisten sedang tidak bisa menjawab. Silakan coba lagi nanti.';
  static const String _pesanGagalLaporan =
      'Maaf, asisten sedang tidak bisa menjawab, tetapi laporan Anda sudah '
      'dicatat. Untuk bantuan langsung, pilih tombol "Chat dengan Pemilik Kost" di bawah.';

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
  bool _judulKosong = false; // laporan dibuat lewat tombol pemilik, judul belum ada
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
          .where('status', isEqualTo: 'terisi')
          .get();

      final QueryDocumentSnapshot<Map<String, dynamic>>? aktif =
          kamarSnapshot.docs.isNotEmpty ? kamarSnapshot.docs.first : null;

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
            "Ada yang bisa saya bantu? Jika ada keluhan, klik "
            "\"Chat dengan Pemilik Kost\" di bawah untuk chat langsung dengan pemilik.";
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
      await _lanjutkanLaporan(user.uid);
    } catch (e) {
      debugPrint('Chatbot loadUserData error: $e');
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

  // Dipisah supaya kegagalan di sini tidak menimpa sapaan.
  Future<void> _lanjutkanLaporan(String uid) async {
    try {
      final laporanSnap = await FirebaseFirestore.instance
          .collection('laporan')
          .where('penghuniId', isEqualTo: uid)
          .get();

      if (laporanSnap.docs.isEmpty || !mounted) return;

      final docs = [...laporanSnap.docs];
      docs.sort((a, b) {
        final ta = a.data()['created_at'];
        final tb = b.data()['created_at'];
        if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
        return 0;
      });
      // Percakapan dengan pemilik sudah memuat sapaan di dalamnya.
      setState(() => messages = []);
      _pasangLaporan(docs.first.id);
    } catch (e) {
      debugPrint('Chatbot lanjutkan laporan error: $e');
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
        _judulKosong = doc.data()?['judul_kosong'] == true;
      });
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
      // Pemilik perlu membalas lagi. Pesan pertama setelah menekan tombol
      // pemilik dijadikan judul laporan supaya terbaca di sisi pemilik.
      await ref.update({
        'status': 'Belum Dibalas',
        if (_judulKosong) ...{
          'judul': _judulDari(text),
          'deskripsi': text,
          'judul_kosong': false,
        },
      });
      return;
    }

    // Masih dibantu AI
    final jawaban = await _jawabAi(text);
    if (!mounted) return;
    await ref.collection('pesan').add({
      'pengirim': 'ai',
      'isi': jawaban ?? _pesanGagalLaporan,
      'created_at': Timestamp.now(),
    });
  }

  // Tombol "Chat dengan Pemilik Kost": alihkan percakapan ke pemilik.
  // Setelah ini AI tidak membalas lagi, hanya pemilik yang membalas.
  Future<void> _chatDenganPemilik() async {
    if (_mengirim) return;

    if (_kosId == null || _ownerId == null || _ownerId!.isEmpty) {
      _tambahLokal(
        'Maaf, Anda belum terdaftar pada kamar kos sehingga belum bisa '
        'chat dengan pemilik.',
        'ai',
      );
      return;
    }

    _mengirim = true;
    try {
      final db = FirebaseFirestore.instance;
      final DocumentReference<Map<String, dynamic>> ref;

      if (_laporanId == null) {
        // Belum ada laporan: buat percakapan baru yang langsung ke pemilik.
        final user = FirebaseAuth.instance.currentUser!;
        ref = db.collection('laporan').doc();
        await ref.set({
          'owner_id': _ownerId,
          'penghuniId': user.uid,
          'kosId': _kosId,
          'kamarId': _kamarId,
          'nama_penghuni': namaUser,
          'nama_kos': _namaKos,
          'kamar': noKamar,
          'judul': 'Chat dengan Pemilik Kost',
          'deskripsi': '',
          'judul_kosong': true,
          'status': 'Belum Dibalas',
          'mode_chat': 'pemilik',
          'dialihkan_at': Timestamp.now(),
          'created_at': Timestamp.now(),
        });

        // Salin percakapan dengan AI supaya pemilik bisa melihat konteksnya.
        final awal = DateTime.now().subtract(
          Duration(seconds: messages.length + 1),
        );
        final batch = db.batch();
        for (int i = 0; i < messages.length; i++) {
          final m = messages[i];
          batch.set(ref.collection('pesan').doc(), {
            'pengirim': m['pengirim'],
            'isi': m['isi'],
            'created_at': Timestamp.fromDate(awal.add(Duration(seconds: i))),
          });
        }
        await batch.commit();

        if (mounted) setState(() => messages = []);
        _pasangLaporan(ref.id);
      } else {
        // Sudah ada laporan yang dibantu AI: alihkan ke pemilik.
        ref = _laporanRef(_laporanId!);
        await ref.update({
          'mode_chat': 'pemilik',
          'status': 'Belum Dibalas',
          'dialihkan_at': Timestamp.now(),
        });
      }

      await ref.collection('pesan').add({
        'pengirim': 'penghuni',
        'isi': 'Chat dengan Pemilik Kost',
        'created_at': Timestamp.now(),
      });
      await ref.collection('pesan').add({
        'pengirim': 'sistem',
        'isi': 'Chat ini telah dialihkan ke Pemilik Kost, yang akan membantumu.',
        'created_at': Timestamp.now(),
      });
    } catch (e) {
      _tambahLokal('Gagal mengalihkan chat: $e', 'ai');
    } finally {
      _mengirim = false;
    }
  }

  // Kembali ke Asisten AI (percakapan dengan pemilik tetap tersimpan).
  void _kembaliKeAi() {
    _subPesan?.cancel();
    _subLaporan?.cancel();

    setState(() {
      _laporanId = null;
      _remote = [];
      _modeChat = 'ai';
      _judulKosong = false;
      messages = [
        {
          "pengirim": "ai",
          "isi": "Anda kembali ke Asisten AI. Ada yang bisa saya bantu?",
        },
      ];
    });
    _gulirKeBawah();
  }

  String _judulDari(String text) {
    final t = text.trim().replaceAll('\n', ' ');
    final judul = t.length > 40 ? '${t.substring(0, 40)}…' : t;
    return judul.isEmpty ? judul : judul[0].toUpperCase() + judul.substring(1);
  }

  // ==========================================================
  // AI (Gemini)
  // ==========================================================

  // Minta jawaban Gemini. Null = gagal.
  Future<String?> _jawabAi(String text) {
    return GeminiService.balas(
      pesan: text,
      nama: namaUser,
      kamar: noKamar,
      harga: hargaKamar,
      namaKos: _namaKos,
      riwayat: _riwayatUntukAi(text),
    );
  }

  // Riwayat percakapan untuk konteks AI (maksimal 8 pesan terakhir).
  List<Map<String, String>> _riwayatUntukAi(String pesanTerbaru) {
    final hasil = <Map<String, String>>[];

    for (final m in [...messages, ..._remote]) {
      final pengirim = m['pengirim'];
      final isi = (m['isi'] ?? '').toString();
      if (isi.isEmpty) continue;
      if (pengirim == 'penghuni') {
        hasil.add({'role': 'user', 'text': isi});
      } else if (pengirim == 'ai') {
        hasil.add({'role': 'model', 'text': isi});
      }
    }

    // Pesan terbaru dikirim terpisah, jangan dobel.
    if (hasil.isNotEmpty &&
        hasil.last['role'] == 'user' &&
        hasil.last['text'] == pesanTerbaru) {
      hasil.removeLast();
    }

    var potong = hasil.length > 8 ? hasil.sublist(hasil.length - 8) : hasil;
    // Riwayat harus diawali pesan penghuni.
    while (potong.isNotEmpty && potong.first['role'] != 'user') {
      potong = potong.sublist(1);
    }
    return potong;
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
        // Sedang terhubung dengan pemilik: pesan masuk ke percakapan itu.
        await _kirimKeLaporan(text);
      } else {
        // Dibantu Asisten AI (belum disimpan sebagai laporan).
        _tambahLokal(text, 'penghuni');
        final jawaban = await _jawabAi(text);
        _tambahLokal(jawaban ?? _pesanGagal, 'ai');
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
  // TAMPILAN
  // ==========================================================
  Widget _bubble(Map<String, dynamic> m) {
    final String pengirim = (m['pengirim'] ?? 'ai').toString();
    final String isi = (m['isi'] ?? '').toString();

    // Pesan sistem (di tengah)
    if (pengirim == 'sistem') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFEDE6E8),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              isi,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Colors.black54),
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
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        constraints: const BoxConstraints(maxWidth: 270),
        decoration: BoxDecoration(
          color: isUser
              ? warnaMerah
              : (dariPemilik ? warnaPink : Colors.white),
          border: isUser
              ? null
              : Border.all(color: const Color(0xFFEBDFE2)),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isUser ? 18 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 18),
          ),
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
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: isUser ? Colors.white : Colors.black87,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Tombol di dalam percakapan, tampil di bawah balasan AI.
  Widget _tombolPemilik() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 6),
        child: Material(
          color: Colors.white,
          elevation: 1.5,
          shadowColor: Colors.black38,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: _chatDenganPemilik,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.support_agent, size: 20, color: warnaMerah),
                  SizedBox(width: 8),
                  Text(
                    'Chat dengan Pemilik Kost',
                    style: TextStyle(
                      color: warnaMerah,
                      fontWeight: FontWeight.w500,
                      decoration: TextDecoration.underline,
                      decorationColor: warnaMerah,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Tombol berbentuk pil (radius penuh)
  Widget _pil({
    required IconData ikon,
    required String teks,
    required VoidCallback onTap,
    bool terisi = false,
  }) {
    return Material(
      color: terisi ? warnaMerah : Colors.white,
      shape: StadiumBorder(
        side: BorderSide(color: terisi ? warnaMerah : const Color(0x669E182B)),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(ikon, size: 16, color: terisi ? Colors.white : warnaMerah),
              const SizedBox(width: 6),
              Text(
                teks,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: terisi ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final semua = [...messages, ..._remote];
    final bool modePemilik = _laporanId != null && _modeChat == 'pemilik';
    // Tombol "Chat dengan Pemilik Kost" muncul di bawah balasan AI terakhir.
    final bool tampilTombolPemilik = !modePemilik &&
        semua.isNotEmpty &&
        semua.last['pengirim'] == 'ai';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(30),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // ---------- HEADER ----------
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 21,
                  backgroundColor: warnaMerah,
                  child: Icon(Icons.smart_toy, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "KostPay Assistant",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Color(0xFF2E9E5B),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Text(
                            "Siap membantu Anda",
                            style:
                                TextStyle(fontSize: 11, color: Colors.black54),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),

          // ---------- ISI CHAT (mepet ke atas) ----------
          Expanded(
            child: Container(
              width: double.infinity,
              color: const Color(0xFFFBF6F7),
              child: ListView.builder(
                controller: _scroll,
                // Padding eksplisit: tanpa ini ListView menambah jarak status bar.
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                itemCount: semua.length + (tampilTombolPemilik ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == semua.length) return _tombolPemilik();
                  return _bubble(semua[index]);
                },
              ),
            ),
          ),

          if (modePemilik)
            Container(
              width: double.infinity,
              color: warnaPink,
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  const Icon(Icons.support_agent, size: 16, color: warnaMerah),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Anda terhubung dengan Pemilik Kost',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: _kembaliKeAi,
                    style: TextButton.styleFrom(
                      foregroundColor: warnaMerah,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'Kembali ke AI',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

          // ---------- PERTANYAAN CEPAT (bawah) ----------
          if (!modePemilik)
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                children: [
                  _pil(
                    ikon: Icons.receipt_long_outlined,
                    teks: "Tagihan",
                    onTap: () => quickMessage("Berapa tagihan kamar saya?"),
                  ),
                  const SizedBox(width: 8),
                  _pil(
                    ikon: Icons.meeting_room_outlined,
                    teks: "Kamar",
                    onTap: () =>
                        quickMessage("Saya menempati kamar yang mana?"),
                  ),
                  const SizedBox(width: 8),
                  _pil(
                    ikon: Icons.help_outline,
                    teks: "Panduan",
                    onTap: () =>
                        quickMessage("Bagaimana cara memakai aplikasi ini?"),
                  ),
                ],
              ),
            ),

          // ---------- KOLOM KETIK ----------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(
                      hintText: modePemilik
                          ? "Tulis pesan untuk pemilik..."
                          : "Ketik pesan...",
                      filled: true,
                      fillColor: const Color(0xFFF6F1F2),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(28),
                        borderSide: const BorderSide(color: warnaMerah),
                      ),
                    ),
                    onSubmitted: (_) => sendMessage(),
                  ),
                ),
                const SizedBox(width: 10),
                CircleAvatar(
                  radius: 23,
                  backgroundColor: warnaMerah,
                  child: IconButton(
                    icon: const Icon(Icons.send, color: Colors.white, size: 20),
                    onPressed: sendMessage,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}