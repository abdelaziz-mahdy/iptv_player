import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/features/player/video_controller.dart';

void main() {
  test('nothing closing: no wait', () async {
    expect(await CloseGate().wait(), 0);
  });

  test('waits for a release still running', () async {
    final gate = CloseGate();
    final release = Completer<void>();
    gate.track(release.future);
    var waited = false;
    final wait = gate.wait().then((open) {
      waited = true;
      return open;
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(waited, isFalse);
    release.complete();
    expect(await wait, 0);
  });

  test('gives up on a release that never finishes', () async {
    final gate = CloseGate(maxWait: const Duration(milliseconds: 50));
    gate.track(Completer<void>().future);
    expect(await gate.wait(), 1);
  });

  test('a failed release does not block the next player', () async {
    final gate = CloseGate();
    gate.track(Future<void>.error(StateError('release failed')));
    await Future<void>.delayed(Duration.zero);
    expect(await gate.wait(), 0);
  });
}
