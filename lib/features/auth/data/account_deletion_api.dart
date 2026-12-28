import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Asks the server to erase the signed-in user — the only importer of
/// `cloud_functions`. The server takes the uid from the auth token, so there's
/// nothing to pass (and no way to name anybody else).
abstract interface class AccountDeletionApi {
  /// Completes once the server has erased everything; throws otherwise.
  Future<void> deleteAccount();
}

class CallableAccountDeletionApi implements AccountDeletionApi {
  @override
  Future<void> deleteAccount() async {
    // Same region as functions/src/index.ts; timeout matches the function's.
    await FirebaseFunctions.instanceFor(region: 'europe-west2')
        .httpsCallable(
          'deleteAccount',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 120)),
        )
        .call<Object?>();
  }
}

final accountDeletionApiProvider = Provider<AccountDeletionApi>(
  (ref) => CallableAccountDeletionApi(),
);
