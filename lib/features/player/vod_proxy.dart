import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import '../../core/logging/app_logger.dart';

/// Serves movies and episodes to the player from 127.0.0.1 and reconnects to
/// the provider when a connection is throttled.
///
/// Measured on a real provider (2026-12-06): a connection sends about 10% of
/// the requested bytes at full speed, then ~1.2 Mb/s for good. A new
/// connection at the same offset gets the fast part again, so the relay
/// reopens at the current byte when the speed falls well below its peak.
/// Accounts often allow one stream, so the old connection is closed before
/// the new one opens.
class VodProxy {
  VodProxy({
    this.maxBuffer = 32 << 20,
    this.tick = const Duration(seconds: 1),
    this.window = 5,
    this.minConnectionAge = const Duration(seconds: 10),
    this.slowRatio = 0.25,
    this.retryDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
  });

  static final instance = VodProxy();

  /// Bytes read ahead of the player before the provider is paused.
  final int maxBuffer;

  /// Speed is sampled once per [tick]; [window] samples are averaged.
  final Duration tick;
  final int window;

  /// A connection is never replaced sooner than this after it opened.
  final Duration minConnectionAge;

  /// Reconnect when the average falls below this share of the peak.
  final double slowRatio;

  /// Waits between failed reconnect attempts.
  final List<Duration> retryDelays;

  Future<HttpServer>? _server;
  final _targets = <String, String>{};
  final _active = <String, _Relay>{};
  final _random = Random.secure();

  /// Number of provider connections open right now, for tests.
  int get openUpstreams => _openUpstreams;
  int _openUpstreams = 0;

  /// Total reconnects since start, for tests.
  int get reconnects => _reconnects;
  int _reconnects = 0;

  /// A local URL that plays [url] through the relay.
  ///
  /// Only one video plays at a time, so every earlier URL stops working and
  /// its relay closes: a closed player's reader kept a relay pulling from the
  /// provider for minutes, fighting the new one for a one-stream account
  /// (TV, 2026-12-06).
  Future<String> wrap(String url) async {
    final server = await (_server ??= _bind());
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _targets
      ..clear()
      ..[id] = url;
    await _abortAll();
    return 'http://127.0.0.1:${server.port}/v/$id';
  }

  /// Stops serving [localUrl], a URL from [wrap], and closes its provider
  /// connection.
  Future<void> release(String localUrl) async {
    final segments = Uri.tryParse(localUrl)?.pathSegments ?? const [];
    if (segments.isEmpty) return;
    final id = segments.last;
    _targets.remove(id);
    await _active.remove(id)?.abort();
  }

  Future<void> _abortAll() async {
    final relays = _active.values.toList();
    _active.clear();
    for (final relay in relays) {
      await relay.abort();
    }
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    _targets.clear();
    await _abortAll();
    if (server != null) await (await server).close(force: true);
  }

  Future<HttpServer> _bind() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
    return server;
  }

  Future<void> _handle(HttpRequest req) async {
    final seg = req.uri.pathSegments;
    final id = seg.length == 2 && seg[0] == 'v' ? seg[1] : null;
    final url = id == null ? null : _targets[id];
    if (id == null || url == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close().catchError((_) {});
      return;
    }
    // The player opens a new request to seek; the old one must not keep a
    // provider connection.
    await _active.remove(id)?.abort();
    final relay = _Relay(this, id, url, req);
    _active[id] = relay;
    await relay.run();
    if (_active[id] == relay) _active.remove(id);
  }
}

class _Relay {
  _Relay(this.proxy, this.id, this.url, this.req);

  final VodProxy proxy;
  final String id;
  final String url;
  final HttpRequest req;

  String get _tag => 'vod proxy ${id.substring(0, 6)}';

  /// Next byte to fetch from the provider, and the last byte wanted.
  int _pos = 0;
  int? _end;
  bool _resumable = false;

  HttpClient? _client;
  StreamSubscription<List<int>>? _sub;
  final _queue = Queue<List<int>>();
  int _queued = 0;
  Completer<void>? _wake;
  bool _upstreamDone = false;
  bool _aborted = false;
  bool _reconnecting = false;
  Object? _failure;

