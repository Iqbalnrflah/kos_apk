import 'package:cloud_functions/cloud_functions.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/success_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const Color _merah = Color(0xFF9E182B);
const Color _abu = Color(0xFFEFEFEF);
const String _regionFunctions = 'asia-southeast2';

// ============================================================
// UTILITAS
// ============================================================

// 500000 -> 500.000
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

// Contoh: 20/01/2025
String _tanggal(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/'
    '${d.month.toString().padLeft(2, '0')}/'
    '${d.year}';

// Memberi titik ribuan saat mengetik: 400000 -> 400.000
class _RibuanFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue(text: '');
    final hasil = _titik(int.parse(digits));
    return TextEditingValue(
      text: hasil,
      selection: TextSelection.collapsed(offset: hasil.length),
    );
  }
}

// ============================================================
// HALAMAN: TAGIHAN PEMBAYARAN KOST
// ============================================================
class DetailTagihanPage extends StatefulWidget {
  final Map<String, dynamic> data;
  final String kosId;
  final String kamarId;

  const DetailTagihanPage({
    super.key,
    required this.data,
    required this.kosId,
    required this.kamarId,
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

    hargaSewa = _toInt(d['harga']);

    // Kalau sebelumnya sudah dicicil, tagihan = sisa yang belum dibayar.
    final sisa = _toInt(d['sisa_tagihan']);
    totalTagihan = sisa > 0 ? sisa : hargaSewa;

    // Jatuh tempo: sama seperti perhitungan di daftar tagihan
    // (bulan berikutnya dari tanggal masuk).
    final raw = d['tanggal_masuk'];
    final tglMasuk = raw is Timestamp ? raw.toDate() : DateTime.now();
    jatuhTempo = DateTime(
      tglMasuk.month == 12 ? tglMasuk.year + 1 : tglMasuk.year,
      tglMasuk.month == 12 ? 1 : tglMasuk.month + 1,
      tglMasuk.day,
    );

    // Jumlah bayar awal = total tagihan (bisa diubah untuk mencicil).
    _jumlahC.text = _titik(totalTagihan);
    _jumlahC.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _jumlahC.dispose();
    super.dispose();
  }

  void _snack(String pesan) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(pesan)),
    );
  }

  bool _jumlahValid() {
    if (totalTagihan <= 0) {
      _snack("Tagihan tidak valid");
      return false;
    }
    if (jumlahBayar <= 0) {
      _snack("Masukkan jumlah bayar");
      return false;
    }
    if (jumlahBayar > totalTagihan) {
      _snack("Jumlah bayar melebihi total tagihan");
      return false;
    }
    return true;
  }

  // ==========================================================
  // PEMBAYARAN MIDTRANS
  // 1) Cloud Function membuat transaksi Snap (server key aman di server)
  // 2) Halaman pembayaran Midtrans dibuka (QRIS, e-wallet, transfer bank, dll.)
  // 3) Webhook Midtrans mencatat pembayaran; aplikasi menunggu lewat Firestore
  // ==========================================================
  Future<void> _bayar() async {
    if (proses || !_jumlahValid()) return;

    setState(() => proses = true);
    try {
      final fn = FirebaseFunctions.instanceFor(region: _regionFunctions)
          .httpsCallable('buatPembayaran');
      final res = await fn.call({
        'kosId': widget.kosId,
        'kamarId': widget.kamarId,
        'jumlah': jumlahBayar,
      });

      final hasil = Map<String, dynamic>.from(res.data as Map);
      final String orderId = hasil['orderId'].toString();
      final String url = hasil['redirectUrl'].toString();

      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) throw Exception('Tidak bisa membuka halaman pembayaran');

      if (!mounted) return;
      await _tungguPembayaran(orderId);
    } on FirebaseFunctionsException catch (e) {
      _snack(e.message ?? 'Gagal membuat pembayaran');
    } catch (e) {
      _snack('Error: $e');
    } finally {
      if (mounted) setState(() => proses = false);
    }
  }

  // Menunggu status transaksi berubah (diisi oleh webhook Midtrans).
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
            final status = snap.data?.data()?['status']?.toString() ?? 'pending';
            final akhir = const [
              'settlement',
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
                    'Selesaikan pembayaran di halaman Midtrans, lalu kembali '
                    'ke aplikasi. Status akan diperbarui otomatis.',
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

    if (hasil == 'settlement') {
      await showSuccessDialog(context);
      if (!mounted) return;
      Navigator.pop(context, true);
    } else if (hasil == 'tutup') {
      _snack('Jika Anda sudah membayar, status akan diperbarui otomatis.');
    } else {
      _snack('Pembayaran dibatalkan atau kedaluwarsa.');
    }
  }

  // ==========================================================
  // TAMPILAN
  // ==========================================================
  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final String nama = (data['penghuni_nama'] ?? "-").toString();
    final String phone = (data['penghuni_phone'] ?? "-").toString();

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
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
              _ringkasan('Total tagihan', _rp(totalTagihan)),
              const SizedBox(height: 4),
              _ringkasan('Jumlah Bayar', _rp(jumlahBayar)),
              const SizedBox(height: 4),
              _ringkasan('Sisa Tagihan', _rp(sisaTagihan)),

              const SizedBox(height: 14),
              const Divider(color: _merah, height: 1),
              InkWell(
                onTap: _bayar,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pilih Metode Pembayaran',
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                      const Icon(Icons.chevron_right),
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
                  onPressed: proses ? null : _bayar,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _merah,
                    side: const BorderSide(color: _merah),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Bayar Sekarang',
                    style: TextStyle(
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

  // Kolom dengan label kecil di atasnya. Tanpa controller = hanya baca.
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
          child: Text(label, style: const TextStyle(fontSize: 11)),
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
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
    const style = TextStyle(fontSize: 15, fontWeight: FontWeight.bold);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: style),
        Text(nilai, style: style),
      ],
    );
  }
}