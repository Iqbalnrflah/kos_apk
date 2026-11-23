import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:kospay_dart/pemilik/main_page.dart';
import 'package:kospay_dart/penghuni/home_page_penghuni.dart';
import '../widgets/costum_dialog.dart';
import '../services/notifikasi_service.dart';

const Color kRed = Color(0xFF9E182B);
const Color kBg = Color(0xFFE8DEDF);
const String kSerif = 'serif'; // ganti ke font custom/google_fonts jika perlu

/// Bentuk header: tepi atas melengkung ke bawah, tepi bawah melengkung ke atas.
class HeaderClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path();
    path.moveTo(0, 40);
    // Latar terang atas menekan ke bawah (tengah paling dalam)
    path.quadraticBezierTo(w / 2, 160, w, 40);
    path.lineTo(w, h);
    // Latar terang bawah menekan ke atas (tengah paling tinggi)
    path.quadraticBezierTo(w / 2, h - 110, 0, h);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => true;
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  AuthPageState createState() => AuthPageState();
}

class AuthPageState extends State<AuthPage> {
  bool isLogin = true;
  bool isLoading = false;
  bool showPassword = false;
  bool showConfirmPassword = false;
  bool isCheckingSession = true;

  String role = "penghuni";
  int failedLoginAttempts = 0;
  DateTime? lockUntil;

  final email = TextEditingController();
  final password = TextEditingController();
  final nama = TextEditingController();
  final phone = TextEditingController();
  final confirmPassword = TextEditingController();
  final passwordFocus = FocusNode();

  bool isPasswordComplex(String password) {
    return password.length >= 8 &&
        password.contains(RegExp(r'[A-Z]')) &&
        password.contains(RegExp(r'[a-z]')) &&
        password.contains(RegExp(r'[0-9]')) &&
        password.contains(RegExp(r'[!@#$%^&*(),.?":{}|<>]'));
  }

