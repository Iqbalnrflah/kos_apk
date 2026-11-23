import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Memanggil Gemini API langsung dari aplikasi.
///
/// Kunci TIDAK ditulis di kode. Berikan saat menjalankan aplikasi:
///   flutter run --dart-define=GEMINI_API_KEY=KUNCI_KAMU
/// atau lewat file (jangan di-commit ke Git):
///   flutter run --dart-define-from-file=env.json
///   isi env.json: {"GEMINI_API_KEY": "KUNCI_KAMU"}
class GeminiService {
  static const String _apiKey = String.fromEnvironment('GEMINI_API_KEY');

  // Sesuaikan dengan nama model yang tertera di Google AI Studio / ai.google.dev
  static const String _model = 'gemini-3.5-flash-lite';

  static bool get tersedia => _apiKey.isNotEmpty;

  /// Mengembalikan jawaban AI, atau null jika gagal / kunci belum diisi.
  /// [riwayat]: daftar {'role': 'user' | 'model', 'text': '...'} (opsional).
  static Future<String?> balas({
    required String pesan,
    required String nama,
    required String kamar,
    int harga = 0,
    String namaKos = '',
    bool laporanBaru = false,
    List<Map<String, String>> riwayat = const [],
  }) async {
    if (!tersedia) {
      debugPrint('Gemini: kunci belum diisi (--dart-define=GEMINI_API_KEY=...)');
      return null;
    }

    try {
      final res = await http
          .post(
            Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models/$_model:generateContent',
            ),
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': _apiKey,
            },
            body: jsonEncode({
              'system_instruction': {
                'parts': [
                  {
                    'text': _petunjuk(
                      nama: nama,
                      kamar: kamar,
                      harga: harga,
                      namaKos: namaKos,
                      laporanBaru: laporanBaru,
                    ),
                  },
                ],
              },
              'contents': [
                for (final r in riwayat)
                  {
                    'role': r['role'],
                    'parts': [
                      {'text': r['text']},
                    ],
                  },
                {
                  'role': 'user',
                  'parts': [
                    {'text': pesan},
                  ],
                },
              ],
              // Batas panjang jawaban dibuat longgar agar tidak terpotong.
              'generationConfig': {
                'maxOutputTokens': 2048,
                'temperature': 0.7,
              },
            }),
          )
          .timeout(const Duration(seconds: 20));

      if (res.statusCode != 200) {
        debugPrint('Gemini ${res.statusCode}: ${res.body}');
        return null;
      }

      final data = jsonDecode(res.body);
      final kandidat = data['candidates']?[0];

      // Jawaban bisa terbagi dalam beberapa bagian: gabungkan semuanya.
      final bagian = kandidat?['content']?['parts'];
      if (bagian is! List) return null;

      final teks = bagian
          .where((p) => p is Map && p['thought'] != true)
          .map((p) => (p['text'] ?? '').toString())
          .join();

      final alasan = kandidat?['finishReason'];
      if (alasan != null && alasan != 'STOP') {
        debugPrint('Gemini finishReason: $alasan');
      }

      return teks.trim().isEmpty ? null : teks.trim();
    } catch (e) {
      debugPrint('Gemini error: $e');
      return null;
    }
  }

  // Petunjuk untuk AI: peran, konteks penghuni, dan aturan menjawab.
  static String _petunjuk({
    required String nama,
    required String kamar,
    required int harga,
    required String namaKos,
    required bool laporanBaru,
  }) {
    final buffer = StringBuffer()
      ..writeln('Kamu adalah asisten KostPay untuk penghuni kost.')
      ..writeln('Jawab dalam bahasa Indonesia yang singkat, ramah, dan mudah '
          'dipahami (maksimal sekitar 6 kalimat).')
      ..writeln()
      ..writeln('Data penghuni saat ini:')
      ..writeln('- Nama: $nama')
      ..writeln('- Kost: ${namaKos.isEmpty ? '-' : namaKos}')
      ..writeln('- Kamar: $kamar')
      ..writeln('- Tagihan sewa: Rp$harga per bulan')
      ..writeln()
      ..writeln('Panduan aplikasi: menu Home, Tagihan (untuk melihat dan '
          'membayar tagihan), Daftar, dan Notifikasi. Alamat kost ada di '
          'halaman kamar.')
      ..writeln()
      ..writeln('Aturan:')
      ..writeln('- Untuk keluhan (air, listrik, WiFi, AC, kunci, hama, dll.), '
          'beri langkah awal yang aman.')
      ..writeln('- Jika menyangkut listrik atau bau gosong, sarankan mematikan '
          'MCB dan tidak menyentuh kabel.')
      ..writeln('- Jangan menjanjikan perbaikan, jadwal, atau biaya karena itu '
          'keputusan pemilik kost.')
      ..writeln('- Jika penghuni menyampaikan keluhan tetapi belum membuat '
          'laporan, sarankan menekan tombol "Laporkan Masalah" agar tercatat '
          'dan bisa dilihat pemilik kost.')
      ..writeln('- Jika masalah butuh penanganan langsung atau belum teratasi, '
          'sarankan menekan tombol "Chat dengan Pemilik Kost" yang muncul di bawah '
          'pesanmu.')
      ..writeln('- Jika tidak tahu jawabannya, katakan terus terang. Jangan '
          'mengarang data.');

    if (laporanBaru) {
      buffer
        ..writeln()
        ..writeln('Pesan ini adalah laporan baru. Awali jawaban dengan '
            'menyatakan bahwa laporan sudah dicatat dan dapat dilihat pemilik '
            'kost, lalu beri langkah awal yang aman.');
    }

    return buffer.toString();
  }
}