  Timer? _ticker;
  int _tickBytes = 0;
  bool _pausedInTick = false;
  double _peak = 0;
  final _samples = <double>[];
  DateTime _connectedAt = DateTime.now();

  int _reconnects = 0;
  int _served = 0;
  final _startedAt = DateTime.now();

  Future<void> run() async {
    final out = req.response;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    final HttpClientResponse first;
    try {
      // Ask for a range even when the player did not: providers often omit
      // Accept-Ranges, and the 206 answer proves a reconnect can resume.
      first = await _connect(req.method, range ?? 'bytes=0-');
    } catch (e) {
      appLog.warning('$_tag: provider open failed: ${e.runtimeType}');
      out.statusCode = HttpStatus.badGateway;
      await out.close().catchError((_) {});
      return;
    }
    if (_aborted) {
      await _closeUpstream();
      return;
    }

    final m = RegExp(r'bytes (\d+)-(\d+)/(\d+|\*)')
        .firstMatch(first.headers.value(HttpHeaders.contentRangeHeader) ?? '');
    if (first.statusCode == HttpStatus.partialContent && m != null) {
      _pos = int.parse(m[1]!);
      _end = int.parse(m[2]!);
      _resumable = true;
    }
    // The player asked for the whole file: answer as a plain 200.
    final whole = range == null && _resumable && _pos == 0;
    out.statusCode = whole ? HttpStatus.ok : first.statusCode;
    for (final h in [
      HttpHeaders.contentTypeHeader,
      if (!whole) HttpHeaders.contentRangeHeader,
      HttpHeaders.lastModifiedHeader,
    ]) {
      final v = first.headers.value(h);
      if (v != null) out.headers.set(h, v);
    }
    if (_resumable) {
      out.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    }
    if (first.contentLength >= 0) out.contentLength = first.contentLength;

    if (req.method == 'HEAD') {
      await _closeUpstream();
      await out.close().catchError((_) {});
      return;
    }

    // HttpResponse never reports a player that hung up: add and flush keep
    // succeeding, so the relay went on pulling the whole file from the
    // provider (TV, 2026-12-06). The raw socket reports it at once.
    out.persistentConnection = false;
    // Without a length the body ends when the socket closes.
    if (out.contentLength < 0) out.headers.chunkedTransferEncoding = false;
    final Socket socket;
    try {
      socket = await out.detachSocket();
    } catch (_) {
      await _closeUpstream();
      return;
    }
    socket.listen(
      (_) {},
      onError: (Object _) => unawaited(abort()),
      onDone: () => unawaited(abort()),
      cancelOnError: true,
    );

    appLog.info(
      '$_tag: open at ${_mb(_pos)} MB'
      '${_resumable ? '' : ' (provider cannot resume, no reconnects)'}',
    );
    _attach(first);
    _ticker = Timer.periodic(proxy.tick, (_) => _onTick());
    await _pump(socket);
  }

