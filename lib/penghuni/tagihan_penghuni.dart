
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'detail_tagihan.dart';

class TagihanPenghuniPage extends StatefulWidget {
  const TagihanPenghuniPage({super.key});

  @override
  State<TagihanPenghuniPage> createState() => _TagihanPenghuniPageState();
}

class _TagihanPenghuniPageState extends State<TagihanPenghuniPage> {
  static const Color warnaMerah = Color(0xFF9E182B);
  static const Color warnaAbu = Color(0xFFF2F2F2);

  static const String backendUrl =
      'https://kosback-production.up.railway.app';

  bool sedangSinkronisasi = true;
  String? pesanError;

  @override
  void initState() {
    super.initState();
    _generateTagihan();
  }

  // Meminta backend membuat tagihan berdasarkan kamar penghuni.
  Future<void> _generateTagihan() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw Exception('Pengguna belum login.');
      }

      final idToken = await user.getIdToken();

      if (idToken == null) {
        throw Exception('Token autentikasi tidak tersedia.');
      }

      // Cari semua kamar yang ditempati pengguna ini.
      final kamarSnapshot = await FirebaseFirestore.instance
          .collectionGroup('kamar')
          .where('penghuniId', isEqualTo: user.uid)
          .get();

      for (final doc in kamarSnapshot.docs) {
        final item = doc.data();

        if (item['status'] != 'terisi') continue;

        final kosId = doc.reference.parent.parent?.id ?? '';
        final kamarId = doc.id;

        if (kosId.isEmpty) continue;

        final response = await http.post(
          Uri.parse('$backendUrl/tagihan/generate'),
          headers: {
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'idToken': idToken,
            'kosId': kosId,
            'kamarId': kamarId,
          }),
        );

        if (response.statusCode < 200 ||
            response.statusCode >= 300) {
          throw Exception(
            'Gagal membuat tagihan (${response.statusCode}): '
            '${response.body}',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          pesanError = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          sedangSinkronisasi = false;
        });
      }
    }
  }

  DateTime? _ambilTanggal(dynamic value) {
    if (value is Timestamp) {
      return value.toDate();
    }

    if (value is DateTime) {
      return value;
    }

    return null;
  }

  String _formatTanggal(DateTime? tanggal) {
    if (tanggal == null) return '-';

    const bulan = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Ags', 'Sep', 'Okt', 'Nov', 'Des',
    ];

    return '${tanggal.day} ${bulan[tanggal.month - 1]} ${tanggal.year}';
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('User belum login')),
      );
    }

    final double statusBar = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: warnaMerah,
            padding: EdgeInsets.only(
              top: statusBar + 32,
              bottom: 14,
            ),
            child: const Text(
              'Tagihan',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('tagihan')
                  .where('userId', isEqualTo: user.uid)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text('Error: ${snapshot.error}'),
                  );
                }

                if (!snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(
                      color: warnaMerah,
                    ),
                  );
                }

                final data = snapshot.data!.docs.toList();

                // Urutkan tagihan berdasarkan tanggal jatuh tempo.
                data.sort((a, b) {
                  final itemA = a.data() as Map<String, dynamic>;
                  final itemB = b.data() as Map<String, dynamic>;

                  final tanggalA =
                      _ambilTanggal(itemA['jatuh_tempo']) ??
                      DateTime(9999);

                  final tanggalB =
                      _ambilTanggal(itemB['jatuh_tempo']) ??
                      DateTime(9999);

                  return tanggalA.compareTo(tanggalB);
                });

                if (data.isEmpty) {
                  if (sedangSinkronisasi) {
                    return const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircularProgressIndicator(
                            color: warnaMerah,
                          ),
                          SizedBox(height: 12),
                          Text('Mengambil data tagihan...'),
                        ],
                      ),
                    );
                  }

                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.receipt_long,
                            size: 55,
                            color: Colors.grey,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Belum ada tagihan',
                            style: TextStyle(fontSize: 16),
                          ),
                          if (pesanError != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              pesanError!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.red,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: () {
                                setState(() {
                                  sedangSinkronisasi = true;
                                  pesanError = null;
                                });
                                _generateTagihan();
                              },
                              child: const Text('Coba Lagi'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 100),
                  itemCount: data.length,
                  itemBuilder: (context, index) {
                    final doc = data[index];
                    final item =
                        doc.data() as Map<String, dynamic>;

                    final sisaTagihan =
                        (item['sisa_tagihan'] as num?)?.toDouble() ?? 0;

                    final tanggalTempo =
                        _ambilTanggal(item['jatuh_tempo']);

                    final sudahLunas =
                        sisaTagihan <= 0 ||
                        item['status'] == 'lunas';

                    final sudahJatuhTempo =
                        !sudahLunas &&
                        tanggalTempo != null &&
                        !tanggalTempo.isAfter(DateTime.now());

                    final status = sudahLunas
                        ? 'Lunas'
                        : sudahJatuhTempo
                            ? 'Jatuh Tempo'
                            : 'Tagihan Mendatang';

                    final warnaKartu =
                        sudahJatuhTempo ? warnaMerah : warnaAbu;

                    final warnaTeks =
                        sudahJatuhTempo ? Colors.white : warnaMerah;

                    final warnaBadge =
                        sudahJatuhTempo ? warnaAbu : warnaMerah;

                    final warnaTeksBadge =
                        sudahJatuhTempo ? warnaMerah : Colors.white;

                    final namaKamar =
                        item['nama_kamar'] ?? 'Kamar';

                    final namaKos =
                        item['nama_kos'] ?? '-';

                    final kosId = item['kosId']?.toString() ?? '';
                    final kamarId = item['kamarId']?.toString() ?? '';

                    return GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailTagihanPage(
                              data: item,
                              kosId: kosId,
                              kamarId: kamarId,
                              tagihanId: doc.id,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: warnaKartu,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: warnaMerah),
                        ),
                        child: Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    namaKamar,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: warnaTeks,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$namaKos • $status',
                                    style: TextStyle(
                                      color: warnaTeks,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Jatuh tempo: ${_formatTanggal(tanggalTempo)}',
                                    style: TextStyle(
                                      color: warnaTeks,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: warnaBadge,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                sudahLunas ? 'Lunas' : 'Tagihan',
                                style: TextStyle(
                                  color: warnaTeksBadge,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
