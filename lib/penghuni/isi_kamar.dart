import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../utils/maps.dart';

class IsiKamar extends StatefulWidget {
  final String kosId;
  final String kamarId;

  const IsiKamar({
    super.key,
    required this.kosId,
    required this.kamarId,
  });

  @override
  State<IsiKamar> createState() => _IsiKamarState();
}

class _IsiKamarState extends State<IsiKamar> {
  static const Color warnaMerah = Color(0xFF9E182B);

  // Hanya nomor WhatsApp yang diketik penghuni.
  final phone = TextEditingController();

  // Terisi otomatis
  String namaPenghuni = '';
  String namaKos = '';
  String noKamar = '-';
  String alamat = '';
  int harga = 0;
  final DateTime tanggalMasuk = DateTime.now();

  bool loading = true;
  bool menyimpan = false;

  @override
  void initState() {
    super.initState();
    ambilData();
  }

  @override
  void dispose() {
    phone.dispose();
    super.dispose();
  }

  // ==========================================================
  // AMBIL DATA OTOMATIS (penghuni, kost, kamar)
  // ==========================================================
  Future<void> ambilData() async {
    final db = FirebaseFirestore.instance;
    final uid = FirebaseAuth.instance.currentUser?.uid;

    final kamarDoc = await db
        .collection('kost')
        .doc(widget.kosId)
        .collection('kamar')
        .doc(widget.kamarId)
        .get();
    final kostDoc = await db.collection('kost').doc(widget.kosId).get();
    final userDoc =
        uid == null ? null : await db.collection('users').doc(uid).get();

    final kamarData = kamarDoc.data();
    final kostData = kostDoc.data();
    final userData = userDoc?.data();

    final rawKamar = (kamarData?['No_Kamar'] ??
            kamarData?['nama_kamar'] ??
            kamarData?['nomor_kamar'] ??
            '-')
        .toString();

    if (!mounted) return;
    setState(() {
      namaPenghuni = userData?['nama']?.toString() ??
          FirebaseAuth.instance.currentUser?.displayName ??
          '';
      namaKos = kostData?['nama_kos']?.toString() ?? '-';
      alamat = kostData?['alamat']?.toString() ?? '';
      noKamar =
          rawKamar.replaceFirst(RegExp(r'^kamar\s*', caseSensitive: false), '');
      harga = _toInt(kamarData?['harga'] ?? kostData?['harga']);

      loading = false;
    });
  }

