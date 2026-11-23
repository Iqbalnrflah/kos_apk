import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import '../widgets/bg_abang.dart';

class TambahKamarPage extends StatefulWidget {
  const TambahKamarPage({super.key});

  @override
  State<TambahKamarPage> createState() => _TambahKamarPageState();
}

class _TambahKamarPageState extends State<TambahKamarPage> {
  static const Color warnaMerah = Color(0xFF9E182B);

  // Pilihan checkbox (label + ikon)
  static const _fasBersama = <String, IconData>{
    'Dapur': Icons.kitchen_outlined,
    'Mesin cuci': Icons.local_laundry_service_outlined,
    'Wifi': Icons.wifi,
    'Microwave': Icons.microwave_outlined,
    'Kulkas': Icons.kitchen,
    'Dispenser': Icons.water_drop_outlined,
    'Akses Kunci': Icons.vpn_key_outlined,
    'TV': Icons.tv,
    'Kamar Mandi Luar': Icons.bathtub_outlined,
    'Keamanan': Icons.security_outlined,
  };

  static const _fasKamar = <String, IconData>{
    'Lemari': Icons.door_sliding_outlined,
    'Kursi': Icons.chair_alt_outlined,
    'Kipas Angin': Icons.mode_fan_off_outlined,
    'Wastafel': Icons.wash_outlined,
    'Kasur': Icons.bed_outlined,
    'Meja Belajar': Icons.desk_outlined,
    'AC': Icons.ac_unit,
    'TV ': Icons.tv,
    'Kamar Mandi Dalam': Icons.bathtub_outlined,
  };

  static const _fasMandi = <String, IconData?>{
    'Wc Duduk': null,
    'Shower': null,
    'Jet Shower': null,
    'Air Panas': null,
    'Wc Jongkok': null,
    'Bathup': null,
    'Keset Toilet': null,
    'Wastafel ': null,
  };

  static const _parkirOpsi = <String, IconData>{
    'Motor': Icons.two_wheeler,
    'Mobil': Icons.directions_car_outlined,
    'Sepeda': Icons.pedal_bike,
  };

  final _picker = ImagePicker();

  final _namaC = TextEditingController();
  final _deskripsiC = TextEditingController();
  final _hargaC = TextEditingController();
  final _sekitarC = TextEditingController();
  final _alamatC = TextEditingController();

  String _jenis = 'Campur';
  String _sewa = 'Bulan';
  int _jumlahKamar = 0;

  final Set<String> _pBersama = {};
  final Set<String> _pKamar = {};
  final Set<String> _pMandi = {};
  final Set<String> _pParkir = {};

  String? _fotoUtama; // base64
  final List<String> _fotoLain = []; // base64

  final MapController _mapC = MapController();
  LatLng? _titik;

  bool _menyimpan = false;

  @override
  void dispose() {
    _namaC.dispose();
    _deskripsiC.dispose();
    _hargaC.dispose();
    _sekitarC.dispose();
    _alamatC.dispose();
    super.dispose();
  }

