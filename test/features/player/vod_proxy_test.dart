import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/features/player/vod_proxy.dart';

/// A provider that behaves like the measured one: no Accept-Ranges header,
/// and each connection sends a share of the requested bytes at full speed,
/// then trickles.
class _ThrottlingProvider {
  _ThrottlingProvider(this.size, {this.ranges = true});

  final int size;
  final bool ranges;
  late final HttpServer server;
  late final Uint8List data = Uint8List.fromList(
    List.generate(size, (i) => i % 251),
  );
  VodProxy? proxy;
  int requests = 0;
  int maxOpenAtRequest = 0;

  String get url => 'http://127.0.0.1:${server.port}/movie/u/p/1.mkv';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
  }

  Future<void> _serve(HttpRequest req) async {
    requests++;
    maxOpenAtRequest = max(maxOpenAtRequest, proxy?.openUpstreams ?? 0);
    final out = req.response;
    var start = 0;
    var end = size - 1;
    final m = RegExp(r'bytes=(\d+)-(\d*)')
        .firstMatch(req.headers.value('range') ?? '');
    if (ranges) {
      if (m != null) {
        start = int.parse(m[1]!);
        if (m[2]!.isNotEmpty) end = int.parse(m[2]!);
        out.statusCode = 206;
        out.headers.set('content-range', 'bytes $start-$end/$size');
      }
    }
    out.contentLength = end - start + 1;
    final burst = max(64 * 1024, (end - start + 1) * 3 ~/ 10);
    try {
      var pos = start;
      final fastEnd = min(end + 1, start + burst);
      out.add(data.sublist(pos, fastEnd));
      pos = fastEnd;
      while (pos <= end) {
        await out.flush();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final next = min(end + 1, pos + 1024);
        out.add(data.sublist(pos, next));
        pos = next;
      }
      await out.close();
    } catch (_) {
      // The relay hung up to reconnect.
    }
  }
}

Future<(HttpClientResponse, Uint8List)> _get(
  String url, {
  String? range,
}) async {
  final client = HttpClient();
  final req = await client.getUrl(Uri.parse(url));
  if (range != null) req.headers.set('range', range);
  final resp = await req.close();
  final builder = BytesBuilder(copy: false);
  await resp.forEach(builder.add);
  client.close();
  return (resp, builder.takeBytes());
}

