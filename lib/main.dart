import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:google_fonts/google_fonts.dart';
import 'pemilik/register_page.dart';
import 'penghuni/daftar_penghuni.dart';
import 'penghuni/home_content.dart';
import 'package:kospay_dart/widgets/splash.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'services/notifikasi_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  FirebaseMessaging.onBackgroundMessage(
    firebaseMessagingBackgroundHandler,
  );

  await NotificationService.initialize();

  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(
        fontFamily: 'Domine',
      ),
      debugShowCheckedModeBanner: false,
      home: SplashPage(),
      routes: {
        '/home_content': (context) => HomeContent(),
      },
    );
  }
}