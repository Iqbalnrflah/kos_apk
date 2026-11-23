import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'detail_tagihan.dart';
import 'propil_penghuni.dart';

class TagihanPenghuniPage extends StatelessWidget {
  static const Color warnaMerah = Color(0xFF9E182B);
  static const Color warnaAbu = Color(0xFFF2F2F2);

  static const List<String> _namaBulan = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Ags', 'Sep', 'Okt', 'Nov', 'Des',
  ];

  Widget buildProfileIcon(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return CircleAvatar(
        radius: 18,
        child: Icon(Icons.person),
      );
    }
    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return CircleAvatar(
            radius: 18,
            backgroundColor: Colors.grey,
            child: Icon(Icons.person, color: Colors.white),
          );
        }
        var data = snapshot.data!.data() as Map<String, dynamic>?;
        String? photo = data?['photo'];
        return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => EditProfilPenghuniPage(),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        body: Center(child: Text("User belum login")),
      );
    }
    final uid = user.uid;
    final double statusBar = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // HEADER MERAH (rata, judul di tengah)
          Container(
            width: double.infinity,
            color: warnaMerah,
            padding: EdgeInsets.only(
              top: statusBar + 32,
              bottom: 14,
            ),
            child: const Text(
              "Tagihan Bulanan",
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
                  .collectionGroup('kamar')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      "Error: ${snapshot.error}",
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return Center(
                    child: CircularProgressIndicator(color: warnaMerah),
                  );
                }
                var data = snapshot.data!.docs.where((doc) {
                  var item = doc.data() as Map<String, dynamic>;
                  return item['penghuniId'] == uid &&
                      item['status_pembayaran'] != "Lunas";
                }).toList();
                if (data.isEmpty) {
                  return Center(
                    child: Text("Belum ada tagihan"),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 100),
                  itemCount: data.length,
                  itemBuilder: (context, index) {
                    var doc = data[index];
                    var item = doc.data() as Map<String, dynamic>;
                    String nama = item['penghuni_nama'] ?? "-";
                    DateTime tglMasuk;
                    var raw = item['tanggal_masuk'];
                    if (raw is Timestamp) {
                      tglMasuk = raw.toDate();
                    } else {
                      tglMasuk = DateTime.now();
                    }
                    bool jatuhTempo = DateTime.now().day >= tglMasuk.day;
                    String status =
                        jatuhTempo ? "Jatuh Tempo" : "Tagihan Mendatang";
                    DateTime tagihanDate = DateTime(
                      tglMasuk.month == 12 ? tglMasuk.year + 1 : tglMasuk.year,
                      tglMasuk.month == 12 ? 1 : tglMasuk.month + 1,
                      tglMasuk.day,
                    );
                    // Bulan tagihan, contoh: Jan, Feb, Mar
                    String bulan = _namaBulan[tagihanDate.month - 1];
                    String kamarId = doc.id;
                    String kosId = doc.reference.parent.parent?.id ?? "";

                    // Jatuh tempo: kartu merah penuh. Mendatang: abu + border merah.
                    final Color warnaKartu =
                        jatuhTempo ? warnaMerah : warnaAbu;
                    final Color warnaTeks =
                        jatuhTempo ? Colors.white : warnaMerah;
                    final Color warnaBadge =
                        jatuhTempo ? warnaAbu : warnaMerah;
                    final Color warnaTeksBadge =
                        jatuhTempo ? warnaMerah : Colors.white;

                    return GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailTagihanPage(
                              data: item,
                              kosId: kosId,
                              kamarId: kamarId,
                            ),
                          ),
                        );
                      },
                      child: Container(
                        margin: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: warnaKartu,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: warnaMerah),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    nama,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: warnaTeks,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    status,
                                    style: TextStyle(
                                      color: warnaTeks,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(width: 8),
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: warnaBadge,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                bulan,
                                style: TextStyle(
                                  color: warnaTeksBadge,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            )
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