  // ==========================================================
  // FOTO
  // ==========================================================
  Future<String?> _ambilFoto() async {
    final XFile? x = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800, // kecilkan agar dokumen Firestore (maks 1 MB) aman
      imageQuality: 60,
    );
    if (x == null) return null;
    return base64Encode(await x.readAsBytes());
  }

  Future<void> _pilihFotoUtama() async {
    final b64 = await _ambilFoto();
    if (b64 != null && mounted) setState(() => _fotoUtama = b64);
  }

  Future<void> _tambahFotoLain() async {
    final b64 = await _ambilFoto();
    if (b64 != null && mounted) setState(() => _fotoLain.add(b64));
  }

  // ==========================================================
  // SIMPAN
  // ==========================================================
  void _pesan(String teks) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(teks)));
  }

  Future<void> _simpan() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return _pesan('Silakan login terlebih dahulu');
    if (_fotoUtama == null) return _pesan('Foto kost belum dipilih');
    if (_namaC.text.trim().isEmpty) return _pesan('Nama kost wajib diisi');
    if (_jumlahKamar < 1) return _pesan('Jumlah kamar minimal 1');
    if (_hargaC.text.trim().isEmpty) return _pesan('Harga sewa wajib diisi');
    if (_alamatC.text.trim().isEmpty) return _pesan('Alamat kost wajib diisi');
    if (_titik == null) return _pesan('Pilih titik lokasi pada peta');

    setState(() => _menyimpan = true);
    try {
      final db = FirebaseFirestore.instance;
      final kostRef = db.collection('kost').doc();
      final int harga = int.tryParse(_hargaC.text.replaceAll('.', '')) ?? 0;
      final batch = db.batch();

      batch.set(kostRef, {
        'owner_id': uid,
        'nama_kos': _namaC.text.trim(),
        'tipe_kamar': _jenis,
        'jumlah_kamar': _jumlahKamar,
        'deskripsi': _deskripsiC.text.trim(),
        'harga': int.tryParse(_hargaC.text.replaceAll('.', '')) ?? 0,
        'sewa': _sewa,
        'fasilitas_sekitar': _sekitarC.text.trim(),
        'fasilitas_bersama': _pBersama.toList(),
        'fasilitas_kamar': _pKamar.map((e) => e.trim()).toList(),
        'fasilitas_kamar_mandi': _pMandi.map((e) => e.trim()).toList(),
        'parkir': _pParkir.toList(),
        'alamat': _alamatC.text.trim(),
        'latitude': _titik!.latitude,
        'longitude': _titik!.longitude,
        'foto_kos': _fotoUtama,
        'foto_lainnya': _fotoLain,
        'created_at': Timestamp.now(),
      });

      // Buat dokumen kamar (A, B, C, ...) agar muncul di halaman penghuni.
      for (int i = 0; i < _jumlahKamar; i++) {
        final huruf = _hurufKamar(i);
        batch.set(kostRef.collection('kamar').doc(), {
          'nomor_kamar': i + 1,
          'nama_kamar': 'Kamar $huruf',
          'No_Kamar': huruf,
          'status': 'kosong',
          'harga': harga,
          'kosId': kostRef.id,
          'ownerId': uid,
          'created_at': Timestamp.now(),
        });
      }

      await batch.commit();
      if (!mounted) return;
      _pesan('Kost berhasil ditambahkan');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) _pesan('Gagal menyimpan: $e');
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  // ==========================================================
  // BUILD
  // ==========================================================
  // 0 -> A, 1 -> B, ... 25 -> Z, 26 -> AA
  static String _hurufKamar(int i) {
    String hasil = '';
    int n = i;
    do {
      hasil = String.fromCharCode(65 + n % 26) + hasil;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return hasil;
  }

  @override
  Widget build(BuildContext context) {
    final double statusBar = MediaQuery.of(context).padding.top;
    final double bawah = MediaQuery.of(context).padding.bottom;
    final double topForm = statusBar + 120;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SizedBox.expand(
        child: Stack(
          children: [
            // HEADER MERAH
            BackgroundMerah(
              height: topForm + 60,
              child: Padding(
                padding: EdgeInsets.only(top: statusBar),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(-12, 0),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.arrow_back,
                                color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Padding(
                      padding: EdgeInsets.only(left: 16),
                      child: Text(
                        'Tambahkan Data Kost\nAnda Di Sini !',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          height: 1.15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // FORM + TOMBOL
            Positioned(
              top: topForm,
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.black12),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black12,
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: _buildForm(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bawah),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _menyimpan ? null : _simpan,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: warnaMerah,
                          foregroundColor: Colors.white,
                          elevation: 3,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _menyimpan
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : const Text(
                                'Selesai',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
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

  Widget _buildForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ---------- FOTO + NAMA / JENIS / JUMLAH / DESKRIPSI ----------
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _kotakFoto(),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Nama Kost'),
                  _input(_namaC, 'masukan nama kost anda'),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _label('Jenis Kost'),
                            _dropdown(
                              _jenis,
                              const ['Campur', 'Putra', 'Putri'],
                              (v) => setState(() => _jenis = v),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _label('Jumlah Kamar'),
                            _stepper(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _label('Deskripsi'),
                  _input(_deskripsiC, 'Tambahkan deskripsi kost'),
                ],
              ),
            ),
          ],
        ),

        // TAMBAHAN: foto lainnya (dipakai carousel di daftar kost)
        const SizedBox(height: 10),
        _label('Foto Lainnya'),
        _barisFotoLain(),

        const SizedBox(height: 10),

        // ---------- HARGA + SEWA ----------
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Harga Sewa'),
                  _input(
                    _hargaC,
                    'Rp. 0',
                    keyboard: TextInputType.number,
                    formatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Sewa'),
                  _dropdown(
                    _sewa,
                    const ['Hari', 'Minggu', 'Bulan', 'Tahun'],
                    (v) => setState(() => _sewa = v),
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),
        _label('Fasilitas Sekitar'),
        _input(_sekitarC,
            'Tambahkan fasilitas terdekat, seperti; Mininarket, Pasar, dll.'),

        const SizedBox(height: 12),
        _judul('Fasilitas Bersama'),
        _pilihan(_fasBersama, _pBersama),

        const SizedBox(height: 10),
        _judul('Fasilitas Kamar'),
        _pilihan(_fasKamar, _pKamar),

        const SizedBox(height: 10),
        _judul('Fasilitas Kamar Mandi'),
        _pilihan(_fasMandi, _pMandi, lebar: 0.25),

        const SizedBox(height: 10),
        _judul('Parkir'),
        _pilihan(_parkirOpsi, _pParkir),

        const SizedBox(height: 10),
        _label('Alamat Kost'),
        _input(_alamatC, 'Tambahkan Alamat Kost Anda Disini'),

        const SizedBox(height: 10),
        const Row(
          children: [
            Icon(Icons.location_on_outlined, color: warnaMerah),
            SizedBox(width: 6),
            Text(
              'Tambahkan Lokasi',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _peta(),
      ],
    );
  }

  // ==========================================================
  // KOMPONEN
  // ==========================================================
  Widget _kotakFoto() {
    return GestureDetector(
      onTap: _pilihFotoUtama,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 120,
          height: 130,
          color: const Color(0xFFEDEDED),
          child: _fotoUtama == null
              ? Center(
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.add_a_photo_outlined,
                        size: 30, color: Colors.grey.shade600),
                  ),
                )
              : Image.memory(
                  base64Decode(_fotoUtama!),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
        ),
      ),
    );
  }

  Widget _barisFotoLain() {
    return SizedBox(
      height: 64,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          GestureDetector(
            onTap: _tambahFotoLain,
            child: Container(
              width: 64,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEDEDED),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.add, color: Colors.grey.shade600),
            ),
          ),
          for (int i = 0; i < _fotoLain.length; i++)
            Stack(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  margin: const EdgeInsets.only(right: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      base64Decode(_fotoLain[i]),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 8,
                  child: GestureDetector(
                    onTap: () => setState(() => _fotoLain.removeAt(i)),
                    child: const CircleAvatar(
                      radius: 9,
                      backgroundColor: Colors.black54,
                      child: Icon(Icons.close, size: 12, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text(t, style: const TextStyle(fontSize: 13)),
      );

  Widget _judul(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          t,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      );

  Widget _input(
    TextEditingController c,
    String hint, {
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
  }) {
    return SizedBox(
      height: 34,
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        inputFormatters: formatters,
        style: const TextStyle(fontSize: 12),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 11, color: Colors.grey.shade500),
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: Colors.grey.shade500),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: Colors.grey.shade500),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: warnaMerah),
          ),
        ),
      ),
    );
  }

  Widget _dropdown(
    String value,
    List<String> items,
    ValueChanged<String> onChanged,
  ) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade500),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          isDense: true,
          style: const TextStyle(fontSize: 12, color: Colors.black),
          items: items
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }

  Widget _stepper() {
    return Container(
      height: 34,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade500),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () {
                if (_jumlahKamar > 0) setState(() => _jumlahKamar--);
              },
              child: const Center(
                child: Text('-',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          Text('$_jumlahKamar', style: const TextStyle(fontSize: 14)),
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _jumlahKamar++),
              child: const Center(
                child: Text('+',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Grup checkbox kecil dengan ikon, tersusun otomatis (Wrap).
  Widget _pilihan(
    Map<String, IconData?> opsi,
    Set<String> terpilih, {
    double lebar = 0.0,
  }) {
    return Wrap(
      spacing: 14,
      runSpacing: 8,
      children: opsi.entries.map((e) {
        final aktif = terpilih.contains(e.key);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() {
            aktif ? terpilih.remove(e.key) : terpilih.add(e.key);
          }),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: aktif ? warnaMerah : Colors.white,
                  border: Border.all(
                    color: aktif ? warnaMerah : Colors.grey.shade600,
                  ),
                ),
                child: aktif
                    ? const Icon(Icons.check, size: 10, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 4),
              if (e.value != null) ...[
                Icon(e.value, size: 14),
                const SizedBox(width: 3),
              ],
              Text(e.key.trim(), style: const TextStyle(fontSize: 11)),
            ],
          ),
        );
      }).toList(),
    );
  }

  // Peta: ketuk untuk menaruh pin lokasi.
  Widget _peta() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 180,
        child: FlutterMap(
          mapController: _mapC,
          options: MapOptions(
            // Awal: Cirebon. Ketuk peta untuk memilih titik.
            initialCenter: _titik ?? const LatLng(-6.7063, 108.5570),
            initialZoom: 14,
            onTap: (_, p) => setState(() => _titik = p),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              // GANTI dengan applicationId aplikasimu.
              userAgentPackageName: 'com.example.nama_app_kamu',
            ),
            if (_titik != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _titik!,
                    width: 40,
                    height: 40,
                    alignment: Alignment.topCenter,
                    child: const Icon(
                      Icons.location_pin,
                      color: warnaMerah,
                      size: 40,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}