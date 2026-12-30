import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/firebase/error_reporting.dart';
import '../../../core/firebase/firebase_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../data/push_messaging.dart';

/// Shows the OS notification prompt (Android 13+). Android shows it at most
/// twice, so it's only asked when it makes sense: when onboarding finishes, and
/// when someone switches reminders on. The device's push token is registered
/// regardless, so allowing notifications later just works.
class NotificationPermission {
  NotificationPermission(this._ref);

  final Ref _ref;

  Future<void> request() async {
    if (!_ref.read(firebaseReadyProvider)) return;
    try {
      await _ref.read(pushMessagingProvider).requestPermission();
    } catch (error, stackTrace) {
      reportHandledError('Notification permission', error, stackTrace);
    }
  }
}

final notificationPermissionProvider = Provider<NotificationPermission>(
  NotificationPermission.new,
);

/// Asks once, as onboarding finishes (by any route, including signing in).
/// Listened to from the app root; does nothing if it was already complete.
final onboardingPermissionPromptProvider = Provider<void>((ref) {
  ref.listen(onboardingCompleteProvider, (previous, complete) {
    if (previous == false && complete) {
      ref.read(notificationPermissionProvider).request();
    }
  });
});
