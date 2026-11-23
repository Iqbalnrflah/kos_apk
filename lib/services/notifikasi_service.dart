
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../firebase_options.dart';

final FlutterLocalNotificationsPlugin localNotifications =
    FlutterLocalNotificationsPlugin();

const AndroidNotificationChannel notificationChannel =
    AndroidNotificationChannel(
  'kospay_notifications',
  'Notifikasi KostPay',
  description: 'Notifikasi pembayaran dan laporan KostPay',
  importance: Importance.max,
);

/// Handler untuk pesan ketika aplikasi berada di background/terminated.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(
    RemoteMessage message) async {
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  debugPrint('Background notification: ${message.messageId}');
}

class NotificationService {
  static final FirebaseMessaging _messaging =
      FirebaseMessaging.instance;

  static final FirebaseFirestore _firestore =
      FirebaseFirestore.instance;

  /// Inisialisasi FCM dan notifikasi lokal.
  static Future<void> initialize() async {
    // Meminta izin notifikasi.
    await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    // Inisialisasi notifikasi lokal.
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const initializationSettings = InitializationSettings(
      android: androidSettings,
      iOS: DarwinInitializationSettings(),
    );

    await localNotifications.initialize(
      settings: initializationSettings,
    );

    // Membuat channel Android.
    final androidPlugin = localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    await androidPlugin?.createNotificationChannel(
      notificationChannel,
    );

    // Menampilkan notifikasi ketika aplikasi terbuka.
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      showNotification(message);
    });

    // Ketika pengguna menekan notifikasi.
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('Notifikasi dibuka: ${message.data}');
    });

    // Memperbarui token jika token FCM berubah.
    _messaging.onTokenRefresh.listen((newToken) async {
      await saveToken(newToken);
    });

    debugPrint('FCM berhasil diinisialisasi');
  }

  /// Menyimpan token FCM berdasarkan UID pengguna.
  static Future<void> saveToken([String? token]) async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        debugPrint('Token belum disimpan: pengguna belum login');
        return;
      }

      final fcmToken = token ?? await _messaging.getToken();

      if (fcmToken == null || fcmToken.isEmpty) {
        debugPrint('Token FCM tidak ditemukan');
        return;
      }

      final userDoc = await _firestore
          .collection('users')
          .doc(user.uid)
          .get();

      if (!userDoc.exists) {
        debugPrint('Data pengguna tidak ditemukan');
        return;
      }

      final userData = userDoc.data()!;
      final role = userData['role'] ?? 'penghuni';

      await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('fcmTokens')
          .doc(fcmToken)
          .set({
        'token': fcmToken,
        'role': role,
        'updatedAt': FieldValue.serverTimestamp(),
        'platform': Platform.isAndroid ? 'android' : 'ios',
      });

      debugPrint('Token FCM berhasil disimpan untuk ${user.uid}');
    } catch (e) {
      debugPrint('Gagal menyimpan token FCM: $e');
    }
  }

  /// Menampilkan notifikasi saat aplikasi sedang terbuka.
  static Future<void> showNotification(RemoteMessage message) async {
    final notification = message.notification;

    final title = notification?.title ??
        message.data['title'] ??
        'KostPay';

    final body = notification?.body ??
        message.data['body'] ??
        'Anda memiliki notifikasi baru';

      await localNotifications.show(
        id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            notificationChannel.id,
            notificationChannel.name,
            channelDescription: notificationChannel.description,
            importance: Importance.max,
            priority: Priority.high,
            icon: '@mipmap/ic_launcher',
          ),
        ),
      );
  }
}
