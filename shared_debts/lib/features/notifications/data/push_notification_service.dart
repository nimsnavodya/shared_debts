import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../groups/data/group_service.dart';

/// High-importance Android notification channel shared by FCM payloads and
/// foreground local notifications.
const String kSharevelPaymentsChannelId = 'sharevel_payments';

/// Top-level background message handler required by Firebase Cloud Messaging.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (e) {
    debugPrint('PushNotificationService: background init error: $e');
  }
}

/// Destination parsed from an incoming push notification payload.
class PushNavigationTarget {
  const PushNavigationTarget({
    required this.groupId,
    this.paymentId,
    this.debtId,
    this.type,
  });

  final String groupId;
  final String? paymentId;
  final String? debtId;
  final String? type;

  static PushNavigationTarget? fromMap(Map<String, dynamic> map) {
    final groupId = (map['groupId'] as String?)?.trim() ?? '';
    if (groupId.isEmpty) return null;
    final paymentIdRaw = (map['paymentId'] as String?)?.trim();
    final debtIdRaw = (map['debtId'] as String?)?.trim();
    final typeRaw = (map['type'] as String?)?.trim();
    return PushNavigationTarget(
      groupId: groupId,
      paymentId:
          (paymentIdRaw != null && paymentIdRaw.isNotEmpty) ? paymentIdRaw : null,
      debtId: (debtIdRaw != null && debtIdRaw.isNotEmpty) ? debtIdRaw : null,
      type: (typeRaw != null && typeRaw.isNotEmpty) ? typeRaw : null,
    );
  }

  String toPayloadJson() => jsonEncode({
        'groupId': groupId,
        if (paymentId != null) 'paymentId': paymentId,
        if (debtId != null) 'debtId': debtId,
        if (type != null) 'type': type,
      });

  static PushNavigationTarget? fromPayloadJson(String? payload) {
    if (payload == null || payload.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) {
        return fromMap(decoded);
      }
      if (decoded is Map) {
        return fromMap(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}

/// Simple representation of a received FCM push message for testability.
class IncomingPushMessage {
  const IncomingPushMessage({
    this.title,
    this.body,
    this.data = const {},
  });

  final String? title;
  final String? body;
  final Map<String, dynamic> data;
}

/// Abstraction over Firebase Cloud Messaging and foreground display so
/// [PushNotificationService] can be unit-tested without Firebase initialized.
abstract class PushMessagingBackend {
  bool get isAvailable;
  String get platformName;
  Future<bool> requestPermission();
  Future<String?> getToken();
  Stream<String> get onTokenRefresh;
  Stream<IncomingPushMessage> get onForegroundMessage;
  Stream<IncomingPushMessage> get onMessageOpenedApp;
  Future<IncomingPushMessage?> getInitialMessage();
  Future<void> initializeForegroundDisplay({
    required ValueChanged<String?> onSelectPayload,
  });
  Future<void> showForegroundNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  });
  Future<String?> getLaunchNotificationPayload();
}

/// Production backend using [FirebaseMessaging] and [FlutterLocalNotificationsPlugin].
class FirebasePushMessagingBackend implements PushMessagingBackend {
  FirebasePushMessagingBackend({
    FlutterLocalNotificationsPlugin? localNotifications,
  }) : _localNotifications =
            localNotifications ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _localNotifications;
  bool _displayInitialized = false;

  @override
  bool get isAvailable {
    try {
      return Firebase.apps.isNotEmpty && !kIsWeb;
    } catch (_) {
      return false;
    }
  }

  @override
  String get platformName {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.macOS:
        return 'macos';
      default:
        return 'android';
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!isAvailable) return false;
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() async {
    if (!isAvailable) return null;
    // FID-based register() is disabled by default on Android; FCM tokens are
    // required for admin.messaging().sendEachForMulticast.
    // ignore: deprecated_member_use
    return FirebaseMessaging.instance.getToken();
  }

  @override
  Stream<String> get onTokenRefresh {
    if (!isAvailable) return const Stream<String>.empty();
    // FID-based onRegistered is disabled by default on Android; FCM tokens are
    // required for admin.messaging().sendEachForMulticast.
    // ignore: deprecated_member_use
    return FirebaseMessaging.instance.onTokenRefresh;
  }

