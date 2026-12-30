import 'dart:async';

import 'error_reporting.dart';

/// How long to wait for the server before treating a write as queued.
const kWriteGrace = Duration(milliseconds: 500);

/// True while a write is still waiting for the server, so later ones in a
/// batch don't each sit out the grace period.
bool _behind = false;

/// Awaits a Firestore [write] without depending on a connection.
///
/// Firestore applies a write to its on-device cache at once (listeners update
/// straight away) and keeps it queued, across restarts, until it's sent. But the
/// returned future completes only when the *server* replies, so awaiting it
/// directly hangs the UI for as long as the device is offline.
///
/// This waits just long enough for an online write to report a rejection, which
/// is rethrown as usual. After that it returns, and a later rejection goes to
/// Crashlytics. Don't use it where the server really must have replied first,
/// such as removing a push token before switching accounts.
Future<void> queuedWrite(Future<void> write) async {
  var returned = false;
  final settled = write.then<void>(
    (_) => _behind = false,
    onError: (Object error, StackTrace stackTrace) {
      _behind = false;
      if (!returned) Error.throwWithStackTrace(error, stackTrace);
      reportHandledError('A queued write', error, stackTrace);
    },
  );
  await settled.timeout(
    _behind ? Duration.zero : kWriteGrace,
    onTimeout: () {
      returned = true;
      _behind = true;
    },
  );
}
