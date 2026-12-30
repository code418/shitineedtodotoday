import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

/// Reports an error the app recovered from, so silent failures (reminders not
/// registering, a merge that didn't finish) are visible in production.
///
/// Never throws. Release builds only, like the fatal handlers in main.dart.
/// [what] names the step; never put task titles or other user content in it.
void reportHandledError(String what, Object error, StackTrace stackTrace) {
  debugPrint('$what failed: $error');
  if (kDebugMode || isExpectedOffline(error) || Firebase.apps.isEmpty) return;
  unawaited(
    FirebaseCrashlytics.instance
        .recordError(error, stackTrace, reason: '$what failed')
        .catchError((Object e) => debugPrint('Crashlytics failed: $e')),
  );
}

/// Being offline is normal for this app and says nothing about its health.
@visibleForTesting
bool isExpectedOffline(Object error) =>
    error is TimeoutException ||
    error is FirebaseException &&
        const {'unavailable', 'network-request-failed'}.contains(error.code);