  @override
  Stream<IncomingPushMessage> get onForegroundMessage {
    if (!isAvailable) return const Stream<IncomingPushMessage>.empty();
    return FirebaseMessaging.onMessage.map(_wrapMessage);
  }

  @override
  Stream<IncomingPushMessage> get onMessageOpenedApp {
    if (!isAvailable) return const Stream<IncomingPushMessage>.empty();
    return FirebaseMessaging.onMessageOpenedApp.map(_wrapMessage);
  }

  @override
  Future<IncomingPushMessage?> getInitialMessage() async {
    if (!isAvailable) return null;
    final msg = await FirebaseMessaging.instance.getInitialMessage();
    return msg == null ? null : _wrapMessage(msg);
  }

  IncomingPushMessage _wrapMessage(RemoteMessage msg) {
    return IncomingPushMessage(
      title: msg.notification?.title ?? msg.data['title'] as String?,
      body: msg.notification?.body ?? msg.data['body'] as String?,
      data: Map<String, dynamic>.from(msg.data),
    );
  }

  @override
  Future<void> initializeForegroundDisplay({
    required ValueChanged<String?> onSelectPayload,
  }) async {
    if (_displayInitialized || !isAvailable) return;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _localNotifications.initialize(
      const InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      ),
      onDidReceiveNotificationResponse: (response) {
        onSelectPayload(response.payload);
      },
    );

    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin =
          _localNotifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          kSharevelPaymentsChannelId,
          'Payments & Requests',
          description: 'Real-time updates for payments and payment requests',
          importance: Importance.high,
        ),
      );
    }
    _displayInitialized = true;
  }

  @override
  Future<void> showForegroundNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    if (!isAvailable) return;
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        kSharevelPaymentsChannelId,
        'Payments & Requests',
        channelDescription:
            'Real-time updates for payments and payment requests',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
    await _localNotifications.show(id, title, body, details, payload: payload);
  }

  @override
  Future<String?> getLaunchNotificationPayload() async {
    if (!isAvailable) return null;
    final details =
        await _localNotifications.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp == true) {
      return details?.notificationResponse?.payload;
    }
    return null;
  }
}

/// Coordinates FCM permission, multi-device token storage/refresh, sign-out
/// token removal, foreground display, and notification tap navigation.
class PushNotificationService {
  PushNotificationService({PushMessagingBackend? backend})
      : _backend = backend ?? FirebasePushMessagingBackend();

  final PushMessagingBackend _backend;
  String? _activeUserId;
  String? _activeToken;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<IncomingPushMessage>? _foregroundSub;
  StreamSubscription<IncomingPushMessage>? _openedAppSub;
  bool _initialChecked = false;

