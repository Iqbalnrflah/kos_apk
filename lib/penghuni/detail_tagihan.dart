import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../widgets/success_dialog.dart';

const Color _merah = Color(0xFF9E182B);
const Color _abu = Color(0xFFEFEFEF);

const String _backendUrl = 'https://kosback-production.up.railway.app';

// ============================================================
// UTILITAS
// ============================================================

String _titik(int v) {
  final text = v.toString();
  final buffer = StringBuffer();

  for (int i = 0; i < text.length; i++) {
    final sisa = text.length - i;
    buffer.write(text[i]);
    if (sisa > 1 && sisa % 3 == 1) buffer.write('.');
  }

  return buffer.toString();
}

String _rp(int v) => 'Rp.${_titik(v)}';

int _toInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _tanggal(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/'
    '${d.month.toString().padLeft(2, '0')}/'
    '${d.year}';

DateTime? _ambilTanggal(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  return null;
}

// Mengambil nilai pertama yang terisi dari beberapa kemungkinan nama field.
String _cari(Map<String, dynamic> d, List<String> kunci) {
  for (final k in kunci) {
    final v = d[k];
    if (v != null && v.toString().trim().isNotEmpty) return v.toString();
  }
  return '';
}

class _RibuanFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');

    if (digits.isEmpty) {
      return const TextEditingValue(text: '');
    }

    final hasil = _titik(int.parse(digits));

    return TextEditingValue(
      text: hasil,
      selection: TextSelection.collapsed(offset: hasil.length),
    );
  }
}

// ============================================================
// HALAMAN DETAIL TAGIHAN
// ============================================================

class DetailTagihanPage extends StatefulWidget {
  final Map<String, dynamic> data;
  final String kosId;
  final String kamarId;
  final String tagihanId;

  const DetailTagihanPage({
    super.key,
    required this.data,
    required this.kosId,
    required this.kamarId,
    required this.tagihanId,
  });

  @override
  State<DetailTagihanPage> createState() => _DetailTagihanPageState();
}

class _DetailTagihanPageState extends State<DetailTagihanPage> {
  late final int hargaSewa;
  late final int totalTagihan;
  late final DateTime jatuhTempo;

  final DateTime tanggalBayar = DateTime.now();
  final _jumlahC = TextEditingController();

  // Data penghuni (diisi dari tagihan, lalu kamar, lalu profil akun).
  String namaPenghuni = '-';
  String teleponPenghuni = '-';

  bool proses = false;

  int get jumlahBayar => int.tryParse(_jumlahC.text.replaceAll('.', '')) ?? 0;

  int get sisaTagihan {
    final s = totalTagihan - jumlahBayar;
    return s < 0 ? 0 : s;
  }

  @override
  void initState() {
    super.initState();

    final d = widget.data;

    hargaSewa = _toInt(
      d['harga_per_periode'] ?? d['total_tagihan'] ?? d['harga'],
    );

    // Gunakan sisa tagihan sebenarnya dari Firestore.
    totalTagihan = _toInt(
      d['sisa_tagihan'] ??
          d['total_tagihan'] ??
          d['harga_per_periode'] ??
          d['harga'],
    );

    // Gunakan tanggal jatuh tempo dari dokumen tagihan.
    jatuhTempo = _ambilTanggal(d['jatuh_tempo']) ??
        _ambilTanggal(d['tanggal_masuk']) ??
        DateTime.now();

    _jumlahC.text = _titik(totalTagihan);
    _jumlahC.addListener(_perbaruiTampilan);

    _muatPenghuni();
  }