void main() {
  late _ThrottlingProvider provider;
  late VodProxy proxy;

  Future<void> setUpProvider({
    bool ranges = true,
    int size = 2 << 20,
    int maxBuffer = 8 << 20,
  }) async {
    provider = _ThrottlingProvider(size, ranges: ranges);
    await provider.start();
    proxy = VodProxy(
      maxBuffer: maxBuffer,
      tick: const Duration(milliseconds: 50),
      window: 2,
      minConnectionAge: const Duration(milliseconds: 150),
      retryDelays: const [Duration(milliseconds: 50)],
    );
    provider.proxy = proxy;
  }

  tearDown(() async {
    await proxy.close();
    await provider.server.close(force: true);
  });

  test(
    'reconnects past the throttle and delivers every byte in order',
    () async {
      await setUpProvider();
      final watch = Stopwatch()..start();
      final (resp, body) = await _get(await proxy.wrap(provider.url));
      watch.stop();

      expect(resp.statusCode, 200);
      expect(body, provider.data);
      expect(proxy.reconnects, greaterThan(0));
      expect(provider.maxOpenAtRequest, 1);
      // Throttled alone, the 70% after the first burst takes ~70 s.
      expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    },
  );

  test('a slow reader fills the buffer and still gets every byte', () async {
    await setUpProvider(maxBuffer: 128 << 10);
    final client = HttpClient();
    final resp = await (await client.getUrl(
      Uri.parse(await proxy.wrap(provider.url)),
    )).close();
    final builder = BytesBuilder(copy: false);
    final done = Completer<void>();
    late final StreamSubscription<List<int>> sub;
    sub = resp.listen((chunk) {
      builder.add(chunk);
      // Read like a player: a little, then wait for the picture to catch up.
      sub.pause(Future<void>.delayed(const Duration(milliseconds: 2)));
    }, onDone: done.complete);
    await done.future;
    client.close();

    expect(builder.takeBytes(), provider.data);
  });

  test('a range request resumes at the asked byte', () async {
    await setUpProvider();
    const from = 1500000;
    final (resp, body) = await _get(
      await proxy.wrap(provider.url),
      range: 'bytes=$from-',
    );

    expect(resp.statusCode, 206);
    expect(
      resp.headers.value('content-range'),
      'bytes $from-${(2 << 20) - 1}/${2 << 20}',
    );
    expect(body, provider.data.sublist(from));
  });

  test('a new request for the same stream drops the old connection', () async {
    await setUpProvider();
    final local = await proxy.wrap(provider.url);
    final client = HttpClient();
    final first = await (await client.getUrl(Uri.parse(local))).close();
    final sub = first.listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final (_, body) = await _get(local, range: 'bytes=1000000-');
    await sub.cancel();
    client.close(force: true);

    expect(body, provider.data.sublist(1000000));
    expect(provider.maxOpenAtRequest, 1);
  });

  Future<void> waitFor(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  // A closed player whose reader keeps the request open but stops reading.
  Future<(HttpClient, StreamSubscription<List<int>>)> stalledReader(
    String local,
  ) async {
    final client = HttpClient();
    final resp = await (await client.getUrl(Uri.parse(local))).close();
    final sub = resp.listen((_) {})..pause();
    await waitFor(() => proxy.openUpstreams == 1);
    return (client, sub);
  }

  test('a new stream closes the relay of the one before', () async {
    await setUpProvider();
    final old = await proxy.wrap(provider.url);
    final (client, sub) = await stalledReader(old);
    expect(proxy.openUpstreams, 1);

    final next = await proxy.wrap(provider.url);
    expect(proxy.openUpstreams, 0);
    final (staleResp, _) = await _get(old);
    expect(staleResp.statusCode, 404);

    final (_, body) = await _get(next, range: 'bytes=1000000-');
    expect(body, provider.data.sublist(1000000));
    expect(provider.maxOpenAtRequest, 1);
    await sub.cancel();
    client.close(force: true);
  });

  test('release closes the provider connection of an idle reader', () async {
    await setUpProvider();
    final local = await proxy.wrap(provider.url);
    final (client, sub) = await stalledReader(local);

    await proxy.release(local);
    expect(proxy.openUpstreams, 0);
    final (resp, _) = await _get(local);
    expect(resp.statusCode, 404);
    await sub.cancel();
    client.close(force: true);
  });

  test('a player that hangs up closes the provider connection', () async {
    await setUpProvider(size: 8 << 20);
    final local = Uri.parse(await proxy.wrap(provider.url));
    final socket = await Socket.connect(local.host, local.port);
    socket.write('GET ${local.path} HTTP/1.1\r\nHost: x\r\n\r\n');
    var got = 0;
    final sub = socket.listen((d) => got += d.length);
    await waitFor(() => got > 0);
    await sub.cancel();
    socket.destroy();

    await waitFor(() => proxy.openUpstreams == 0);
    expect(proxy.openUpstreams, 0);
    final requests = provider.requests;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(provider.requests, requests, reason: 'no reconnects after hang-up');
  });

  test('a provider without ranges is passed through as is', () async {
    await setUpProvider(ranges: false, size: 256 << 10);
    final (resp, body) = await _get(await proxy.wrap(provider.url));

    expect(resp.statusCode, 200);
    expect(body, provider.data);
    expect(proxy.reconnects, 0);
  });

  test('an unknown path is not served', () async {
    await setUpProvider();
    final local = await proxy.wrap(provider.url);
    final (resp, _) = await _get(
      '${local.substring(0, local.lastIndexOf('/'))}/nope',
    );

    expect(resp.statusCode, 404);
    expect(provider.requests, 0);
  });
}