  /// Generates a deterministic Firestore-safe document ID for an FCM [token]
  /// so each device keeps its own document under `users/{uid}/deviceTokens`.
  static String buildDeviceTokenDocId(String token) {
    final clean = token.trim();
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (final code in clean.codeUnits) {
      h1 = ((h1 ^ code) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 ^ (code + 17)) * 0x85ebca6b) & 0xFFFFFFFF;
    }
    final hex1 = h1.toRadixString(16).padLeft(8, '0');
    final hex2 = h2.toRadixString(16).padLeft(8, '0');
    return 'tok_${hex1}_${hex2}_${clean.length}';
  }

  Future<void> initializeForUser({
    required String userId,
    required GroupService groupService,
    required ValueChanged<PushNavigationTarget> onNavigate,
  }) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty || cleanUid == 'guest_user') return;
    if (!_backend.isAvailable) return;
    if (_activeUserId == cleanUid && _tokenRefreshSub != null) return;

    await _cancelSubscriptions();
    _activeUserId = cleanUid;

    try {
      await _backend.initializeForegroundDisplay(
        onSelectPayload: (payload) {
          final target = PushNavigationTarget.fromPayloadJson(payload);
          if (target != null) {
            onNavigate(target);
          }
        },
      );

      await _backend.requestPermission();

      final currentToken = await _backend.getToken();
      if (currentToken != null && currentToken.trim().isNotEmpty) {
        _activeToken = currentToken.trim();
        await groupService.saveDeviceToken(
          userId: cleanUid,
          tokenDocId: buildDeviceTokenDocId(_activeToken!),
          token: _activeToken!,
          platform: _backend.platformName,
        );
      }

      _tokenRefreshSub = _backend.onTokenRefresh.listen(
        (newToken) async {
          final cleanNew = newToken.trim();
          if (cleanNew.isEmpty || _activeUserId != cleanUid) return;
          final previous = _activeToken;
          _activeToken = cleanNew;
          if (previous != null && previous != cleanNew) {
            try {
              await groupService.removeDeviceToken(
                userId: cleanUid,
                tokenDocId: buildDeviceTokenDocId(previous),
              );
            } catch (e) {
              debugPrint(
                'PushNotificationService: Error removing old token: $e',
              );
            }
          }
          try {
            await groupService.saveDeviceToken(
              userId: cleanUid,
              tokenDocId: buildDeviceTokenDocId(cleanNew),
              token: cleanNew,
              platform: _backend.platformName,
            );
          } catch (e) {
            debugPrint(
              'PushNotificationService: Error saving refreshed token: $e',
            );
          }
        },
        onError: (Object e) {
          debugPrint('PushNotificationService: Token refresh error: $e');
        },
      );

      _foregroundSub = _backend.onForegroundMessage.listen(
        (msg) async {
          final title = msg.title?.trim();
          final body = msg.body?.trim();
          if (title == null || title.isEmpty || body == null || body.isEmpty) {
            return;
          }
          final target = PushNavigationTarget.fromMap(msg.data);
          final payload = target?.toPayloadJson() ?? jsonEncode(msg.data);
          final id = (msg.data['paymentId'] ??
                  msg.data['debtId'] ??
                  msg.data['groupId'] ??
                  title)
              .hashCode &
              0x7FFFFFFF;
          await _backend.showForegroundNotification(
            id: id,
            title: title,
            body: body,
            payload: payload,
          );
        },
        onError: (Object e) {
          debugPrint('PushNotificationService: Foreground message error: $e');
        },
      );

      _openedAppSub = _backend.onMessageOpenedApp.listen(
        (msg) {
          final target = PushNavigationTarget.fromMap(msg.data);
          if (target != null) {
            onNavigate(target);
          }
        },
        onError: (Object e) {
          debugPrint('PushNotificationService: Opened app message error: $e');
        },
      );

      if (!_initialChecked) {
        _initialChecked = true;
        final initialMsg = await _backend.getInitialMessage();
        if (initialMsg != null) {
          final target = PushNavigationTarget.fromMap(initialMsg.data);
          if (target != null) {
            onNavigate(target);
          }
        } else {
          final launchPayload = await _backend.getLaunchNotificationPayload();
          final target = PushNavigationTarget.fromPayloadJson(launchPayload);
          if (target != null) {
            onNavigate(target);
          }
        }
      }
    } catch (e) {
      debugPrint('PushNotificationService: Initialization error: $e');
    }
  }

  /// Removes ONLY this device's token document so other signed-in devices on
  /// the same account continue receiving notifications.
  Future<void> clearOnSignOut({
    required String? userId,
    required GroupService groupService,
  }) async {
    final cleanUid = userId?.trim() ?? _activeUserId;
    String? tokenToRemove = _activeToken;
    await _cancelSubscriptions();
    _activeUserId = null;
    _activeToken = null;
    _initialChecked = false;

    if (!_backend.isAvailable ||
        cleanUid == null ||
        cleanUid.isEmpty ||
        cleanUid == 'guest_user') {
      return;
    }

    try {
      tokenToRemove ??= (await _backend.getToken())?.trim();
      if (tokenToRemove != null && tokenToRemove.isNotEmpty) {
        await groupService.removeDeviceToken(
          userId: cleanUid,
          tokenDocId: buildDeviceTokenDocId(tokenToRemove),
        );
      }
    } catch (e) {
      debugPrint('PushNotificationService: Error removing token on sign-out: $e');
    }
  }

  Future<void> _cancelSubscriptions() async {
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    await _foregroundSub?.cancel();
    _foregroundSub = null;
    await _openedAppSub?.cancel();
    _openedAppSub = null;
  }

  void dispose() {
    _cancelSubscriptions();
  }
}
