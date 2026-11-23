import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

// Contoh: 6 Nov 2026, 14:30
String formatTanggalJam(dynamic v) {
  if (v is! Timestamp) return '-';
  const bulan = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
  ];
  final d = v.toDate();
  final jam = d.hour.toString().padLeft(2, '0');
  final menit = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${bulan[d.month - 1]} ${d.year}, $jam:$menit';
}

/// Halaman chat laporan (sisi pemilik kost).
/// - Pemilik selalu bisa MEMANTAU percakapan penghuni dengan Asisten AI.
/// - Pemilik baru bisa MEMBALAS setelah penghuni mengalihkan chat ke pemilik
///   (field `mode_chat` pada dokumen laporan berubah dari 'ai' ke 'pemilik').
class ChatLaporanPage extends StatefulWidget {
  final String laporanId;
  final String namaPenghuni;
  final String? fotoPenghuni; // Base64, opsional

  const ChatLaporanPage({
    super.key,
    required this.laporanId,
    required this.namaPenghuni,
    this.fotoPenghuni,
  });

  @override
  State<ChatLaporanPage> createState() => _ChatLaporanPageState();
}

class _ChatLaporanPageState extends State<ChatLaporanPage> {
  static const Color warnaMerah = Color(0xFF9E182B);
  static const Color warnaPink = Color(0xFFF3DADF);

  final _pesanC = TextEditingController();
  final _picker = ImagePicker();
  bool _mengirim = false;

  DocumentReference<Map<String, dynamic>> get _laporanRef =>
      FirebaseFirestore.instance.collection('laporan').doc(widget.laporanId);

  @override
  void dispose() {
    _pesanC.dispose();
    super.dispose();
  }

  // ==========================================================
  // KIRIM PESAN (hanya saat chat dialihkan ke pemilik)
  // ==========================================================
  Future<void> _kirim({String? teks, String? fotoB64}) async {
    if (_mengirim) return;
    if ((teks == null || teks.isEmpty) && fotoB64 == null) return;

    setState(() => _mengirim = true);
    try {
      await _laporanRef.collection('pesan').add({
        'pengirim': 'pemilik',
        'isi': teks ?? '',
        if (fotoB64 != null) 'foto': fotoB64,
        'created_at': Timestamp.now(),
      });
      // Balasan pertama pemilik menandai laporan "Sudah Dibalas".
      await _laporanRef.update({
        'status': 'Sudah Dibalas',
        'dibalas_at': Timestamp.now(),
      });
      _pesanC.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal mengirim: $e')));
      }
    } finally {
      if (mounted) setState(() => _mengirim = false);
    }
  }

  Future<void> _kirimFoto() async {
    final x = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
      imageQuality: 60,
    );
    if (x == null) return;
    await _kirim(fotoB64: base64Encode(await x.readAsBytes()));
  }

  // ==========================================================
  // BUILD
  // ==========================================================
  @override
  Widget build(BuildContext context) {
    final double statusBar = MediaQuery.of(context).padding.top;
    final double bawah = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          // HEADER
          Container(
            width: double.infinity,
            color: warnaMerah,
            padding: EdgeInsets.fromLTRB(4, statusBar + 4, 16, 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                ),
                _avatarPenghuni(20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.namaPenghuni,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ISI CHAT
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _laporanRef
                  .collection('pesan')
                  .orderBy('created_at', descending: true)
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
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return Center(
                    child: Text('Belum ada pesan',
                        style: TextStyle(color: Colors.grey.shade600)),
                  );
                }
                return ListView.builder(
                  reverse: true, // pesan terbaru di bawah
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  itemCount: docs.length,
                  itemBuilder: (_, i) => _bubble(docs[i].data()),
                );
              },
            ),
          ),

          // INPUT / INFO PEMANTAUAN
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: _laporanRef.snapshots(),
            builder: (context, snap) {
              final mode = snap.data?.data()?['mode_chat']?.toString() ?? 'ai';
              final bisaBalas = mode == 'pemilik';
              return bisaBalas
                  ? _inputPesan(bawah)
                  : _infoPantau(bawah);
            },
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // KOMPONEN
  // ==========================================================
  Widget _avatarPenghuni(double radius) {
    ImageProvider? foto;
    final f = widget.fotoPenghuni;
    if (f != null && f.isNotEmpty) {
      try {
        foto = MemoryImage(base64Decode(f));
      } catch (_) {}
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFF8C9D2),
      backgroundImage: foto,
      child: foto == null
          ? Icon(Icons.face, size: radius * 1.3, color: warnaMerah)
          : null,
    );
  }

  Widget _bubble(Map<String, dynamic> m) {
    final pengirim = m['pengirim']?.toString() ?? 'penghuni';
    final isi = m['isi']?.toString() ?? '';
    final waktu = formatTanggalJam(m['created_at']);

    // Pesan sistem (di tengah)
    if (pengirim == 'sistem') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFEDEDED),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(isi, style: const TextStyle(fontSize: 10)),
          ),
        ),
      );
    }

    final kanan = pengirim == 'ai' || pengirim == 'pemilik';
    final foto = m['foto'];

    final isiBubble = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (foto is String && foto.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: isi.isEmpty ? 0 : 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(
                base64Decode(foto),
                width: 180,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.broken_image_outlined),
              ),
            ),
          ),
        if (isi.isNotEmpty) Text(isi, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(waktu, style: const TextStyle(fontSize: 8)),
              if (kanan) ...[
                const SizedBox(width: 3),
                const Icon(Icons.done_all, size: 12, color: warnaMerah),
              ],
            ],
          ),
        ),
      ],
    );

    final kotak = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: kanan ? warnaPink : const Color(0xFFDDDDDD),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 3, offset: Offset(0, 2)),
        ],
      ),
      child: isiBubble,
    );

    if (!kanan) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatarPenghuni(16),
            const SizedBox(width: 8),
            Flexible(child: kotak),
            const SizedBox(width: 50),
          ],
        ),
      );
    }

    final ai = pengirim == 'ai';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(width: 50),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                kotak,
                if (ai)
                  const Padding(
                    padding: EdgeInsets.only(top: 3, right: 4),
                    child: Text('Dikirim oleh Asisten AI',
                        style: TextStyle(fontSize: 9)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            radius: 16,
            backgroundColor: ai ? const Color(0xFFD9D9D9) : warnaMerah,
            child: Icon(
              ai ? Icons.smart_toy_outlined : Icons.home_work_outlined,
              size: 16,
              color: ai ? Colors.black87 : Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _inputPesan(double bawah) {
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 6, 12, 12 + bawah),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade400),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _kirimFoto,
                    icon: Icon(Icons.attach_file, color: Colors.grey.shade700),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _pesanC,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText: 'Tulis Pesan',
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => _kirim(teks: _pesanC.text.trim()),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: warnaMerah,
                borderRadius: BorderRadius.circular(8),
              ),
              child: _mengirim
                  ? const Padding(
                      padding: EdgeInsets.all(13),
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.5,
                      ),
                    )
                  : const Icon(Icons.send, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  // Penghuni belum beralih ke pemilik: pemilik hanya memantau.
  Widget _infoPantau(double bawah) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bawah),
      color: const Color(0xFFF6F6F6),
      child: Row(
        children: [
          Icon(Icons.visibility_outlined, size: 18, color: Colors.grey.shade700),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Penghuni masih berbicara dengan Asisten AI. '
              'Anda bisa membalas setelah penghuni mengalihkan chat ke pemilik.',
              style: TextStyle(fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}