  void _perbaruiTampilan() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _jumlahC.removeListener(_perbaruiTampilan);
    _jumlahC.dispose();
    super.dispose();
  }

  void _snack(String pesan) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(pesan)),
    );
  }

  // ==========================================================
  // DATA PENGHUNI
  // ==========================================================
  Future<void> _muatPenghuni() async {
    final d = widget.data;

    var nama = _cari(
      d,
      ['penghuni_nama', 'nama_penghuni', 'penghuniNama', 'nama'],
    );
    var telp = _cari(
      d,
      ['penghuni_phone', 'no_wa', 'phone', 'telp', 'penghuniPhone'],
    );

    // Cadangan 1: data penghuni di dokumen kamar (diisi saat Isi Kamar).
    if (nama.isEmpty || telp.isEmpty) {
      try {
        final kamar = (await FirebaseFirestore.instance
                .collection('kost')
                .doc(widget.kosId)
                .collection('kamar')
                .doc(widget.kamarId)
                .get())
            .data();

        if (kamar != null) {
          if (nama.isEmpty) nama = _cari(kamar, ['penghuni_nama']);
          if (telp.isEmpty) telp = _cari(kamar, ['penghuni_phone']);
        }
      } catch (e) {
        debugPrint('Muat penghuni dari kamar gagal: $e');
      }
    }

    // Cadangan 2: profil akun yang sedang login.
    if (nama.isEmpty || telp.isEmpty) {
      try {
        final uid = FirebaseAuth.instance.currentUser?.uid;
        if (uid != null) {
          final u = (await FirebaseFirestore.instance
                  .collection('users')
                  .doc(uid)
                  .get())
              .data();

          if (u != null) {
            if (nama.isEmpty) nama = _cari(u, ['nama']);
            if (telp.isEmpty) telp = _cari(u, ['phone', 'telp']);
          }
        }
      } catch (e) {
        debugPrint('Muat penghuni dari profil gagal: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      namaPenghuni = nama.isEmpty ? '-' : nama;
      teleponPenghuni = telp.isEmpty ? '-' : telp;
    });
  }

  bool _jumlahValid() {
    if (totalTagihan <= 0) {
      _snack('Tagihan ini sudah lunas atau tidak valid.');
      return false;
    }

    if (jumlahBayar <= 0) {
      _snack('Masukkan jumlah pembayaran.');
      return false;
    }

    if (jumlahBayar > totalTagihan) {
      _snack('Jumlah pembayaran melebihi sisa tagihan.');
      return false;
    }

    return true;
  }

  // Membaca nilai dari balasan server dengan beberapa kemungkinan nama field
  // (termasuk yang dibungkus di dalam "data").
  String _ambil(dynamic sumber, List<String> kunci) {
    if (sumber is! Map) return '';
    for (final k in kunci) {
      final v = sumber[k];
      if (v != null && v.toString().isNotEmpty) return v.toString();
    }
    return _ambil(sumber['data'], kunci);
  }

  // ==========================================================
  // PEMBAYARAN MELALUI BACKEND RAILWAY
  // ==========================================================

  Future<void> _bayar() async {
    if (proses || !_jumlahValid()) return;

    setState(() => proses = true);

    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw Exception('Silakan login terlebih dahulu.');
      }

      final idToken = await user.getIdToken();

      if (idToken == null) {
        throw Exception('Token autentikasi tidak tersedia.');
      }

      final response = await http
          .post(
            Uri.parse('$_backendUrl/pembayaran/create'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'idToken': idToken,
              'tagihanId': widget.tagihanId,
              'jumlah': jumlahBayar,
            }),
          )
          .timeout(const Duration(seconds: 30));

      // idToken sengaja tidak dicetak.
      debugPrint('BAYAR tagihanId=${widget.tagihanId} jumlah=$jumlahBayar');
      debugPrint('BAYAR status=${response.statusCode} body=${response.body}');

      final hasil = jsonDecode(response.body);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          hasil is Map
              ? (hasil['message'] ??
                  hasil['error'] ??
                  'Gagal membuat pembayaran.')
              : 'Gagal membuat pembayaran.',
        );
      }

      final orderId = _ambil(hasil, ['orderId', 'order_id']);
      String url = _ambil(hasil, ['redirectUrl', 'redirect_url', 'url']);

      // Jika server hanya mengirim token Snap, susun alamatnya (Sandbox).
      if (url.isEmpty) {
        final token = _ambil(hasil, ['token', 'snapToken']);
        if (token.isNotEmpty) {
          url = 'https://app.sandbox.midtrans.com/snap/v2/vtweb/$token';
        }
      }

      if (orderId.isEmpty || url.isEmpty) {
        throw Exception('Data pembayaran dari server tidak lengkap.');
      }

      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );

      if (!ok) {
        throw Exception('Tidak bisa membuka halaman pembayaran.');
      }

      if (!mounted) return;

      await _tungguPembayaran(orderId);
    } catch (e) {
      _snack('Gagal: $e');
    } finally {
      if (mounted) {
        setState(() => proses = false);
      }
    }
  }

  // ==========================================================
  // MENUNGGU NOTIFIKASI MIDTRANS DI FIRESTORE
  // ==========================================================

  Future<void> _tungguPembayaran(String orderId) async {
    bool selesai = false;

    final String? hasil = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('transaksi')
              .doc(orderId)
              .snapshots(),
          builder: (context, snap) {
            final status =
                snap.data?.data()?['status']?.toString() ?? 'pending';

            final akhir = const [
              'settlement',
              'capture',
              'expire',
              'cancel',
              'deny',
              'failure',
            ].contains(status);

            if (akhir && !selesai) {
              selesai = true;

              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (Navigator.of(dialogContext).canPop()) {
                  Navigator.of(dialogContext).pop(status);
                }
              });
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Text('Menunggu Pembayaran'),
              content: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: _merah),
                  SizedBox(height: 16),
                  Text(
                    'Selesaikan pembayaran di halaman Midtrans, '
                    'lalu kembali ke aplikasi. Status akan diperbarui otomatis.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    selesai = true;
                    Navigator.of(dialogContext).pop('tutup');
                  },
                  child: const Text(
                    'Tutup',
                    style: TextStyle(color: _merah),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (!mounted || hasil == null) return;

    if (hasil == 'settlement' || hasil == 'capture') {
      await showSuccessDialog(context);

      if (!mounted) return;

      Navigator.pop(context, true);
    } else if (hasil == 'tutup') {
      _snack(
        'Jika Anda sudah membayar, status akan diperbarui otomatis.',
      );
    } else {
      _snack('Pembayaran dibatalkan atau kedaluwarsa.');
    }
  }

  // ==========================================================
  // TAMPILAN
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    final String nama = namaPenghuni;
    final String phone = teleponPenghuni;

    final sudahLunas = totalTagihan <= 0;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
          decoration: BoxDecoration(
            color: _abu,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: _merah),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Center(
                child: Text(
                  'Tagihan Pembayaran Kost',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 14),

              _isian('Nama Penghuni Kost', nilai: nama),
              const SizedBox(height: 8),

              _isian('Nomor WhatsApp', nilai: phone),
              const SizedBox(height: 8),

              _isian('Tanggal Jatuh Tempo', nilai: _tanggal(jatuhTempo)),
              const SizedBox(height: 8),

              _isian('Tanggal Pembayaran', nilai: _tanggal(tanggalBayar)),
              const SizedBox(height: 8),

              _isian('Harga Sewa', nilai: _rp(hargaSewa)),
              const SizedBox(height: 8),

              _isian('Jumlah Bayar', controller: _jumlahC),

              const SizedBox(height: 16),

              _ringkasan('Sisa Tagihan Awal', _rp(totalTagihan)),
              const SizedBox(height: 4),

              _ringkasan('Jumlah Bayar', _rp(jumlahBayar)),
              const SizedBox(height: 4),

              _ringkasan('Sisa Setelah Pembayaran', _rp(sisaTagihan)),

              const SizedBox(height: 14),
              const Divider(color: _merah, height: 1),

              InkWell(
                onTap: sudahLunas || proses ? null : _bayar,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pilih Metode Pembayaran',
                          style: TextStyle(fontSize: 15),
                        ),
                      ),
                      Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),

              const Divider(color: _merah, height: 1),
              const SizedBox(height: 14),

              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton(
                  onPressed: proses || sudahLunas ? null : _bayar,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _merah,
                    side: const BorderSide(color: _merah),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: proses
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _merah,
                          ),
                        )
                      : Text(
                          sudahLunas ? 'Tagihan Sudah Lunas' : 'Bayar Sekarang',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _isian(
    String label, {
    String? nilai,
    TextEditingController? controller,
  }) {
    final bool bisaDiedit = controller != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 2),
          child: Text(
            label,
            style: const TextStyle(fontSize: 11),
          ),
        ),
        TextFormField(
          key: bisaDiedit ? null : ValueKey('$label-$nilai'),
          controller: controller,
          initialValue: bisaDiedit ? null : nilai,
          readOnly: !bisaDiedit,
          keyboardType: bisaDiedit ? TextInputType.number : null,
          inputFormatters: bisaDiedit ? [_RibuanFormatter()] : null,
          style: const TextStyle(fontSize: 15),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            prefixText: bisaDiedit ? 'Rp.' : null,
            suffixIcon: bisaDiedit
                ? const Icon(Icons.edit_note, color: Colors.black87)
                : null,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _merah),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _merah),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _merah, width: 1.8),
            ),
          ),
        ),
      ],
    );
  }

  Widget _ringkasan(String label, String nilai) {
    const style = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.bold,
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: style),
        Text(nilai, style: style),
      ],
    );
  }
}