import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_debts/features/groups/data/group_service.dart';
import 'package:shared_debts/features/notifications/data/push_notification_service.dart';

class _FakePushMessagingBackend implements PushMessagingBackend {
  _FakePushMessagingBackend({
    this.initialToken,
    this.initialMessage,
  });

  @override
  bool get isAvailable => true;

  @override
  String get platformName => 'android';

  String? initialToken;
  IncomingPushMessage? initialMessage;

  int permissionRequests = 0;
  final List<({int id, String title, String body, String payload})>
      shownForeground = [];
  ValueChanged<String?>? _selectPayloadCallback;

  final StreamController<String> tokenRefreshController =
      StreamController<String>.broadcast();
  final StreamController<IncomingPushMessage> foregroundController =
      StreamController<IncomingPushMessage>.broadcast();
  final StreamController<IncomingPushMessage> openedAppController =
      StreamController<IncomingPushMessage>.broadcast();

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<String?> getToken() async => initialToken;

  @override
  Stream<String> get onTokenRefresh => tokenRefreshController.stream;

  @override
  Stream<IncomingPushMessage> get onForegroundMessage =>
      foregroundController.stream;

  @override
  Stream<IncomingPushMessage> get onMessageOpenedApp =>
      openedAppController.stream;

  @override
  Future<IncomingPushMessage?> getInitialMessage() async => initialMessage;

  @override
  Future<void> initializeForegroundDisplay({
    required ValueChanged<String?> onSelectPayload,
  }) async {
    _selectPayloadCallback = onSelectPayload;
  }

  void simulateSelectPayload(String? payload) {
    _selectPayloadCallback?.call(payload);
  }

  @override
  Future<void> showForegroundNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    shownForeground.add((id: id, title: title, body: body, payload: payload));
  }

  @override
  Future<String?> getLaunchNotificationPayload() async => null;

  Future<void> dispose() async {
    await tokenRefreshController.close();
    await foregroundController.close();
    await openedAppController.close();
  }
}

void main() {
  group('PushNotificationService', () {
    test(
      'requests permission, saves multi-device tokens, refreshes token, and removes only signed-out device token',
      () async {
        final groupService = GroupService();
        final phone1 = _FakePushMessagingBackend(initialToken: 'tok_phone_1');
        final phone2 = _FakePushMessagingBackend(initialToken: 'tok_phone_2');
        addTearDown(phone1.dispose);
        addTearDown(phone2.dispose);

        final svc1 = PushNotificationService(backend: phone1);
        final svc2 = PushNotificationService(backend: phone2);

        await svc1.initializeForUser(
          userId: 'uid_alice',
          groupService: groupService,
          onNavigate: (_) {},
        );
        await svc2.initializeForUser(
          userId: 'uid_alice',
          groupService: groupService,
          onNavigate: (_) {},
        );

        expect(phone1.permissionRequests, 1);
        expect(phone2.permissionRequests, 1);

        final tokensAfterInit =
            groupService.getInMemoryDeviceTokens('uid_alice');
        expect(tokensAfterInit.length, 2);
        expect(
          tokensAfterInit.values.map((m) => m['token']),
          containsAll(['tok_phone_1', 'tok_phone_2']),
        );

        // Token refresh on phone 1 swaps only phone 1's doc.
        phone1.tokenRefreshController.add('tok_phone_1_new');
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final tokensAfterRefresh =
            groupService.getInMemoryDeviceTokens('uid_alice');
        expect(tokensAfterRefresh.length, 2);
        expect(
          tokensAfterRefresh.values.map((m) => m['token']),
          containsAll(['tok_phone_1_new', 'tok_phone_2']),
        );

        // Sign out phone 1 removes ONLY phone 1's token, leaving phone 2 intact.
        await svc1.clearOnSignOut(
          userId: 'uid_alice',
          groupService: groupService,
        );
        final tokensAfterSignOut =
            groupService.getInMemoryDeviceTokens('uid_alice');
        expect(tokensAfterSignOut.length, 1);
        expect(
          tokensAfterSignOut.values.single['token'],
          'tok_phone_2',
        );

        svc1.dispose();
        svc2.dispose();
      },
    );

    test(
      'displays foreground notifications and parses navigation targets for foreground, background, and terminated taps',
      () async {
        final groupService = GroupService();
        final backend = _FakePushMessagingBackend(
          initialToken: 'tok_a',
          initialMessage: const IncomingPushMessage(
            title: 'Payment confirmed',
            body: 'Alice confirmed your payment',
            data: {
              'groupId': 'g_init',
              'paymentId': 'p_init',
              'type': 'payment_confirmed',
            },
          ),
        );
        addTearDown(backend.dispose);

        final navigated = <PushNavigationTarget>[];
        final service = PushNotificationService(backend: backend);
        await service.initializeForUser(
          userId: 'uid_bob',
          groupService: groupService,
          onNavigate: navigated.add,
        );

        // Terminated launch message navigated immediately.
        expect(navigated.length, 1);
        expect(navigated.last.groupId, 'g_init');
        expect(navigated.last.paymentId, 'p_init');

        // Foreground message shows local notification and navigates when tapped.
        backend.foregroundController.add(
          const IncomingPushMessage(
            title: 'Payment request',
            body: 'Alice sent a payment request',
            data: {
              'groupId': 'g_fg',
              'paymentId': 'p_fg',
              'type': 'payment_requested',
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(backend.shownForeground.length, 1);
        expect(backend.shownForeground.single.title, 'Payment request');

        backend.simulateSelectPayload(backend.shownForeground.single.payload);
        expect(navigated.length, 2);
        expect(navigated.last.groupId, 'g_fg');
        expect(navigated.last.paymentId, 'p_fg');

        // Background tap navigates directly.
        backend.openedAppController.add(
          const IncomingPushMessage(
            data: {
              'groupId': 'g_bg',
              'debtId': 'd_bg',
              'type': 'debt_added',
            },
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(navigated.length, 3);
        expect(navigated.last.groupId, 'g_bg');
        expect(navigated.last.debtId, 'd_bg');

        service.dispose();
      },
    );
  });
}
