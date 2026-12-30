import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/features/notifications/application/push_registrar.dart';
import 'package:snitd/features/notifications/data/push_messaging.dart';
import 'package:snitd/features/notifications/data/push_token_repository.dart';

class FakePushMessaging implements PushMessaging {
  FakePushMessaging(this.token);
  final String? token;
  bool permissionRequested = false;
  final _refresh = StreamController<String>.broadcast();

  @override
  Future<void> requestPermission() async => permissionRequested = true;

  @override
  Future<String?> getToken() async => token;

  @override
  Stream<String> get onTokenRefresh => _refresh.stream;

  void emitRefresh(String next) => _refresh.add(next);
}

class FakePushTokenRepository implements PushTokenRepository {
  final List<({String owner, String token, String platform})> registered = [];
  final List<({String owner, String token})> removed = [];

  @override
  Future<void> register(
    String ownerId, {
    required String token,
    required String platform,
  }) async =>
      registered.add((owner: ownerId, token: token, platform: platform));

  @override
  Future<void> remove(String ownerId, String token) async =>
      removed.add((owner: ownerId, token: token));
}

void main() {
  test(
    'registers the current token without prompting for permission',
    () async {
      final messaging = FakePushMessaging('tok-1');
      final repo = FakePushTokenRepository();
      final registrar = PushRegistrar(
        messaging: messaging,
        tokens: repo,
        platform: 'android',
      );

      await registrar.registerFor('u1');

      expect(messaging.permissionRequested, isFalse);
      expect(repo.registered, hasLength(1));
      expect(repo.registered.single.owner, 'u1');
      expect(repo.registered.single.token, 'tok-1');
      expect(repo.registered.single.platform, 'android');
      await registrar.dispose();
    },
  );

  test('skips registration when no token is available', () async {
    final messaging = FakePushMessaging(null);
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'android',
    );

    await registrar.registerFor('u1');

    expect(messaging.permissionRequested, isFalse);
    expect(repo.registered, isEmpty);
    await registrar.dispose();
  });

  test('unregister removes the current token from the owner', () async {
    final messaging = FakePushMessaging('tok-1');
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'android',
    );

    await registrar.registerFor('u1');
    await registrar.unregister('u1');

    expect(repo.removed, hasLength(1));
    expect(repo.removed.single.owner, 'u1');
    expect(repo.removed.single.token, 'tok-1');

    // Refreshes after unregister must not re-register (subscription cancelled).
    messaging.emitRefresh('tok-2');
    await Future<void>.delayed(Duration.zero);
    expect(repo.registered.map((r) => r.token), ['tok-1']);
  });

  test('unregister is a no-op when there is no token', () async {
    final messaging = FakePushMessaging(null);
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'android',
    );

    await registrar.registerFor('u1');
    await registrar.unregister('u1');

    expect(repo.removed, isEmpty);
  });

  test('re-registers when the token refreshes', () async {
    final messaging = FakePushMessaging('tok-1');
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'ios',
    );

    await registrar.registerFor('u1');
    messaging.emitRefresh('tok-2');
    await Future<void>.delayed(Duration.zero);

    expect(repo.registered.map((r) => r.token), ['tok-1', 'tok-2']);
    expect(repo.registered.last.platform, 'ios');
    await registrar.dispose();
  });

  test('a token rotation removes the previous token doc', () async {
    final messaging = FakePushMessaging('tok-1');
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'android',
    );

    await registrar.registerFor('u1');
    messaging.emitRefresh('tok-2');
    await Future<void>.delayed(Duration.zero);

    // The old token doc is dropped so stale tokens don't accumulate.
    expect(repo.removed.map((r) => r.token), ['tok-1']);
    expect(repo.removed.single.owner, 'u1');
    await registrar.dispose();
  });

  test('unregister after a rotation removes the rotated-in token', () async {
    final messaging = FakePushMessaging('tok-1');
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: messaging,
      tokens: repo,
      platform: 'android',
    );

    await registrar.registerFor('u1');
    messaging.emitRefresh('tok-2');
    await Future<void>.delayed(Duration.zero);
    await registrar.unregister('u1');

    // tok-1 dropped on rotation; tok-2 dropped on unregister → both gone, so
    // the owner is left with no token doc for this device.
    expect(repo.removed.map((r) => r.token), ['tok-1', 'tok-2']);
  });

  test('unregister with no obtainable token has nothing to remove', () async {
    // No FCM on this device: nothing was ever registered, and throwing would
    // block anything that must detach first (sign-in).
    final repo = FakePushTokenRepository();
    final registrar = PushRegistrar(
      messaging: _NoTokenMessaging(),
      tokens: repo,
      platform: 'android',
    );

    await expectLater(registrar.unregister('u1'), completes);
    expect(repo.removed, isEmpty);
  });
}

class _NoTokenMessaging extends FakePushMessaging {
  _NoTokenMessaging() : super(null);

  @override
  Future<String?> getToken() async => throw Exception('no FCM');
}
