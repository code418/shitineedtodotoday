import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/analytics/analytics_service.dart';
import '../../../core/firebase/error_reporting.dart';
import '../../../core/firebase/local_data_cache.dart';
import '../../home_widget/data/home_widget_bridge.dart';
import '../../notifications/application/device_registration.dart';
import '../../notifications/application/push_registrar.dart';
import '../data/account_deletion_api.dart';
import '../data/auth_repository.dart';
import 'sign_in_service.dart';

/// Permanently deletes the current user (guest or account) and their data,
/// then leaves the device on a fresh, empty guest session.
///
/// 1. Stop this device's push registration, so a token refresh can't write a
///    new document under the user while the server is deleting them.
/// 2. The server erases the data and the Auth user. If that fails, nothing on
///    the device changes: it's registered again and the error is rethrown, so
///    the UI never claims a deletion that didn't happen.
/// 3. Sign out, then erase the on-device copies (Firestore cache, widget) and
///    withdraw the usage-stats consent along with its device identity.
/// 4. Start a new guest session, as sign-out does.
class AccountDeletionService {
  AccountDeletionService(this._ref);

  final Ref _ref;

  Future<void> deleteAccount() async {
    final auth = _ref.read(authRepositoryProvider);
    final uid = auth.currentUser?.uid;
    if (uid == null) throw StateError('Nobody is signed in');

    // Best-effort: the server deletes the token along with everything else.
    await _bestEffort(
      'Detaching push',
      () => _ref
          .read(pushRegistrarProvider)
          .unregister(uid)
          .timeout(SignInService.detachTimeout),
    );

    try {
      await _ref.read(accountDeletionApiProvider).deleteAccount();
    } catch (_) {
      await _ref.read(deviceRegistrationProvider).registerFor(uid);
      rethrow;
    }

    // Deleted. Nothing below may turn that into a reported failure.
    await _bestEffort('Signing out', auth.signOut);
    await _bestEffort(
      'Clearing the local cache',
      _ref.read(localDataCacheProvider).clear,
    );
    await _bestEffort(
      'Clearing the widget',
      _ref.read(homeWidgetBridgeProvider).clear,
    );
    await _bestEffort(
      'Resetting usage stats',
      () => _ref.read(analyticsServiceProvider).setEnabled(false),
    );
    await _bestEffort('Starting a new guest session', () async {
      final fresh = await auth.ensureSignedIn();
      await _ref.read(deviceRegistrationProvider).registerFor(fresh.uid);
    });
  }

  Future<void> _bestEffort(String what, Future<void> Function() step) async {
    try {
      await step();
    } catch (error, stackTrace) {
      reportHandledError(what, error, stackTrace);
    }
  }
}

final accountDeletionServiceProvider = Provider<AccountDeletionService>(
  AccountDeletionService.new,
);