  @override
  void initState() {
    super.initState();
    passwordFocus.addListener(() => setState(() {}));
    _cekSesi();
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    nama.dispose();
    phone.dispose();
    confirmPassword.dispose();
    passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _cekSesi() async {
    final currentUser = FirebaseAuth.instance.currentUser;

    if (currentUser == null) {
      if (mounted) setState(() => isCheckingSession = false);
      return;
    }

    try {
      final data = await FirebaseFirestore.instance
          .collection('users')
          .doc(currentUser.uid)
          .get();

      // Akun ada di Auth tapi datanya tidak ada di Firestore.
      if (!data.exists) {
        await FirebaseAuth.instance.signOut();
        if (mounted) setState(() => isCheckingSession = false);
        return;
      }

      final userData = data.data() as Map<String, dynamic>;
      final String userRole = userData['role'] ?? 'penghuni';
      await NotificationService.saveToken();

      if (!mounted) return;

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) =>
              userRole == 'pemilik' ? MainPage() : HomePenghuni(),
        ),
        (route) => false,
      );
    } catch (e) {
      if (mounted) setState(() => isCheckingSession = false);
    }
  }

  Future<void> login() async {
    if (lockUntil != null && DateTime.now().isBefore(lockUntil!)) {
      int remainingMinutes =
          lockUntil!.difference(DateTime.now()).inMinutes + 1;
      await showCustomDialog(
        context: context,
        icon: Icons.lock,
        color: Colors.red,
        title: "Akun Dikunci",
        subtitle:
            "Terlalu banyak percobaan login gagal. Coba lagi dalam $remainingMinutes menit.",
      );
      return;
    }
    setState(() => isLoading = true);
    try {
      UserCredential user =
          await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.text.trim(),
        password: password.text.trim(),
      );
      failedLoginAttempts = 0;
      lockUntil = null;
      DocumentSnapshot data = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.user!.uid)
          .get();
      if (!data.exists) {
        throw Exception("Data user tidak ditemukan");
      }

      Map<String, dynamic> userData = data.data() as Map<String, dynamic>;
      String userRole = userData['role'] ?? "penghuni";
      await NotificationService.saveToken();
      Widget targetPage =
          userRole == "pemilik" ? MainPage() : HomePenghuni();

      if (!mounted) return;
      setState(() => isLoading = false);
      await showCustomDialog(
        context: context,
        icon: Icons.check_circle,
        color: Colors.green,
        title: "Login Berhasil",
        subtitle: "Selamat datang kembali",
      );

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => targetPage),
        (route) => false,
      );
    } catch (e) {
      failedLoginAttempts++;
      if (failedLoginAttempts >= 5) {
        lockUntil = DateTime.now().add(const Duration(minutes: 15));
      }
      if (!mounted) return;
      setState(() => isLoading = false);
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.red,
        title: "Login Gagal",
        subtitle:
            "Email atau password salah\nPercobaan ke-$failedLoginAttempts dari 5",
      );
    }
  }

  Future<void> register() async {
    if (password.text != confirmPassword.text) {
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.orange,
        title: "Password Tidak Cocok",
        subtitle: "Password dan konfirmasi password tidak cocok",
      );
      return;
    }

    if (!isPasswordComplex(password.text)) {
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.orange,
        title: "Password Tidak Kompleks",
        subtitle:
            "Password minimal 8 karakter dan harus mengandung huruf besar, huruf kecil, angka, dan simbol",
      );
      return;
    }

    setState(() => isLoading = true);
    try {
      UserCredential user =
          await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email.text.trim(),
        password: password.text.trim(),
      );
      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.user!.uid)
          .set({
        'email': email.text.trim(),
        'role': role,
        'nama': nama.text,
        'phone': phone.text,
      });
      if (!mounted) return;
      setState(() => isLoading = false);
      await showCustomDialog(
        context: context,
        icon: Icons.check_circle,
        color: Colors.green,
        title: "Registrasi Berhasil",
        subtitle: "Silakan login dengan akun Anda",
      );
      if (!mounted) return;
      setState(() => isLogin = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => isLoading = false);
      String message = "Register gagal";
      if (e.toString().contains('email-already-in-use')) {
        message = "Email sudah terdaftar";
      }
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.red,
        title: "Registrasi Gagal",
        subtitle: message,
      );
    }
  }

  Future<void> lupaPassword() async {
    if (email.text.trim().isEmpty) {
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.orange,
        title: "Email Kosong",
        subtitle: "Isi email terlebih dahulu untuk reset kata sandi",
      );
      return;
    }
    try {
      await FirebaseAuth.instance
          .sendPasswordResetEmail(email: email.text.trim());
      if (!mounted) return;
      await showCustomDialog(
        context: context,
        icon: Icons.check_circle,
        color: Colors.green,
        title: "Email Terkirim",
        subtitle: "Cek email Anda untuk mengatur ulang kata sandi",
      );
    } catch (e) {
      if (!mounted) return;
      await showCustomDialog(
        context: context,
        icon: Icons.error,
        color: Colors.red,
        title: "Gagal",
        subtitle: "Tidak dapat mengirim email reset kata sandi",
      );
    }
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    if (isCheckingSession) {
      return const Scaffold(
        backgroundColor: kBg,
        body: Center(child: CircularProgressIndicator(color: kRed)),
      );
    }

    return Scaffold(
      backgroundColor: kBg,
      body: SingleChildScrollView(
        child: Column(
          children: [
            _header(),
            _roleTabs(),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  if (!isLogin) ...[
                    _field(nama, "Nama Lengkap"),
                    _field(email, "Email",
                        type: TextInputType.emailAddress),
                    _field(phone, "Nomor Handphone",
                        type: TextInputType.phone),
                    _passwordField(password, "Kata Sandi", showPassword,
                        () => setState(() => showPassword = !showPassword),
                        focusNode: passwordFocus,
                        onChanged: (_) => setState(() {})),
                    _passwordRules(),
                    _passwordField(
                        confirmPassword,
                        "Konfirmasi Kata Sandi",
                        showConfirmPassword,
                        () => setState(
                            () => showConfirmPassword = !showConfirmPassword)),
                  ] else ...[
                    _field(email, "Email",
                        type: TextInputType.emailAddress),
                    _passwordField(password, "Kata Sandi", showPassword,
                        () => setState(() => showPassword = !showPassword)),
                    Align(
                      alignment: Alignment.centerRight,
                      child: GestureDetector(
                        onTap: lupaPassword,
                        child: const Text(
                          "Lupa kata sandi?",
                          style: TextStyle(
                            fontFamily: kSerif,
                            fontSize: 15,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                    ),
                  ],
                  SizedBox(height: isLogin ? 50 : 22),
                  _submitButton(),
                  if (!isLogin) ...[
                    const SizedBox(height: 18),
                    _socialButtons(),
                  ],
                  const SizedBox(height: 18),
                  _switchText(),
                  const SizedBox(height: 30),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return ClipPath(
      clipper: HeaderClipper(),
      child: Container(
        width: double.infinity,
        height: 250,
        color: kRed,
        alignment: const Alignment(0, 0.15),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(
            isLogin ? "MASUK" : "DAFTAR",
            key: ValueKey(isLogin),
            style: const TextStyle(
              fontFamily: kSerif,
              color: Colors.white,
              fontSize: 38,
              letterSpacing: 1,
            ),
          ),
        ),
      ),
    );
  }

  Widget _roleTabs() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _roleTab("penghuni", "PENGHUNI"),
        const SizedBox(width: 28),
        _roleTab("pemilik", "PEMILIK KOST"),
      ],
    );
  }

  Widget _roleTab(String value, String label) {
    final selected = role == value;
    return GestureDetector(
      onTap: () => setState(() => role = value),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: kSerif,
          fontSize: 16,
          fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          color: selected ? Colors.black : Colors.black45,
        ),
      ),
    );
  }

  InputDecoration _decoration(String hint, {Widget? suffix}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
        fontFamily: kSerif,
        fontSize: 16,
        color: Colors.black54,
      ),
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      suffixIcon: suffix,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
    );
  }

  Widget _field(TextEditingController c, String hint,
      {TextInputType type = TextInputType.text}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        keyboardType: type,
        decoration: _decoration(hint),
      ),
    );
  }

  Widget _passwordField(TextEditingController c, String hint, bool visible,
      VoidCallback onToggle,
      {FocusNode? focusNode, ValueChanged<String>? onChanged}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        focusNode: focusNode,
        onChanged: onChanged,
        obscureText: !visible,
        decoration: _decoration(
          hint,
          suffix: IconButton(
            icon: Icon(
              visible ? Icons.visibility : Icons.visibility_off,
              size: 18,
              color: Colors.black45,
            ),
            onPressed: onToggle,
          ),
        ),
      ),
    );
  }

  // Daftar syarat password, muncul saat kolom diisi/difokuskan.
  Widget _passwordRules() {
    final pw = password.text;
    if (!passwordFocus.hasFocus && pw.isEmpty) return const SizedBox.shrink();

    final rules = <MapEntry<String, bool>>[
      MapEntry("Minimal 8 karakter", pw.length >= 8),
      MapEntry("Huruf besar (A-Z)", pw.contains(RegExp(r'[A-Z]'))),
      MapEntry("Huruf kecil (a-z)", pw.contains(RegExp(r'[a-z]'))),
      MapEntry("Angka (0-9)", pw.contains(RegExp(r'[0-9]'))),
      MapEntry("Simbol (!@#\$%^&*)",
          pw.contains(RegExp(r'[!@#$%^&*(),.?":{}|<>]'))),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Kata sandi wajib mengandung:",
            style: TextStyle(
              fontFamily: kSerif,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          for (final r in rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(
                    r.value ? Icons.check_circle : Icons.cancel,
                    size: 18,
                    color: r.value ? Colors.green : Colors.red.shade300,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    r.key,
                    style: TextStyle(
                      fontFamily: kSerif,
                      fontSize: 14,
                      color: r.value ? Colors.green.shade700 : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _submitButton() {
    return SizedBox(
      width: 150,
      height: 44,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: kRed,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: isLoading ? null : (isLogin ? login : register),
        child: isLoading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2),
              )
            : Text(
                isLogin ? "Masuk" : "Daftar",
                style: const TextStyle(
                  fontFamily: kSerif,
                  fontSize: 19,
                  color: Colors.white,
                ),
              ),
      ),
    );
  }

  // Ikon placeholder. Ganti dengan Image.asset logo Instagram/Google
  // dan sambungkan ke login sosial jika sudah dibuat.
  Widget _socialButtons() {
    Widget circle(Widget child) => Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: child,
        );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        circle(const Icon(Icons.camera_alt_outlined,
            color: Color(0xFFC13584), size: 22)),
        const SizedBox(width: 30),
        circle(const Text(
          "G",
          style: TextStyle(
            color: Color(0xFF4285F4),
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        )),
      ],
    );
  }

  Widget _switchText() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          isLogin ? "Belum punya akun? " : "Sudah punya akun? ",
          style: const TextStyle(fontFamily: kSerif, fontSize: 15),
        ),
        GestureDetector(
          onTap: () => setState(() => isLogin = !isLogin),
          child: Text(
            isLogin ? "Daftar" : "Masuk",
            style: const TextStyle(
              fontFamily: kSerif,
              fontSize: 15,
              color: kRed,
              decoration: TextDecoration.underline,
              decorationColor: kRed,
            ),
          ),
        ),
      ],
    );
  }
}