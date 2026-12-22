import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/logging/app_logger.dart';

void main() {
  test(
    'a line logged while the file is flushing is kept and never throws',
    () async {
      final dir = await Directory.systemTemp.createTemp('app_logger_test');
      addTearDown(() => dir.delete(recursive: true));
      await initAppLogging(directory: dir);

      appLog.info('before flush');
      final flushing = flushAppLog();
      expect(() => appLog.info('during flush'), returnsNormally);
      final again = flushAppLog();
      expect(() => appLog.info('during second flush'), returnsNormally);
      await Future.wait([flushing, again]);
      appLog.info('after flush');
      await flushAppLog();

      final file = await Directory('${dir.path}/logs').list().single as File;
      final text = await file.readAsString();
      final at = [
        for (final line in [
          'before flush',
          'during flush',
          'during second flush',
          'after flush',
        ])
          text.indexOf(line),
      ];
      expect(at, everyElement(isNonNegative));
      expect(at, orderedEquals([...at]..sort()));
    },
  );

  group('scrubUrl', () {
    test('masks xtream path credentials for movie/series/live', () {
      expect(
        scrubUrl('http://host:8080/movie/bob/hunter2/1234.mp4'),
        'http://host:8080/movie/****/****/1234.mp4',
      );
      expect(
        scrubUrl('http://host/live/u/p/99.ts'),
        'http://host/live/****/****/99.ts',
      );
      expect(
        scrubUrl('http://host/series/u/p/7.mkv'),
        'http://host/series/****/****/7.mkv',
      );
    });

    test('masks username/password query params', () {
      expect(
        scrubUrl('http://host/get.php?username=bob&password=hunter2&type=m3u'),
        'http://host/get.php?username=****&password=****&type=m3u',
      );
    });

    test('leaves credential-free urls untouched', () {
      const url = 'http://192.168.2.15:8000/bench-24fps.mp4';
      expect(scrubUrl(url), url);
    });
  });

  group('isMdkProgressNoise', () {
    test('drops the per-percent buffering lines', () {
      expect(
        isMdkProgressNoise(
          'default FrameReader0xe9600b10 ***buffering progress 56%***',
        ),
        isTrue,
      );
    });

    test('keeps the buffering start/end markers and everything else', () {
      expect(
        isMdkProgressNoise('++++++++++++BUFFERING START++++++++++++'),
        isFalse,
      );
      expect(
        isMdkProgressNoise('++++++++++++BUFFERING END++++++++++++'),
        isFalse,
      );
      expect(isMdkProgressNoise('reader open error'), isFalse);
    });
  });
}