  // ==========================================================
  // SIMPAN
  // ==========================================================
  void _snack(String pesan) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(pesan)),
    );
  }

  Future<void> simpan() async {
    if (menyimpan) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _snack('Silakan login terlebih dahulu');
      return;
    }

    final nomor = phone.text.trim();
    final jumlahDigit = nomor.replaceAll(RegExp(r'[^0-9]'), '').length;
    if (jumlahDigit < 9) {
      _snack('Masukkan nomor WhatsApp yang valid');
      return;
    }

    setState(() => menyimpan = true);

    try {
      final kamarRef = FirebaseFirestore.instance
          .collection('kost')
          .doc(widget.kosId)
          .collection('kamar')
          .doc(widget.kamarId);

      // Pastikan kamar belum diambil orang lain.
      final kamarSekarang = await kamarRef.get();
      if (kamarSekarang.data()?['status'] == 'terisi') {
        _snack('Maaf, kamar ini sudah terisi');
        return;
      }

      final kostDoc = await FirebaseFirestore.instance
          .collection('kost')
          .doc(widget.kosId)
          .get();
      final String ownerId = kostDoc.data()?['owner_id']?.toString() ?? '';

      await kamarRef.set({
        'penghuni_nama': namaPenghuni,
        'penghuni_phone': nomor,
        'status': 'terisi',
        'penghuniId': user.uid,
        'ownerId': ownerId,
        'kosId': widget.kosId,
        'nama_kos': namaKos,
        'No_Kamar': noKamar,
        'harga': harga,
        'tanggal_masuk': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      _snack('Berhasil menyimpan');
      Navigator.pop(context);
    } catch (e) {
      _snack('Gagal menyimpan: $e');
    } finally {
      if (mounted) setState(() => menyimpan = false);
    }
  }

  // ==========================================================
  // BUILD
  // ==========================================================
  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: CircularProgressIndicator(color: warnaMerah)),
      );
    }

    final double bawah = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text("Isi Kamar"),
      ),
      body: Column(
        children: [
          // ALAMAT KOST (sama seperti halaman Kamar Kost)
          _stripAlamat(),

          // FORM (di tengah layar)
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const double jarak = 18;
                final double minTinggi =
                    (constraints.maxHeight - jarak * 2).clamp(0, double.infinity);

                return SingleChildScrollView(
                  padding: const EdgeInsets.all(jarak),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minTinggi),
                    child: Center(child: _kartuDataDiri()),
                  ),
                );
              },
            ),
          ),

          // TOMBOL SELESAI
          Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 24 + bawah),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton(
                onPressed: menyimpan ? null : simpan,
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFF3D9DE),
                  foregroundColor: warnaMerah,
                  side: const BorderSide(color: warnaMerah),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: menyimpan
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: warnaMerah,
                          strokeWidth: 2.5,
                        ),
                      )
                    : const Text(
                        'Selesai',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // KOMPONEN
  // ==========================================================

  // Strip merah alamat: ikon lokasi + alamat + ikon buka peta (ketuk = buka peta)
  Widget _stripAlamat() {
    final String teks = alamat.isEmpty ? "Alamat tidak tersedia" : alamat;

    return InkWell(
      onTap: () {
        if (alamat.isEmpty) return;
        openMap(context, alamat);
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        color: warnaMerah,
        child: Row(
          children: [
            const Icon(Icons.location_on, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                teks,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const Icon(Icons.open_in_new, color: Colors.white, size: 16),
          ],
        ),
      ),
    );
  }

  // Kartu data diri (sedikit diperbesar)
  Widget _kartuDataDiri() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 30),
      decoration: BoxDecoration(
        color: const Color(0xFFEFEFEF),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: warnaMerah),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Data Diri Penghuni Kost Baru',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 24),

          // Terisi otomatis (tidak bisa diubah)
          _field(
            label: 'Nama Penghuni Kost',
            nilai: namaPenghuni,
            readOnly: true,
          ),
          const SizedBox(height: 18),
          _field(
            label: 'Nama Kost',
            nilai: namaKos,
            readOnly: true,
          ),
          const SizedBox(height: 18),
          _field(
            label: 'Nomor Kamar',
            nilai: noKamar,
            readOnly: true,
          ),
          const SizedBox(height: 18),

          // Satu-satunya yang diisi penghuni
          _field(
            label: 'Nomor WhatsApp',
            controller: phone,
            keyboard: TextInputType.phone,
          ),
          const SizedBox(height: 18),

          // Otomatis hari ini
          _field(
            label: 'Tanggal Masuk',
            nilai: _formatTanggal(tanggalMasuk),
            readOnly: true,
          ),
        ],
      ),
    );
  }

  Widget _field({
    required String label,
    TextEditingController? controller,
    String? nilai,
    bool readOnly = false,
    TextInputType keyboard = TextInputType.text,
  }) {
    return TextFormField(
      // Kolom otomatis memakai nilai tetap, kolom isian memakai controller.
      key: readOnly ? ValueKey('$label-$nilai') : null,
      controller: controller,
      initialValue: controller == null ? nilai : null,
      readOnly: readOnly,
      keyboardType: keyboard,
      style: const TextStyle(fontSize: 15, color: Colors.black87),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 15, color: Colors.black87),
        floatingLabelStyle: const TextStyle(color: warnaMerah),
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: warnaMerah),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: warnaMerah),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: warnaMerah, width: 1.8),
        ),
      ),
    );
  }

  // ==========================================================
  // UTILITAS
  // ==========================================================
  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  // Contoh: 15 Nov 2026
  static String _formatTanggal(DateTime d) {
    const bulan = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    return '${d.day} ${bulan[d.month - 1]} ${d.year}';
  }
}