  Future<HttpClientResponse> _connect(String method, String? range) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = req.headers.value(HttpHeaders.userAgentHeader);
    _client = client;
    proxy._openUpstreams++;
    try {
      final r = await client.openUrl(method, Uri.parse(url));
      if (range != null) r.headers.set(HttpHeaders.rangeHeader, range);
      return await r.close();
    } catch (_) {
      await _closeUpstream();
      rethrow;
    }
  }

  void _attach(HttpClientResponse resp) {
    _connectedAt = DateTime.now();
    _peak = 0;
    _samples.clear();
    _tickBytes = 0;
    _pausedInTick = false;
    _sub = resp.listen(
      _onData,
      onError: (Object e) => _onUpstreamEnd(e),
      onDone: () => _onUpstreamEnd(null),
      cancelOnError: true,
    );
  }

  void _onData(List<int> chunk) {
    if (_aborted) return;
    _queue.add(chunk);
    _queued += chunk.length;
    _pos += chunk.length;
    _tickBytes += chunk.length;
    if (_queued >= proxy.maxBuffer) {
      _sub?.pause();
      _pausedInTick = true;
    }
    _signal();
  }

  void _onUpstreamEnd(Object? error) {
    if (_aborted || _reconnecting) return;
    final end = _end;
    if (_resumable && end != null && _pos <= end) {
      unawaited(_reconnect(error == null ? 'closed early' : 'error'));
      return;
    }
    if (error != null) _failure = error;
    _upstreamDone = true;
    unawaited(_closeUpstream());
    _signal();
  }

  void _onTick() {
    if (_aborted || _reconnecting || _sub == null) return;
    final paused = _pausedInTick || _sub!.isPaused;
    _pausedInTick = _sub!.isPaused;
    final bytes = _tickBytes;
    _tickBytes = 0;
    if (paused || !_resumable) return;
    final rate = bytes * 1000 / proxy.tick.inMilliseconds;
    _peak = max(_peak, rate);
    _samples.add(rate);
    if (_samples.length > proxy.window) _samples.removeAt(0);
    if (_samples.length < proxy.window) return;
    if (DateTime.now().difference(_connectedAt) < proxy.minConnectionAge) {
      return;
    }
    final avg = _samples.reduce((a, b) => a + b) / _samples.length;
    if (avg < _peak * proxy.slowRatio) {
      unawaited(
        _reconnect(
          'slow ${(avg / 1024).round()} KB/s, '
          'peak ${(_peak / 1024).round()} KB/s',
        ),
      );
    }
  }

  Future<void> _reconnect(String reason) async {
    if (_reconnecting || _aborted) return;
    _reconnecting = true;
    await _closeUpstream();
    final end = _end!;
    for (var attempt = 0; ; attempt++) {
      if (_aborted) return;
      try {
        final resp = await _connect('GET', 'bytes=$_pos-$end');
        final m = RegExp(
          r'bytes (\d+)-',
        ).firstMatch(resp.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        if (resp.statusCode != HttpStatus.partialContent ||
            m == null ||
            int.parse(m[1]!) != _pos) {
          throw HttpException('resume answered ${resp.statusCode}');
        }
        if (_aborted) {
          await _closeUpstream();
          return;
        }
        _reconnects++;
        proxy._reconnects++;
        appLog.info(
          '$_tag: reconnect #$_reconnects at ${_mb(_pos)} MB ($reason)',
        );
        _reconnecting = false;
        _attach(resp);
        return;
      } catch (e) {
        await _closeUpstream();
        if (attempt >= proxy.retryDelays.length) {
          appLog.warning('$_tag: reconnect failed ($reason): $e');
          _reconnecting = false;
          _failure = e;
          _upstreamDone = true;
          _signal();
          return;
        }
        await Future<void>.delayed(proxy.retryDelays[attempt]);
      }
    }
  }

  Future<void> _pump(Socket out) async {
    try {
      while (true) {
        if (_queue.isEmpty) {
          if (_aborted) break;
          if (_failure != null) throw _failure!;
          if (_upstreamDone) break;
          final wake = _wake = Completer<void>();
          await wake.future;
          continue;
        }
        final chunk = _queue.removeFirst();
        _queued -= chunk.length;
        final sub = _sub;
        if (sub != null &&
            sub.isPaused &&
            !_reconnecting &&
            _queued < proxy.maxBuffer ~/ 2) {
          sub.resume();
        }
        out.add(chunk);
        await out.flush();
        _served += chunk.length;
      }
      if (_aborted) {
        out.destroy();
      } else {
        await out.close();
      }
    } catch (_) {
      // The player closed the request (seek or exit), or the provider failed
      // for good: the short body tells the player the stream broke.
      out.destroy();
    } finally {
      await abort();
      final secs = DateTime.now().difference(_startedAt).inSeconds;
      appLog.info(
        '$_tag: served ${_mb(_served)} MB in ${secs}s, '
        'reconnects $_reconnects',
      );
    }
  }

  Future<void> abort() async {
    if (_aborted) return;
    _aborted = true;
    _ticker?.cancel();
    _queue.clear();
    _queued = 0;
    _signal();
    await _closeUpstream();
  }

  Future<void> _closeUpstream() async {
    final sub = _sub;
    final client = _client;
    _sub = null;
    _client = null;
    if (client != null) proxy._openUpstreams--;
    client?.close(force: true);
    await sub?.cancel();
  }

  void _signal() {
    final wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  static String _mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);
}
