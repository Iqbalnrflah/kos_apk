import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class KelolaDataPenghuniPage extends StatefulWidget {
  const KelolaDataPenghuniPage({super.key});

  @override
  State<KelolaDataPenghuniPage> createState() => _KelolaDataPenghuniPageState();
}

class _KelolaDataPenghuniPageState extends State<KelolaDataPenghuniPage> {
  static const Color warnaMerah = Color(0xFF9E182B);

  final _cariC = TextEditingController();
  String _kataKunci = '';

  @override
  void dispose() {
    _cariC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double statusBar = MediaQuery.of(context).padding.top;
    final String? uid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // HEADER MERAH (tinggi mengikuti isi, tanpa radius)
          Container(
            width: double.infinity,
            color: warnaMerah,
            padding: EdgeInsets.fromLTRB(4, statusBar + 4, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    const Text(
                      'Kelola Data Penghuni',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 52),
                  child: Text(
                    'Lihat dan kelola data penghuni kost anda dengan mudah',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: uid == null
                ? const Center(child: Text('Silakan login terlebih dahulu'))
                : _isi(uid),
          ),
        ],
      ),
    );
  }

  Widget _isi(String uid) {
    return StreamBuilder<QuerySnapshot>(
      // Total kamar = jumlah_kamar dari semua kost milik akun ini.
      stream: FirebaseFirestore.instance
          .collection('kost')
          .where('owner_id', isEqualTo: uid)
          .snapshots(),
      builder: (context, snapKost) {
        int totalKamar = 0;
        for (final d in snapKost.data?.docs ?? []) {
          final m = d.data() as Map<String, dynamic>;
          totalKamar += _toInt(m['jumlah_kamar']);
        }

        return StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('penghuni')
              .where('owner_id', isEqualTo: uid)
              .snapshots(),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(
                child: CircularProgressIndicator(color: warnaMerah),
              );
            }
            if (snap.hasError) {
              return Center(child: Text('Error: ${snap.error}'));
            }

            final semua = (snap.data?.docs ?? [])
                .map((d) => d.data() as Map<String, dynamic>)
                .toList();

            // Terbaru masuk di atas
            semua.sort((a, b) {
              final ta = a['tanggal_masuk'];
              final tb = b['tanggal_masuk'];
              if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
              return 0;
            });

            final terisi = semua
                .where((m) => (m['status']?.toString() ?? 'Aktif') == 'Aktif')
                .length;
            final kosong = (totalKamar - terisi).clamp(0, totalKamar);

            final tampil = semua.where((m) {
              if (_kataKunci.isEmpty) return true;
              final nama = (m['nama']?.toString() ?? '').toLowerCase();
              return nama.contains(_kataKunci.toLowerCase());
            }).toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                _kotakCari(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _kartuStat(
                      '$totalKamar',
                      'Total Kamar',
                      const Color(0xFFE6EEFB),
                      const Color(0xFF4FC3F7),
                    ),
                    const SizedBox(width: 10),
                    _kartuStat(
                      '$terisi',
                      'Kamar Terisi',
                      const Color(0xFFF6E7EA),
                      warnaMerah,
                    ),
                    const SizedBox(width: 10),
                    _kartuStat(
                      '$kosong',
                      'Kamar Kosong',
                      const Color(0xFFE6FBEA),
                      const Color(0xFF2E7D32),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Daftar Penghuni',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                if (tampil.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(
                      child: Text(
                        _kataKunci.isEmpty
                            ? 'Belum ada Penghuni'
                            : 'Penghuni tidak ditemukan',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ),
                  )
                else
                  for (final m in tampil) ...[
                    _kartuPenghuni(m),
                    const SizedBox(height: 10),
                  ],
              ],
            );
          },
        );
      },
    );
  }

  // ==========================================================
  // KOMPONEN
  // ==========================================================
  Widget _kotakCari() {
    return TextField(
      controller: _cariC,
      onChanged: (v) => setState(() => _kataKunci = v.trim()),
      decoration: InputDecoration(
        hintText: 'Cari Penghuni Disini...',
        hintStyle: TextStyle(color: Colors.grey.shade600, fontSize: 14),
        suffixIcon: Icon(Icons.search, color: Colors.grey.shade700),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.grey.shade600),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: warnaMerah),
        ),
      ),
    );
  }

  Widget _kartuStat(String angka, String label, Color bg, Color iconColor) {
    return Expanded(
      child: Container(
        height: 90,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.menu_book, color: iconColor, size: 26),
            const SizedBox(height: 6),
            Text(angka,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(label, style: const TextStyle(fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _kartuPenghuni(Map<String, dynamic> m) {
    final nama = m['nama']?.toString() ?? '-';
    final kamar = m['kamar']?.toString() ?? '-';
    final status = m['status']?.toString() ?? 'Aktif';
    final aktif = status == 'Aktif';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 5,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          _avatar(m['foto']),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nama,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text('Kamar $kamar', style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                Text('Masuk: ${_formatTanggal(m['tanggal_masuk'])}',
                    style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: aktif ? const Color(0xFFDFF5E3) : const Color(0xFFEEEEEE),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              status,
              style: TextStyle(
                fontSize: 11,
                color: aktif ? const Color(0xFF2E7D32) : Colors.grey.shade700,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, color: Colors.grey.shade700),
        ],
      ),
    );
  }

  Widget _avatar(dynamic foto) {
    Widget isi = Container(
      color: const Color(0xFFE5E2DC),
      child: Icon(Icons.person, size: 44, color: Colors.grey.shade500),
    );

    if (foto is String && foto.isNotEmpty) {
      try {
        isi = Image.memory(base64Decode(foto), fit: BoxFit.cover);
      } catch (_) {}
    }

    return ClipOval(child: SizedBox(width: 58, height: 58, child: isi));
  }

  // ==========================================================
  // UTILITAS
  // ==========================================================
  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  // Contoh: 11 Des 2025
  static String _formatTanggal(dynamic v) {
    if (v is! Timestamp) return '-';
    const bulan = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    final d = v.toDate();
    return '${d.day} ${bulan[d.month - 1]} ${d.year}';
  }
}