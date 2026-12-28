import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snitd/core/firebase/local_data_cache.dart';
import 'package:snitd/features/auth/application/account_deletion_service.dart';
import 'package:snitd/features/auth/data/account_deletion_api.dart';
import 'package:snitd/features/auth/data/auth_repository.dart';
import 'package:snitd/features/home_widget/data/home_widget_bridge.dart';
import 'package:snitd/features/notifications/application/push_registrar.dart';
import 'package:snitd/features/settings/application/settings_providers.dart';

import '../../push_registrar_test.dart'
    show FakePushMessaging, FakePushTokenRepository;
import '../home_widget/widget_completer_test.dart' show FakeBridge;

class _User implements User {
  _User(this.uid);
  @override
  final String uid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every fake appends to one log, so tests can assert the order of steps.
class _Auth implements AuthRepository {
  _Auth(this.log);
  final List<String> log;
  User? _current = _User('old');
  Object? ensureError;

  @override
  User? get currentUser => _current;

  @override
  Future<void> signOut() async {
    log.add('signOut');
    _current = null;
  }

  @override
  Future<User> ensureSignedIn() async {
    if (ensureError != null) throw ensureError!;
    log.add('newGuest');
    return _current = _User('new');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api implements AccountDeletionApi {
  _Api(this.log);
  final List<String> log;
  Object? error;

  @override
  Future<void> deleteAccount() async {
    if (error != null) throw error!;
    log.add('server');
  }
}

class _Cache implements LocalDataCache {
  _Cache(this.log);
  final List<String> log;
  Object? error;

  @override
  Future<void> clear() async {
    if (error != null) throw error!;
    log.add('cache');
  }
}

void main() {
  late List<String> log;
  late _Auth auth;
  late _Api api;
  late _Cache cache;
  late FakeBridge bridge;
  late FakePushTokenRepository tokens;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'analytics_enabled': true});
    final prefs = await SharedPreferences.getInstance();
    log = [];
    auth = _Auth(log);
    api = _Api(log);
    cache = _Cache(log);
    bridge = FakeBridge()..stored = '{}';
    tokens = FakePushTokenRepository();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(auth),
        accountDeletionApiProvider.overrideWithValue(api),
        localDataCacheProvider.overrideWithValue(cache),
        homeWidgetBridgeProvider.overrideWithValue(bridge),
        pushRegistrarProvider.overrideWithValue(
          PushRegistrar(
            messaging: FakePushMessaging('tok'),
            tokens: tokens,
            platform: 'android',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> delete() =>
      container.read(accountDeletionServiceProvider).deleteAccount();

  test('erases server, then device, then starts a fresh guest', () async {
    await delete();
    // The cache may only be cleared once signed out (nothing listening).
    expect(log, ['server', 'signOut', 'cache', 'newGuest']);
    expect(bridge.stored, isNull);
    expect(tokens.removed.single.owner, 'old');
    expect(tokens.registered.single.owner, 'new');
    // The new guest hasn't consented to anything.
    expect(
      container.read(settingsControllerProvider).analyticsEnabled,
      isFalse,
    );
  });

  test('a server failure changes nothing here and is reported', () async {
    api.error = Exception('offline');
    await expectLater(delete(), throwsException);
    expect(log, isEmpty);
    expect(auth.currentUser?.uid, 'old');
    expect(bridge.stored, '{}');
    // Reminders keep coming: the device is registered for the owner again.
    expect(tokens.registered.single.owner, 'old');
  });

  test('once the server has deleted, local hiccups are not failures', () async {
    cache.error = Exception('busy');
    auth.ensureError = Exception('offline');
    await delete();
    expect(log, ['server', 'signOut']);
    expect(bridge.stored, isNull);
  });
}
