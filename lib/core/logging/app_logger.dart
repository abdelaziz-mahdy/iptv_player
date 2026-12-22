import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:talker_flutter/talker_flutter.dart';

/// Global app logger (talker). Console output reaches logcat immediately;
/// [initAppLogging] additionally attaches a rolling file sink in the app's
/// EXTERNAL storage dir so logs survive logcat's buffer rotation and can be
/// pulled from the TV days later without root:
///
///   adb pull /sdcard/Android/data/com.iptvplayer/files/logs
///
/// (`scripts/pull_logs.sh` wraps that.) Events logged before init are
/// buffered and flushed once the sink opens. In tests nothing is written —
/// [initAppLogging] simply isn't called.
final Talker appLog = TalkerFlutter.init(observer: _fileObserver);

final _FileLogObserver _fileObserver = _FileLogObserver();

/// Never log credentials: Xtream URLs embed user/pass in the path
/// (`/movie/<user>/<pass>/<id>`) and sometimes as query params.
String scrubUrl(String url) => url
    .replaceAllMapped(
      RegExp(r'(/(?:live|movie|series))/[^/]+/[^/]+/'),
      (m) => '${m[1]}/****/****/',
    )
    .replaceAllMapped(
      RegExp(r'(username|password)=[^&\s]+'),
      (m) => '${m[1]}=****',
    );

/// Opens the file sink, prunes logs older than [keepDays], and flushes any
/// buffered early events. Call once from `main()`; safe to skip in tests.
///
/// Three days is enough to look back at "it broke yesterday" while the app is
/// still running, without letting MDK's output pile up.
Future<void> initAppLogging({
  int keepDays = 3,
  @visibleForTesting Directory? directory,
}) => _fileObserver.open(keepDays, directory);

/// Flush buffered log lines to disk now. Call when the app is backgrounded.
Future<void> flushAppLog() => _fileObserver.flush();

/// Path of the log directory, for the in-app viewer's share action.
Future<String?> appLogDirPath() async {
  try {
    final base = Platform.isAndroid
        ? (await getExternalStorageDirectory() ??
              await getApplicationSupportDirectory())
        : await getApplicationSupportDirectory();
    return '${base.path}/logs';
  } catch (_) {
    return null;
  }
}

class _FileLogObserver extends TalkerObserver {
  IOSink? _sink;

  /// Lines waiting for the file: logged before it opened or during a flush.
  final List<String> _buffer = [];
  static const _bufferCap = 5000;

  /// An [IOSink] throws on writes while its flush is pending. That error came
  /// out of the caller's `appLog.info`, and stopped a resuming movie before
  /// its seek and unmute (TV 2026-12-21).
  bool _flushing = false;
  Future<void> _lastFlush = Future.value();

  /// IOSink buffers, and Android rarely gives the app a clean shutdown to
  /// close it — so without an explicit flush the file stays empty and the
  /// whole point of the sink is lost (verified on device: 0 bytes after a
  /// reproduced failure). Flush on a short timer rather than per line, so a
  /// chatty run does not turn into one write syscall per log entry.
  Timer? _flushTimer;

  /// Bytes in today's file. Writing stops at [maxFileBytes] so a chatty
  /// build (MDK at full verbosity) cannot fill the TV's storage.
  int _fileBytes = 0;
  static const maxFileBytes = 40 * 1024 * 1024;

  void _scheduleFlush() {
    if (_flushTimer?.isActive ?? false) return;
    _flushTimer = Timer(const Duration(seconds: 2), flush);
  }

  /// Force pending lines to disk. Called on a timer and when the app is
  /// backgrounded, which on Android is the last reliable moment before it is
  /// killed.
  Future<void> flush() {
    _flushTimer?.cancel();
    return _lastFlush = _lastFlush.then((_) => _flushOnce());
  }

  Future<void> _flushOnce() async {
    final sink = _sink;
    if (sink == null) return;
    _flushing = true;
    try {
      await sink.flush();
    } catch (_) {
      // Never let logging break the app.
    }
    _flushing = false;
    if (_buffer.isEmpty) return;
    final waiting = [..._buffer];
    _buffer.clear();
    waiting.forEach(_writeLine);
  }

  void _writeLine(String line) {
    if (_fileBytes >= maxFileBytes) return;
    _fileBytes += line.length + 1;
    try {
      _sink?.writeln(
        _fileBytes >= maxFileBytes ? 'log full: later lines dropped' : line,
      );
    } catch (_) {
      // Never let logging break the app.
    }
    _scheduleFlush();
  }

  Future<void> open(int keepDays, [Directory? directory]) async {
    try {
      Directory base;
      if (directory != null) {
        base = directory;
      } else if (Platform.isAndroid) {
        base =
            await getExternalStorageDirectory() ??
            await getApplicationSupportDirectory();
      } else {
        base = await getApplicationSupportDirectory();
      }
      final dir = Directory('${base.path}/logs');
      await dir.create(recursive: true);

      final cutoff = DateTime.now().subtract(Duration(days: keepDays));
      await for (final f in dir.list()) {
        if (f is File && (await f.stat()).modified.isBefore(cutoff)) {
          await f.delete().catchError((_) => f);
        }
      }

      final today = DateTime.now().toIso8601String().substring(0, 10);
      final file = File('${dir.path}/app-$today.log');
      _fileBytes = await file.exists() ? await file.length() : 0;
      _sink = file.openWrite(mode: FileMode.append);
      final waiting = [..._buffer];
      _buffer.clear();
      waiting.forEach(_writeLine);
      await flush();
    } catch (_) {
      // Logging must never break the app; console output still works.
    }
  }

  void _write(TalkerData data) {
    // Defense in depth: scrub the whole line even if a call site forgot.
    final line = scrubUrl(data.generateTextMessage());
    if (_sink != null && !_flushing) {
      _writeLine(line);
    } else if (_buffer.length < _bufferCap) {
      _buffer.add(line);
    }
  }

  @override
  void onLog(TalkerData log) => _write(log);

  @override
  void onError(TalkerError err) => _write(err);

  @override
  void onException(TalkerException err) => _write(err);
}

/// MDK reports buffering in 1% steps ("***buffering progress 56%***"): about
/// 17,000 lines in four days of TV use, two thirds of the whole log. The
/// BUFFERING START/END markers around them carry what a stall diagnosis
/// needs, so the per-percent lines are left out of the shipped log.
bool isMdkProgressNoise(String message) =>
    message.contains('***buffering progress ');
