import 'dart:async';
import 'dart:io' show Platform;

import 'package:equatable/equatable.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:video_player/video_player.dart';

import '../../core/debug_flags.dart';
import '../../core/logging/app_logger.dart';

/// Immutable snapshot of the player state.
class PlayerStatus extends Equatable {
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool buffering;

  /// While holding after a stall: how much is loaded ahead so far, out of
  /// [refillTarget]. Null when not holding.
  final Duration? refillLoaded;
  final Duration refillTarget;

  /// The picture stopped while it should be playing: the hardware decoder
  /// stopped answering and only a fresh player can recover.
  final bool stuck;

  const PlayerStatus({
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.buffering,
    this.refillLoaded,
    this.refillTarget = Duration.zero,
    this.stuck = false,
  });

  @override
  List<Object?> get props => [
    isPlaying,
    position,
    duration,
    buffering,
    refillLoaded,
    refillTarget,
    stuck,
  ];
}

/// An audio or subtitle track the stream offers. [id] is its number among
/// tracks of the same kind, as MDK counts them.
class MediaTrack extends Equatable {
  const MediaTrack({required this.id, required this.label});

  final int id;

  /// The track's title or language name; empty when the stream names neither.
  final String label;

  @override
  List<Object?> get props => [id, label];
}

/// Abstract interface that all player backends implement.
abstract class PlayerController {
  /// Prepares [url] for playback. When [startAt] is given, playback begins
  /// at that position (resume) — backends apply it in the most reliable way
  /// they support (video_player: a seek after initialization).
  Future<void> initialize(String url, {Duration? startAt});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double v);
  double get volume;
  Stream<PlayerStatus> get status;
  Duration get position;
  Duration get duration;
  bool get isPlaying;

  /// Best-effort stream quality badge (e.g. resolution like "1280×720").
  ///
  /// Returns null until the video is initialized and size info is available.
  /// Note: real download-speed/bitrate is not exposed by the fvp-via-video_player
  /// abstraction, so this surfaces video resolution instead.
  String? get streamBadge;

  /// Real-time bitrate from fvp's [MediaInfo.bitRate] (bits per second).
  ///
  /// Returns null when unavailable (before init, or when fvp returns 0/throws).
  /// When playing, fvp updates this to the current network bitrate.
  int? get currentBitRate;

  /// Frees the native player and its decoder but keeps this controller usable:
  /// [initialize] opens a new one. Used when the app goes to the background.
  Future<void> release();

  /// Tracks of the open stream; empty before [initialize].
  List<MediaTrack> get audioTracks;
  List<MediaTrack> get subtitleTracks;

  /// The playing audio track, and the showing subtitle track (null: off).
  int? get activeAudio;
  int? get activeSubtitle;

  void selectAudio(int id);
  void selectSubtitle(int? id);

  Future<void> dispose();
}

/// Concrete adapter that wraps [VideoPlayerController] and registers fvp once.
class VideoPlayerControllerAdapter implements PlayerController {
  static bool _fvpRegistered = false;

  VideoPlayerController? _controller;
  final _statusCtrl = StreamController<PlayerStatus>.broadcast();
  bool _initialized = false;
  double _volume = 1.0;

  /// Whether the underlying [VideoPlayerController] is ready to render.
  bool get isInitialized => _initialized && _controller != null;

  /// The native [VideoPlayerController] — only valid after [initialize].
  VideoPlayerController get nativeController {
    assert(_controller != null, 'Call initialize() first');
    return _controller!;
  }

