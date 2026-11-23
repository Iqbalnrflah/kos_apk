import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'chat_laporan.dart';

class LaporanMasalahPage extends StatefulWidget {
  const LaporanMasalahPage({super.key});

  @override
  State<LaporanMasalahPage> createState() => _LaporanMasalahPageState();
}

class _LaporanMasalahPageState extends State<LaporanMasalahPage> {
  static const Color warnaMerah = Color(0xFF9E182B);
  static const String _belum = 'Belum Dibalas';
  static const String _sudah = 'Sudah Dibalas';

  // 0 = Semua, 1 = Belum Dibalas, 2 = Sudah Dibalas
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final double statusBar = MediaQuery.of(context).padding.top;
    final String? uid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // HEADER MERAH (tanpa radius, tinggi mengikuti isi)
          Container(
            width: double.infinity,
            color: warnaMerah,
            padding: EdgeInsets.fromLTRB(4, statusBar + 4, 16, 14),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                  ),
                ),
                const Text(
                  'Laporan Masalah',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: uid == null
                ? const Center(child: Text('Silakan login terlebih dahulu'))
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('laporan')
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

                      final List<QueryDocumentSnapshot<Map<String, dynamic>>> semua =
                          snap.data?.docs.toList() ?? [];

                      // Terbaru di atas
                      semua.sort((a, b) {
                        final ta = a.data()['created_at'];
                        final tb = b.data()['created_at'];
                        if (ta is Timestamp && tb is Timestamp) {
                          return tb.compareTo(ta);
                        }
                        return 0;
                      });

                      bool belum(QueryDocumentSnapshot<Map<String, dynamic>> d) =>
                          (d.data()['status']?.toString() ?? _belum) == _belum;

                      final jumlahBelum = semua.where(belum).length;

                      final tampil = semua.where((d) {
                        if (_tab == 1) return belum(d);
                        if (_tab == 2) return !belum(d);
                        return true;
                      }).toList();

                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                            child: _tabBar(jumlahBelum),
                          ),
                          Expanded(
                            child: tampil.isEmpty
                                ? Center(
                                    child: Text(
                                      'Belum ada laporan',
                                      style: TextStyle(
                                          color: Colors.grey.shade600),
                                    ),
                                  )
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 6, 16, 20),
                                    itemCount: tampil.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 12),
                                    itemBuilder: (context, i) =>
                                        _kartuLaporan(context, tampil[i]),
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // TAB: Semua | Belum Dibalas (badge) | Sudah Dibalas
  // ==========================================================
  Widget _tabBar(int jumlahBelum) {
    Widget item(int index, String label, {int badge = 0}) {
      final aktif = _tab == index;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tab = index),
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: aktif ? warnaMerah : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: aktif ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
                if (badge > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    width: 16,
                    height: 16,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: aktif ? Colors.white : warnaMerah,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$badge',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: aktif ? warnaMerah : Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF6E7EA),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          item(0, 'Semua'),
          item(1, _belum, badge: jumlahBelum),
          item(2, _sudah),
        ],
      ),
    );
  }

  // ==========================================================
  // KARTU LAPORAN (klik -> halaman chat)
  // ==========================================================
  Widget _kartuLaporan(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final m = doc.data();
    final nama = m['nama_penghuni']?.toString() ?? '-';
    final kamar = m['kamar']?.toString() ?? '-';
    final judul = m['judul']?.toString() ?? '-';
    final deskripsi = m['deskripsi']?.toString() ?? '';
    final status = m['status']?.toString() ?? _belum;
    final sudah = status == _sudah;
    final fotoPenghuni = m['foto_penghuni']?.toString();

    // Penghuni sudah meminta chat langsung ke pemilik, tapi belum dibalas.
    final mintaChat = !sudah && m['mode_chat'] == 'pemilik';

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatLaporanPage(
              laporanId: doc.id,
              namaPenghuni: nama,
              fotoPenghuni: fotoPenghuni,
            ),
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 5,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _avatar(fotoPenghuni),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    nama,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                _badgeStatus(sudah),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                const SizedBox(width: 4),
                const Icon(Icons.meeting_room_outlined, size: 16),
                const SizedBox(width: 6),
                Text('Kamar $kamar', style: const TextStyle(fontSize: 12)),
                if (mintaChat) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: warnaMerah,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Minta chat pemilik',
                      style: TextStyle(color: Colors.white, fontSize: 9),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              judul,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(
              deskripsi,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.access_time, size: 15),
                const SizedBox(width: 6),
                Text(
                  formatTanggalJam(m['created_at']),
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _badgeStatus(bool sudah) {
    final warna = sudah ? const Color(0xFF2E7D32) : warnaMerah;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: sudah ? const Color(0xFFDFF5E3) : const Color(0xFFF3DADF),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          sudah
              ? Icon(Icons.check_circle_outline, size: 11, color: warna)
              : Container(
                  width: 7,
                  height: 7,
                  decoration:
                      BoxDecoration(color: warna, shape: BoxShape.circle),
                ),
          const SizedBox(width: 4),
          Text(
            sudah ? _sudah : _belum,
            style: TextStyle(fontSize: 10, color: warna),
          ),
        ],
      ),
    );
  }

  Widget _avatar(String? foto) {
    ImageProvider? img;
    if (foto != null && foto.isNotEmpty) {
      try {
        img = MemoryImage(base64Decode(foto));
      } catch (_) {}
    }
    return CircleAvatar(
      radius: 16,
      backgroundColor: const Color(0xFFF8C9D2),
      backgroundImage: img,
      child: img == null
          ? const Icon(Icons.face, size: 22, color: warnaMerah)
          : null,
    );
  }
}