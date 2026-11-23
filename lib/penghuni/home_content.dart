import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'kamar_penghuni.dart';

const Color kRed = Color(0xFF9E182B);
const String kSerif = 'serif'; // samakan dengan font di halaman login

class HomeContent extends StatefulWidget {
  const HomeContent({super.key});

  @override
  State<HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<HomeContent> {
  String search = "";

  /// 500000 -> "500.000"
  String _rupiah(dynamic value) {
    final n = (value is num) ? value.toInt() : int.tryParse('$value') ?? 0;
    final s = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _topBar(user),
          _searchBar(),
          Expanded(child: _kostList()),
        ],
      ),
    );
  }

  // ---------------------------------------------------------- Top bar

  Widget _topBar(User? user) {
    final photo = user?.photoURL;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: Colors.grey.shade300,
            backgroundImage: photo != null ? NetworkImage(photo) : null,
            child: photo == null
                ? Icon(Icons.person, color: Colors.grey.shade600, size: 26)
                : null,
          ),
          IconButton(
            onPressed: () {
              // TODO: buka halaman notifikasi
            },
            icon: const Icon(Icons.notifications_none,
                size: 28, color: Colors.black87),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------- Search bar

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: TextField(
        onChanged: (v) => setState(() => search = v.toLowerCase()),
        style: const TextStyle(fontFamily: kSerif, fontSize: 16),
        decoration: InputDecoration(
          hintText: "Cari kost disini",
          hintStyle: const TextStyle(
            fontFamily: kSerif,
            fontSize: 16,
            color: Colors.black54,
          ),
          filled: true,
          fillColor: const Color(0xFFFBEAEB),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          suffixIcon: const Icon(Icons.search, color: Colors.black54),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: const BorderSide(color: kRed, width: 1.2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: const BorderSide(color: kRed, width: 1.8),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------- Daftar kost

  Widget _kostList() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('kost').snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator(color: kRed));
        }
        if (snapshot.hasError) {
          return Center(child: Text("Error: ${snapshot.error}"));
        }
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const Center(child: Text("Belum ada data"));
        }

        final filtered = snapshot.data!.docs.where((doc) {
          final item = doc.data() as Map<String, dynamic>;
          final nama = (item['nama_kos'] ?? "").toString().toLowerCase();
          final alamat = (item['alamat'] ?? "").toString().toLowerCase();
          return nama.contains(search) || alamat.contains(search);
        }).toList();

        if (filtered.isEmpty) {
          return const Center(child: Text("Kost tidak ditemukan"));
        }

        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final doc = filtered[index];
            final item = doc.data() as Map<String, dynamic>;
            return _kostCard(doc.id, item); // <- kartu, bukan _fotoKost
          },
        );
      },
    );
  }

  // ------------------------------------------------------- Kartu kost

  Widget _kostCard(String id, Map<String, dynamic> item) {
    final periode = (item['periode'] ?? "bulan").toString();

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => KamarPage(kosId: id)),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Foto kost
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 110,
                height: 125,
                child: _fotoKost(item),
              ),
            ),
            const SizedBox(width: 12),

            // Detail kost
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (item['nama_kos'] ?? "Tanpa Nama").toString().toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: kSerif,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if ((item['deskripsi'] ?? "").toString().isNotEmpty)
                    Text(
                      item['deskripsi'].toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: kSerif, fontSize: 14),
                    ),
                  if ((item['tipe'] ?? "").toString().isNotEmpty)
                    Text(
                      "Type ${item['tipe']}",
                      style: const TextStyle(
                        fontFamily: kSerif,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  Text(
                    (item['alamat'] ?? "-").toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: kSerif, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: "Rp. ${_rupiah(item['harga'])}",
                          style: const TextStyle(
                            color: kRed,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextSpan(text: " / $periode"),
                      ],
                    ),
                    style: const TextStyle(fontFamily: kSerif, fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    "Lihat Detail",
                    style: TextStyle(
                      fontFamily: kSerif,
                      fontSize: 13,
                      color: Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Foto kost
  Widget _fotoKost(Map<String, dynamic> item) {
    dynamic raw = item['foto'] ??
        item['gambar'] ??
        item['image'] ??
        item['foto_kos'] ??
        item['fotoUrl'] ??
        item['imageUrl'];
    if (raw is List && raw.isNotEmpty) raw = raw.first;

    final src = (raw ?? '').toString();
    if (src.isEmpty) {
      debugPrint('Foto kosong. Field yang ada: ${item.keys.toList()}');
      return _fotoKosong();
    }

    if (src.startsWith('http')) {
      return Image.network(
        src,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) {
          debugPrint('Foto gagal dimuat: $e');
          return _fotoKosong();
        },
      );
    }

    try {
      final base64Str = src.contains(',') ? src.split(',').last : src;
      return Image.memory(
        base64Decode(base64Str),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (c, e, s) => _fotoKosong(),
      );
    } catch (e) {
      debugPrint('Format foto tidak dikenali: $src');
      return _fotoKosong();
    }
  }

  Widget _fotoKosong() {
    return Container(
      color: Colors.grey.shade200,
      alignment: Alignment.center,
      child: Icon(Icons.home_work_outlined,
          size: 36, color: Colors.grey.shade500),
    );
  }
}