  @override
  Future<void> initialize(String url, {Duration? startAt}) async {
    if (!_fvpRegistered) {
      // fvp/MDK is the player on every platform. On Android TV PowerVR GPUs
      // MDK's 10-bit EGLConfig corrupts video — MainActivity sets
      // EGL_SDR_DEPTH=8 (fvp#374).
      // 'tunnel' is OFF until wang-bin/fvp#420 is fixed in MDK. With it,
      // MediaCodec writes straight into the platform view's SurfaceView (the
      // only path that keeps 4K at full rate here: 24fps at 4K24, 56fps at
      // 4K60, against ~22 through GL), but seeking froze the picture while
      // audio played, and a frozen decoder is never released. Through GL,
      // maxWidth/maxHeight scale 4K down to 1080p.
      // Audio backend: AudioTrack, see kAudioRenderer.
      fvp.registerWith(
        options: Platform.isAndroid
            ? {
                'maxWidth': 1920,
                'maxHeight': 1088,
                // Back to true once fvp#420 is fixed (see above).
                'tunnel': false,
                // In-cache seeks froze the picture on the TV (7 of 11 on
                // 2026-12-11, against 1 of 15 seeks to the source).
                'seekInCache': false,
                'player': {
                  if (kAudioRenderer.isNotEmpty)
                    'audio.renderer': kAudioRenderer,
                  // MDK defaults to 1s min / 4s max buffered ahead — too
                  // shallow for jittery IPTV providers — fvp starved at
                  // ~5fps input while the provider burst-served 10MB/s,
                  // where mpv rode the same links with 10-13s cached.
                  // Docs: "Large
                  // value is recommended. Latency is not affected."
                  // 60 s ahead (~45 MB at 6 Mb/s) leaves room for the
                  // 30 s refill after a stall, see refillAhead.
                  'buffer': '2000+60000',
                },
                // MDK's own log. 'info' ships (decoder open/close, seeks,
                // stream info, errors); FVP_CAPTURE raises it to every line
                // for upstream reports. main.dart routes both into the
                // pullable app log.
                'global': {'logLevel': kFvpCaptureBuild ? 'all' : 'info'},
              }
            : null,
      );
      _fvpRegistered = true;
    }

    // Re-entrant: PlayerCubit.retry() calls initialize again on the same
    // adapter, so drop whatever the failed attempt left behind.
    unawaited(_dropNative('reopen'));
    await _awaitClosing();
    _stuck = false;
    _frozenSince = null;
    _lastCheck = null;
    _lastPosition = Duration.zero;

    // SurfaceView platform view on Android: its own display layer, which MDK
    // renders into through GL. Texture path on desktop.
    final c = VideoPlayerController.networkUrl(
      Uri.parse(url),
      viewType: Platform.isAndroid
          ? VideoViewType.platformView
          : VideoViewType.textureView,
      // PlayerCubit releases and reopens the player on Android itself.
      // video_player's own pause/play on resume also fired on controllers
      // already replaced, and threw (TV 2026-12-13).
      videoPlayerOptions: Platform.isAndroid
          ? VideoPlayerOptions(allowBackgroundPlayback: true)
          : null,
    );
    _controller = c;
    await c.initialize();
    // Released while opening (app sent to the background): already disposed.
    if (_controller != c) return;
    _initialized = true;
    _pendingStart = null;
    _endRefill();
    // fvp reports live streams with a near-infinite duration.
    _isVod = _controller!.value.duration < const Duration(days: 1);
    if (startAt != null && startAt > Duration.zero) {
      if (Platform.isAndroid) {
        _pendingStart = startAt;
      } else {
        await _controller!.seekTo(startAt);
      }
    }

    _readTracks(c);

    _controller!.addListener(_onControllerUpdate);
    _watchdog?.cancel();
    _watchdog = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkStuck(),
    );
    _emit();
  }

  var _audioTracks = const <MediaTrack>[];
  var _subtitleTracks = const <MediaTrack>[];
  int? _activeAudio;
  int? _activeSubtitle;

  void _readTracks(VideoPlayerController c) {
    final info = c.getMediaInfo();
    List<MediaTrack> tracks(Iterable<Map<String, String>>? metadata) => [
      for (final (i, m) in (metadata ?? const <Map<String, String>>[]).indexed)
        MediaTrack(id: i, label: trackLabel(m)),
    ];
    _audioTracks = tracks(info?.audio?.map((t) => t.metadata));
    _subtitleTracks = tracks(info?.subtitle?.map((t) => t.metadata));
    _activeAudio =
        c.getActiveAudioTracks()?.firstOrNull ??
        (_audioTracks.isEmpty ? null : 0);
    // MDK opens with the first subtitle track on. Left as is: every switch
    // makes it read the file again, and seeks right after the two switches
    // done here before hung the picture (TV 2026-12-06).
    _activeSubtitle = _subtitleTracks.isEmpty
        ? null
        : c.getActiveSubtitleTracks()?.firstOrNull;
    appLog.info(
      'tracks: audio=${_audioTracks.map((t) => t.label).toList()} '
      'subtitles=${_subtitleTracks.map((t) => t.label).toList()}',
    );
  }

  /// A track's display name: its title, else its language, else empty.
  static String trackLabel(Map<String, String> metadata) {
    final title = metadata['title']?.trim() ?? '';
    if (title.isNotEmpty) return title;
    final lang = (metadata['language'] ?? metadata['lang'] ?? '').trim();
    if (lang.isEmpty || lang == 'und') return '';
    return _languageNames[lang.toLowerCase()] ?? lang.toUpperCase();
  }

  /// Common ISO 639 codes, named in their own language so no translation is
  /// needed.
  static const _languageNames = {
    'en': 'English',
    'eng': 'English',
    'ar': 'العربية',
    'ara': 'العربية',
    'fr': 'Français',
    'fre': 'Français',
    'fra': 'Français',
    'es': 'Español',
    'spa': 'Español',
    'de': 'Deutsch',
    'ger': 'Deutsch',
    'deu': 'Deutsch',
    'it': 'Italiano',
    'ita': 'Italiano',
    'pt': 'Português',
    'por': 'Português',
    'tr': 'Türkçe',
    'tur': 'Türkçe',
    'ru': 'Русский',
    'rus': 'Русский',
    'hi': 'हिन्दी',
    'hin': 'हिन्दी',
    'ur': 'اردو',
    'urd': 'اردو',
    'fa': 'فارسی',
    'per': 'فارسی',
    'fas': 'فارسی',
    'nl': 'Nederlands',
    'dut': 'Nederlands',
    'nld': 'Nederlands',
  };

  @override
  List<MediaTrack> get audioTracks => _audioTracks;
  @override
  List<MediaTrack> get subtitleTracks => _subtitleTracks;
  @override
  int? get activeAudio => _activeAudio;
  @override
  int? get activeSubtitle => _activeSubtitle;

  @override
  void selectAudio(int id) {
    if (id == _activeAudio) return;
    // MDK reloads after a track switch; like a skip, that is not a stall.
    _lastSeekAt = DateTime.now();
    _controller?.setAudioTracks([id]);
    _activeAudio = id;
    appLog.info('audio track -> $id');
  }

  @override
  void selectSubtitle(int? id) {
    if (id == _activeSubtitle) return;
    _lastSeekAt = DateTime.now();
    _controller?.setSubtitleTracks(id == null ? const [] : [id]);
    _activeSubtitle = id;
    appLog.info('subtitle track -> ${id ?? 'off'}');
  }

  /// Picture frozen this long while playing, not buffering: the decoder
  /// stopped answering (TV 2026-12-04: after deep standby, 4 jammed decoders,
  /// black video). Waiting longer never brought one back.
  static const stuckAfter = Duration(seconds: 12);

  /// Frozen this long with data loaded ahead counts too, even if MDK reports
  /// buffering: a jammed decoder can look like a stall that never ends.
  static const stuckWithDataAfter = Duration(seconds: 60);

  Timer? _watchdog;
  Duration _lastPosition = Duration.zero;
  DateTime? _frozenSince;
  bool _stuck = false;

  DateTime? _lastCheck;

  void _checkStuck() {
    final c = _controller;
    if (c == null || _stuck) return;
    // A late tick means the app was frozen (TV standby), not the decoder.
    final now = DateTime.now();
    final last = _lastCheck;
    _lastCheck = now;
    if (last != null && now.difference(last) > const Duration(seconds: 10)) {
      _frozenSince = null;
      return;
    }
    final v = c.value;
    final moved = v.position != _lastPosition;
    _lastPosition = v.position;
    if (!_wantPlay || moved) {
      _frozenSince = null;
      return;
    }
    final since = _frozenSince ??= DateTime.now();
    final frozen = DateTime.now().difference(since);
    final playing = v.isPlaying && !v.isBuffering && !_refilling;
    if ((playing && frozen >= stuckAfter) ||
        (!_refilling &&
            frozen >= stuckWithDataAfter &&
            _loadedAhead(v) >= const Duration(seconds: 10))) {
      _stuck = true;
      appLog.error(
        'picture stuck at ${v.position.inSeconds}s for ${frozen.inSeconds}s '
        '(buffering=${v.isBuffering}, ahead=${_loadedAhead(v).inSeconds}s): '
        'decoder not responding',
      );
      _emit();
    }
  }

  /// Native players whose release never finished (fvp#412): each one keeps a
  /// hardware decoder and its video memory until the app process dies.
  static int leakedPlayers = 0;

  static final closing = CloseGate();

  static Future<void> _awaitClosing() async {
    final watch = Stopwatch()..start();
    final open = await closing.wait();
    if (open > 0) {
      appLog.error('opening while $open old player(s) still closing');
    } else if (watch.elapsedMilliseconds > 0) {
      appLog.info('waited ${watch.elapsedMilliseconds} ms for old player');
    }
  }

  /// Detaches the current native player and frees it in the background,
  /// logging how long the native release took, or that it never finished.
  Future<void> _dropNative(String why) {
    _endRefill();
    _watchdog?.cancel();
    _watchdog = null;
    final old = _controller;
    _controller = null;
    _initialized = false;
    if (old == null) return Future.value();
    old.removeListener(_onControllerUpdate);
    final watch = Stopwatch()..start();
    var done = false;
    var leaked = false;
    final alarm = Timer(const Duration(seconds: 5), () {
      if (done) return;
      leaked = true;
      leakedPlayers++;
      appLog.error(
        'player release ($why) not finished after 5 s: decoder leaked, '
        '$leakedPlayers so far',
      );
    });
    final release = old.dispose().then(
      (_) {
        done = true;
        alarm.cancel();
        if (leaked) leakedPlayers--;
        appLog.info(
          'player released ($why) in ${watch.elapsedMilliseconds} ms',
        );
      },
      onError: (Object e, StackTrace st) {
        done = true;
        alarm.cancel();
        appLog.handle(e, st, 'player release ($why) failed');
      },
    );
    closing.track(release);
    return release;
  }

  @override
  Future<void> release() async {
    _wantPlay = false;
    _pendingStart = null;
    _frozenSince = null;
    unawaited(_dropNative('background'));
  }

  void _onControllerUpdate() {
    final v = _controller?.value;
    if (v != null && v.hasError && v.errorDescription != _lastLoggedError) {
      _lastLoggedError = v.errorDescription;
      appLog.error('fvp error: ${v.errorDescription}');
    }
    _checkRefill();
    _emit();
  }

  /// Seconds of movie/episode to have loaded before playing on after a stall.
  ///
  /// MDK resumes once 2 s is loaded, so a provider sending slower than the
  /// file plays stalls every few seconds (Nov 21 on the TV: 112 stalls in
  /// 40 min of a 6 Mb/s episode). Holding until 30 s is loaded turns that
  /// into a few longer waits. Live is left alone: it arrives in real time.
  static const refillAhead = Duration(seconds: 30);

  bool _isVod = false;
  // A seek's own load is not a stall: skips stay quick.
  static const _seekGrace = Duration(seconds: 10);
  DateTime _lastSeekAt = DateTime(0);
  bool _wantPlay = false;
  bool _refilling = false;
  DateTime? _refillSince;
  int _refillLoggedAt = 0;
  Timer? _refillTimer;

  Duration _loadedAhead(VideoPlayerValue v) {
    for (final r in v.buffered) {
      if (r.start <= v.position + const Duration(seconds: 1) &&
          r.end >= v.position) {
        return r.end - v.position;
      }
    }
    return Duration.zero;
  }

  void _checkRefill() {
    final c = _controller;
    if (c == null || !_isVod) return;
    final v = c.value;
    if (!_refilling) {
      if (_wantPlay &&
          _pendingStart == null &&
          DateTime.now().difference(_lastSeekAt) > _seekGrace &&
          v.isPlaying &&
          v.isBuffering &&
          v.position > const Duration(seconds: 3) &&
          // MDK can report buffering with plenty loaded (switching a track
          // does): holding then ended at once and restarted, in a loop
          // that hung the player.
          _loadedAhead(v) < refillAhead) {
        _refilling = true;
        _refillSince = DateTime.now();
        _refillLoggedAt = 0;
        appLog.info(
          'stall at ${v.position.inSeconds}s: holding for '
          '${refillAhead.inSeconds}s of buffer',
        );
        unawaited(c.pause());
        _refillTimer = Timer.periodic(
          const Duration(milliseconds: 500),
          // fvp refreshes buffered ranges only when asked for the position,
          // which video_player stops doing while paused.
          (_) {
            if (_controller != c) return;
            c.position.then((_) {
              _checkRefill();
              _emit();
            });
          },
        );
      }
      return;
    }
    final ahead = _loadedAhead(v);
    final secs = DateTime.now().difference(_refillSince!).inSeconds;
    if (secs >= _refillLoggedAt + 5) {
      _refillLoggedAt = secs;
      appLog.info('refill ${ahead.inSeconds}s loaded after ${secs}s');
    }
    final atEnd =
        v.duration > Duration.zero &&
        v.position + ahead >= v.duration - const Duration(seconds: 1);
    if (ahead >= refillAhead || atEnd) {
      final waited = DateTime.now().difference(_refillSince!);
      appLog.info(
        'refilled ${ahead.inSeconds}s in '
        '${waited.inMilliseconds} ms, playing on',
      );
      _endRefill();
      if (_wantPlay) unawaited(c.play());
    }
  }

  void _endRefill() {
    _refilling = false;
    _refillTimer?.cancel();
    _refillTimer = null;
  }

  String? _lastLoggedError;

  void _emit() {
    if (_statusCtrl.isClosed) return;
    final ctrl = _controller;
    if (ctrl == null) return;
    _statusCtrl.add(
      PlayerStatus(
        isPlaying: ctrl.value.isPlaying || _refilling,
        position: _pendingStart ?? ctrl.value.position,
        duration: ctrl.value.duration,
        buffering: ctrl.value.isBuffering || _refilling,
        refillLoaded: _refilling ? _loadedAhead(ctrl.value) : null,
        refillTarget: refillAhead,
        stuck: _stuck,
      ),
    );
  }

  /// Android resume position, applied by [play] once playback is rolling.
  ///
  /// On the TV, seeking while the stream opens left the hardware decoder
  /// black 4 times in 5 (TV logs 2026-11-17/18, tunnel off): the platform
  /// view's surface attaches mid-seek. Seeks during playback work, so play
  /// from 0 muted and seek once the first second has played.
  Duration? _pendingStart;

  @override
  Future<void> play() async {
    _wantPlay = true;
    await _controller?.play();
    final target = _pendingStart;
    if (target != null) unawaited(_resumeOnceRolling(target));
  }

  Future<void> _resumeOnceRolling(Duration target) async {
    final c = _controller;
    if (c == null) return;
    await c.setVolume(0);
    try {
      final rolling = Completer<void>();
      void check() {
        final v = c.value;
        // A full second in: the surface is attached and frames are flowing.
        if (v.isPlaying &&
            !v.isBuffering &&
            v.position >= const Duration(seconds: 1)) {
          if (!rolling.isCompleted) rolling.complete();
        }
      }

      c.addListener(check);
      check();
      final opened = DateTime.now();
      await rolling.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {},
      );
      c.removeListener(check);
      if (_controller != c) return;
      if (_pendingStart == target) {
        appLog.info(
          'resume seek to ${target.inSeconds}s after '
          '${DateTime.now().difference(opened).inMilliseconds} ms '
          '(at ${c.value.position.inMilliseconds} ms)',
        );
        _lastSeekAt = DateTime.now();
        await c.seekTo(target);
        _pendingStart = null;
      }
    } finally {
      // Whatever happens above, never leave the video silent.
      if (_controller == c) await c.setVolume(_volume);
    }
  }

  @override
  Future<void> pause() async {
    _wantPlay = false;
    _endRefill();
    await _controller?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    _pendingStart = null;
    _lastSeekAt = DateTime.now();
    await _controller?.seekTo(position);
  }

  @override
  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    await _controller?.setVolume(_volume);
  }

  @override
  double get volume => _volume;

  @override
  Stream<PlayerStatus> get status => _statusCtrl.stream;

  @override
  Duration get position =>
      _pendingStart ?? _controller?.value.position ?? Duration.zero;

  @override
  Duration get duration => _controller?.value.duration ?? Duration.zero;

  @override
  bool get isPlaying => (_controller?.value.isPlaying ?? false) || _refilling;

  @override
  String? get streamBadge {
    final size = _controller?.value.size;
    if (size == null || size.isEmpty) return null;
    return '${size.width.toInt()}×${size.height.toInt()}';
  }

  @override
  int? get currentBitRate {
    if (!_initialized || _controller == null) return null;
    try {
      // fvp extension on VideoPlayerController: getMediaInfo() returns MediaInfo
      // whose bitRate field is updated to the real-time value during playback.
      return _controller!.getMediaInfo()?.bitRate;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    await _statusCtrl.close();
    await _dropNative('close');
  }
}

/// Native player releases still running. TV logs 2026-12-11: five of six
/// leaked decoders were releases still running when the next player opened;
/// none that finished first leaked.
class CloseGate {
  CloseGate({this.maxWait = const Duration(seconds: 5)});

  final Duration maxWait;
  final _pending = <Future<void>>{};

  void track(Future<void> release) {
    _pending.add(release);
    release.whenComplete(() => _pending.remove(release)).ignore();
  }

  /// Waits up to [maxWait] for every tracked release; returns how many are
  /// still running (0 when all finished).
  Future<int> wait() async {
    if (_pending.isEmpty) return 0;
    try {
      await Future.wait(_pending.toList()).timeout(maxWait);
    } on TimeoutException {
      return _pending.length;
    }
    return 0;
  }
}
