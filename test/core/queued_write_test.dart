import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:snitd/core/firebase/queued_write.dart';

// testWidgets for its fake clock: no test here waits in real time.
void main() {
  testWidgets('returns after the grace period when the server is silent', (
    tester,
  ) async {
    final server = Completer<void>();
    var done = false;
    unawaited(queuedWrite(server.future).then((_) => done = true));
    await tester.pump(kWriteGrace - const Duration(milliseconds: 1));
    expect(done, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(done, isTrue);

    // While offline, the next write doesn't wait all over again.
    final second = Completer<void>();
    var secondDone = false;
    unawaited(queuedWrite(second.future).then((_) => secondDone = true));
    await tester.pump(Duration.zero);
    expect(secondDone, isTrue);

    // A rejection that arrives later is reported, not thrown at anybody.
    server.completeError(Exception('denied'));
    second.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a prompt rejection still reaches the caller', (tester) async {
    await expectLater(
      queuedWrite(Future<void>.error(Exception('denied'))),
      throwsException,
    );
  });

  testWidgets('back online, writes get the full grace again', (tester) async {
    final stuck = Completer<void>();
    unawaited(queuedWrite(stuck.future));
    await tester.pump(kWriteGrace);
    stuck.complete();
    await tester.pump();

    final next = Completer<void>();
    var failed = false;
    unawaited(
      queuedWrite(next.future).catchError((Object _) {
        failed = true;
      }),
    );
    await tester.pump(const Duration(milliseconds: 100));
    next.completeError(Exception('denied'));
    await tester.pump();
    expect(failed, isTrue);
  });
}
