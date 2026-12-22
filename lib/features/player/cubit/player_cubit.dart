import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../core/logging/app_logger.dart';
import '../../../data/models/models.dart';
import '../../../data/repositories/repositories.dart';
import '../video_controller.dart';

/// Why playback could not start. Mapped to localized text by the screen.
enum PlaybackFailure {
  /// The provider/server could not be reached at all.
  network,

  /// The provider answered, but the stream is gone (404).
  unavailable,

  /// The provider rejected the request (401/403): subscription limits,
  /// too many connections, geo-block.
  refused,

  /// No answer in time.
  timeout,

  /// Playback started, then the picture froze: the TV's video decoder
  /// stopped answering.
  stuck,

  /// Anything else — the backend failed for a reason we cannot classify.
  unknown,
}

/// UI state for the player screen.
class PlayerUiState extends Equatable {
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final List<MediaTrack> audioTracks;
  final List<MediaTrack> subtitleTracks;
  final int? activeAudio;

  /// Showing subtitle track; null when subtitles are off.
  final int? activeSubtitle;
  final bool showControls;
  final double volume;
  final bool muted;
  final String? streamBadge;

  /// Opening the stream, or re-buffering mid-playback — the screen shows a
  /// spinner. Distinct from [isPlaying] false, which is a deliberate pause.
  final bool loading;

  /// Seconds loaded ahead while holding after a stall, out of
  /// [refillTargetSec]; null when not holding.
  final int? refillLoadedSec;
  final int refillTargetSec;

  /// Playback could not start. When set, the screen shows the reason and a
  /// retry instead of a black rectangle.
  final PlaybackFailure? error;

  const PlayerUiState({
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.activeAudio,
    this.activeSubtitle,
    this.showControls = true,
    this.volume = 1.0,
    this.muted = false,
    this.streamBadge,
    this.loading = true,
    this.refillLoadedSec,
    this.refillTargetSec = 0,
    this.error,
  });

  /// Sentinel used to distinguish "clear to null" from "leave unchanged" in
  /// [copyWith]. Pass [clearStreamBadge] instead of `streamBadge: null` when
  /// you want to remove the badge.
  static const _unset = Object();

  PlayerUiState copyWith({
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    List<MediaTrack>? audioTracks,
    List<MediaTrack>? subtitleTracks,
    int? activeAudio,
    // ignore: library_private_types_in_public_api
    Object? activeSubtitle = _unset,
    bool? showControls,
    double? volume,
    bool? muted,
    // ignore: library_private_types_in_public_api
    Object? streamBadge = _unset,
    bool? loading,
    // ignore: library_private_types_in_public_api
    Object? refillLoadedSec = _unset,
    int? refillTargetSec,
    // ignore: library_private_types_in_public_api
    Object? error = _unset,
  }) => PlayerUiState(
    isPlaying: isPlaying ?? this.isPlaying,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    audioTracks: audioTracks ?? this.audioTracks,
    subtitleTracks: subtitleTracks ?? this.subtitleTracks,
    activeAudio: activeAudio ?? this.activeAudio,
    activeSubtitle: identical(activeSubtitle, _unset)
        ? this.activeSubtitle
        : activeSubtitle as int?,
    showControls: showControls ?? this.showControls,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    streamBadge: identical(streamBadge, _unset)
        ? this.streamBadge
        : streamBadge as String?,
    loading: loading ?? this.loading,
    refillLoadedSec: identical(refillLoadedSec, _unset)
        ? this.refillLoadedSec
        : refillLoadedSec as int?,
    refillTargetSec: refillTargetSec ?? this.refillTargetSec,
    error: identical(error, _unset) ? this.error : error as PlaybackFailure?,
  );

  @override
  List<Object?> get props => [
    isPlaying,
    position,
    duration,
    audioTracks,
    subtitleTracks,
    activeAudio,
    activeSubtitle,
    showControls,
    volume,
    muted,
    streamBadge,
    loading,
    refillLoadedSec,
    refillTargetSec,
    error,
  ];
}

/// Cubit managing all player interactions: playback, captions, progress saving.
class PlayerCubit extends Cubit<PlayerUiState> {
  final PlayerController _controller;
  final PlaybackRepository _playback;

  final String itemKey;
  final String url;
  final String title;
  final String? subtitle;
  final MediaKind kind;
  final String playlistId;

  StreamSubscription<PlayerStatus>? _statusSub;
  Timer? _bitrateTimer;
  Timer? _controlsTimer;
  Timer? _progressTimer;

  /// Set once playback has actually produced motion, so the spinner is not
  /// shown again for a deliberate pause.
  bool _started = false;

  /// How long the controls stay on screen after the last interaction before
  /// auto-hiding (only while playing).
  static const controlsIdleTimeout = Duration(seconds: 4);

  /// How often watch progress is persisted during playback. On a TV the app is
  /// usually killed/backgrounded without a clean [close], so relying on close()
  /// alone loses the position — we checkpoint periodically instead.
  static const progressSaveInterval = Duration(seconds: 10);

  /// A finished item replays from the start; its "watched" row is only
  /// overwritten once the replay gets this far. Hopping through an episode
  /// with Previous/Next otherwise turned it back into "unfinished at 0:01".
  static const rewatchCommitAfter = Duration(minutes: 1);

  bool _replayingWatched = false;

  PlayerCubit(
    this._controller,
    this._playback, {
    required this.itemKey,
    required this.url,
    required this.title,
    this.subtitle,
    required this.kind,
    required this.playlistId,
    this.recentKey,
    this.subtitlesByDefault = false,
    this.seekSettle = const Duration(milliseconds: 600),
    this.wrapUrl,
    this.releaseUrl,
  }) : super(const PlayerUiState());

  /// Routes a movie or episode through a local relay (see `VodProxy`); live
  /// channels and a failed relay play the provider's URL directly.
  final Future<String> Function(String url)? wrapUrl;

  /// Stops the relay behind a URL from [wrapUrl] when this player lets go.
  final Future<void> Function(String localUrl)? releaseUrl;
  String? _relayUrl;

  Future<void> _releaseRelay() async {
    final relay = _relayUrl;
    final release = releaseUrl;
    _relayUrl = null;
    if (relay == null || release == null) return;
    try {
      await release(relay);
    } catch (e, st) {
      appLog.handle(e, st, 'vod proxy release failed');
    }
  }

  /// How long skip presses must pause before the seek is sent.
  final Duration seekSettle;

  /// Browsable key recorded in "recently viewed" (e.g. `series:<id>` for an
  /// episode). Falls back to [itemKey] when null (movies/channels).
  final String? recentKey;

  /// Turn on the first subtitle track when the stream has one: the user's
  /// last choice, kept in the accessibility settings.
  final bool subtitlesByDefault;

  /// Whether this is a live channel (not resumable VOD).
  bool get isLive => kind == MediaKind.channel;

  /// Formats a bitrate/resolution badge string from the controller's current data.
  ///
  /// Priority:
  ///   1. If [bitRate] (bits/s) is non-null and > 0 → bytes per second, as
  ///      MB/s (≥ 1 MB/s) or KB/s, the units the download speed uses.
  ///   2. If bitRate is 0 or null → fall back to [resolutionBadge] (e.g. "1280×720").
  ///   3. If neither is available → return null (no badge shown).
  static String? computeStreamBadge({
    required int? bitRate,
    required String? resolutionBadge,
  }) {
    if (bitRate != null && bitRate > 0) {
      final bytes = bitRate / 8;
      if (bytes >= 1 << 20) {
        return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB/s';
      }
      return '${(bytes / 1024).round()} KB/s';
    }
    return resolutionBadge; // may be null
  }

  /// Classifies a start failure into a reason the screen can show in the
  /// user's language. The exception and stack trace go to the log, not to the
  /// screen — backend messages are developer text and often English-only.
  static PlaybackFailure classifyStartFailure(Object e) {
    final text = e.toString().toLowerCase();
    if (text.contains('403') ||
        text.contains('401') ||
        text.contains('unauthor') ||
        text.contains('forbidden')) {
      return PlaybackFailure.refused;
    }
    if (text.contains('404') || text.contains('not found')) {
      return PlaybackFailure.unavailable;
    }
    if (text.contains('timeout') || text.contains('timed out')) {
      return PlaybackFailure.timeout;
    }
    if (text.contains('socket') ||
        text.contains('connection') ||
        text.contains('network') ||
        text.contains('host') ||
        text.contains('handshake')) {
      return PlaybackFailure.network;
    }
    return PlaybackFailure.unknown;
  }

  /// Retries after a failure — clears the error and runs [start] again.
  ///
  /// [start] wires up a status subscription and timers, so the previous set is
  /// torn down first; otherwise every retry would add another.
  Future<void> retry() async {
    if (isClosed || state.error == null) return;
    await _endSession();
    _started = false;
    emit(state.copyWith(loading: true, error: null, showControls: true));
    await start();
  }

  /// A frozen picture reopens by itself once; asking the user to press
  /// Retry for what Retry would do anyway is a wasted step. Frozen again
  /// soon after means reopening does not help, so then show Retry.
  static const autoReopenWindow = Duration(minutes: 2);
  DateTime? _autoReopenedAt;
  bool _autoReopening = false;

  void _onStuck() {
    if (_autoReopening || _suspended || state.error != null) return;
    final last = _autoReopenedAt;
    if (last != null && DateTime.now().difference(last) < autoReopenWindow) {
      emit(state.copyWith(loading: false, error: PlaybackFailure.stuck));
      return;
    }
    _autoReopenedAt = DateTime.now();
    _autoReopening = true;
    appLog.info('picture stuck: reopening $itemKey by itself');
    unawaited(
      Future<void>(() async {
        await _endSession();
        _started = false;
        if (isClosed) return;
        emit(state.copyWith(loading: true));
        await start();
      }).whenComplete(() => _autoReopening = false),
    );
  }

  Future<void> _endSession() async {
    _bitrateTimer?.cancel();
    _bitrateTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    final sub = _statusSub;
    _statusSub = null;
    await sub?.cancel();
  }

  /// Bumped when the app goes to the background, so a [start] still opening
  /// the stream stops instead of playing on a released player.
  int _session = 0;
  bool _suspended = false;
  bool _resumePlaying = true;

  /// Frees the player when the app leaves the screen (Home, TV standby).
  ///
  /// A decoder left open while Android freezes the app and the TV deep-sleeps
  /// jams, can never be freed, and blacks out every video after it (TV
  /// 2026-12-04). [resumeFromBackground] opens the stream again.
  Future<void> suspendForBackground() async {
    if (isClosed || _suspended) return;
    _suspended = true;
    _session++;
    _resumePlaying = state.isPlaying || !_started;
    _seekTimer?.cancel();
    _seekTarget = null;
    await _saveProgress();
    appLog.info('app in background: releasing player for $itemKey');
    await _controller.release();
    await _releaseRelay();
    await _endSession();
  }

  /// Reopens the stream after [suspendForBackground]: VOD at the saved
  /// position, live at the live edge. Stays paused if it was paused.
  Future<void> resumeFromBackground() async {
    if (isClosed || !_suspended) return;
    _suspended = false;
    _started = false;
    emit(state.copyWith(loading: true, error: null, showControls: true));
    appLog.info('app back: reopening $itemKey');
    final session = _session;
    await start();
    if (!_resumePlaying && session == _session && !isClosed) {
      await _controller.pause();
    }
  }

  /// Initializes the player (resuming from saved progress) and starts.
  Future<void> start() async {
    final session = _session;
    // An empty URL means a screen built the route without one (favorites did
    // this for movies). The backend answers with "invalid or unsupported
    // media", which reads like a dead stream — name it for what it is.
    if (url.isEmpty) {
      appLog.error('play $itemKey aborted: no stream url');
      emit(state.copyWith(loading: false, error: PlaybackFailure.unavailable));
      return;
    }

    // Resolve the resume position BEFORE initialize so the backend can apply
    // it at load. A watched item replays from the start instead of resuming at
    // the final seconds.
    Duration? startAt;
    if (!isLive) {
      final progress = await _playback.progressFor(itemKey);
      _replayingWatched = progress?.isWatched ?? false;
      if (progress != null && !progress.isWatched && progress.positionSec > 0) {
        startAt = Duration(seconds: progress.positionSec);
      }
    }

    // The play-attempt log is the forensic record for "this item won't play"
    // reports: origin is logged by the router, this line has the exact URL.
    appLog.info(
      'play ${kind.name} $itemKey resume=${startAt?.inSeconds ?? 0}s '
      'controller=${_controller.runtimeType} url=${scrubUrl(url)}',
    );

    var playUrl = url;
    final wrap = wrapUrl;
    if (!isLive && wrap != null) {
      try {
        playUrl = _relayUrl = await wrap(url);
      } catch (e, st) {
        appLog.handle(e, st, 'vod proxy unavailable, playing direct');
      }
    }

    if (session != _session || isClosed) return;
    try {
      await _controller.initialize(playUrl, startAt: startAt);
      if (session != _session || isClosed) return;
      _applyTracks();
      await _controller.play();
    } catch (e, st) {
      if (session != _session) return;
      // Surfaced on screen rather than rethrown: an unhandled error here left
      // the player showing a black rectangle with no explanation.
      appLog.handle(e, st, 'player start failed for $itemKey');
      if (!isClosed) {
        emit(state.copyWith(loading: false, error: classifyStartFailure(e)));
      }
      return;
    }

    // Record in "recently viewed" for ALL kinds (incl. live, which isn't saved
    // as resumable progress). Fire-and-forget — never block playback start.
    unawaited(
      _playback
          .recordView(playlistId: playlistId, itemKey: recentKey ?? itemKey)
          .catchError((_) {}),
    );

    // Best-effort: keep the screen awake during playback. Fire-and-forget so
    // player setup never blocks on the platform channel.
    unawaited(WakelockPlus.enable().catchError((_) {}));

    if (session != _session || isClosed) return;
    _statusSub = _controller.status.listen((s) {
      if (isClosed) return;
      if (s.stuck) {
        _onStuck();
        return;
      }
      if (s.isPlaying || s.position > Duration.zero) _started = true;
      final wasPlaying = state.isPlaying;
      emit(
        state.copyWith(
          isPlaying: s.isPlaying,
          position: _seekTarget ?? s.position,
          duration: s.duration,
          // Spinner while the backend re-buffers, and until playback has
          // actually begun — opening a stream can take seconds on a TV, and a
          // deliberate pause later must not bring the spinner back.
          loading: s.buffering || !_started,
          refillLoadedSec: s.refillLoaded?.inSeconds,
          refillTargetSec: s.refillTarget.inSeconds,
          streamBadge: _streamBadge(),
        ),
      );
      // React only to actual play/pause transitions — not every position tick,
      // which would continuously reset the hide timer and never hide.
      if (s.isPlaying != wasPlaying) {
        if (s.isPlaying) {
          _scheduleHideControls();
        } else {
          // Keep controls visible while paused.
          _controlsTimer?.cancel();
          emit(state.copyWith(showControls: true));
        }
      }
    });

    // Poll bitrate every 2 seconds and update the stream badge.
    _bitrateTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _tickBitrate(),
    );

    // Checkpoint watch progress periodically so an abrupt TV kill/background
    // (no clean close) doesn't lose the position. Live channels are skipped
    // inside _saveProgress().
    if (!isLive) {
      _progressTimer = Timer.periodic(
        progressSaveInterval,
        (_) => _tickSaveProgress(),
      );
    }

    // Emit initial state from the controller. The status ticks that fire
    // during initialize()/play() land before the subscription above exists,
    // so the spinner has to be resolved from the controller here too —
    // otherwise it hangs until the next tick.
    if (_controller.isPlaying || _controller.position > Duration.zero) {
      _started = true;
    }
    emit(
      state.copyWith(
        isPlaying: _controller.isPlaying,
        position: _controller.position,
        duration: _controller.duration,
        loading: !_started,
        streamBadge: _streamBadge(),
      ),
    );

    // Begin the idle countdown so controls auto-hide once playback is running.
    _scheduleHideControls();
  }

  /// Reveals the controls and (re)starts the idle countdown. Call on any user
  /// interaction (key press, tap, pointer move).
  void revealControls() {
    if (isClosed) return;
    if (!state.showControls) emit(state.copyWith(showControls: true));
    _scheduleHideControls();
  }

  /// Arms the idle timer to hide controls after [controlsIdleTimeout].
  /// Only auto-hides while playing — paused playback keeps controls visible.
  void _scheduleHideControls() {
    _controlsTimer?.cancel();
    if (!state.isPlaying) return;
    _controlsTimer = Timer(controlsIdleTimeout, () {
      if (!isClosed) emit(state.copyWith(showControls: false));
    });
  }

  /// Hides the controls immediately — **for testing only** (avoids waiting on
  /// the real idle [Timer]).
  void hideControlsForTesting() {
    if (!isClosed) emit(state.copyWith(showControls: false));
  }

  /// Samples [PlayerController.currentBitRate] and emits an updated badge.
  ///
  /// Called by [_bitrateTimer] every 2 seconds. Exposed as
  /// [pollBitrateBadgeForTesting] so unit tests can drive it directly without
  /// needing to control a real [Timer].
  void _tickBitrate() {
    if (isClosed) return;
    final b = _controller.currentBitRate;
    if (b == null || b <= 0) {
      _bitrateSamples.clear();
    } else {
      _bitrateSamples.add(b);
      if (_bitrateSamples.length > bitrateWindow) _bitrateSamples.removeAt(0);
    }
    emit(state.copyWith(streamBadge: _streamBadge()));
  }

  /// The instantaneous rate swings from 0 to several MB/s between reads, too
  /// fast to read; the badge shows the average of the last 30 s instead.
  static const bitrateWindow = 15;
  final _bitrateSamples = <int>[];

  String? _streamBadge() => computeStreamBadge(
    bitRate: _bitrateSamples.isEmpty
        ? _controller.currentBitRate
        : _bitrateSamples.reduce((a, b) => a + b) ~/ _bitrateSamples.length,
    resolutionBadge: _controller.streamBadge,
  );

  // ignore: invalid_annotation_target
  /// Triggers one poll tick — **for testing only**.
  // @visibleForTesting (avoids adding flutter dependency in cubit layer)
  void pollBitrateBadgeForTesting() => _tickBitrate();

  /// Toggles play/pause.
  Future<void> togglePlayPause() async {
    if (_controller.isPlaying) {
      await _controller.pause();
    } else {
      await _controller.play();
    }
  }

  /// Skips forward 10 seconds, clamped to duration.
  void skipForward() => _queueSkip(const Duration(seconds: 10));

  /// Skips backward 10 seconds, clamped to zero.
  void skipBackward() => _queueSkip(const Duration(seconds: -10));

  Duration? _seekTarget;
  Timer? _seekTimer;

  /// Presses add up into one target, shown at once, and a single seek goes
  /// out once they pause for [seekSettle]. Five quick presses used to be five
  /// overlapping seeks, after which the TV's decoder delivered no frames
  /// while audio played on (Nov 14 2026).
  void _queueSkip(Duration delta) {
    var target = (_seekTarget ?? _controller.position) + delta;
    final duration = _controller.duration;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    _seekTarget = target;
    emit(state.copyWith(position: target));
    _seekTimer?.cancel();
    _seekTimer = Timer(seekSettle, _commitSkip);
  }

  Future<void> _commitSkip() async {
    final target = _seekTarget;
    if (target == null || isClosed) return;
    try {
      await _controller.seek(target);
    } catch (e) {
      appLog.error('seek to ${target.inSeconds}s failed: $e');
    } finally {
      if (_seekTarget == target) _seekTarget = null;
    }
  }

  /// Toggles caption display on/off.
  /// Set once the user picks a track, so a reopen (back from the
  /// background, retry) keeps their choice.
  bool _tracksChosen = false;

  void _applyTracks() {
    final subs = _controller.subtitleTracks;
    final audio = _controller.audioTracks;
    int? wantSub;
    if (_tracksChosen) {
      final a = state.activeAudio;
      if (a != null && a < audio.length && a != _controller.activeAudio) {
        _controller.selectAudio(a);
      }
      final sub = state.activeSubtitle;
      wantSub = sub != null && sub < subs.length ? sub : null;
    } else if (subtitlesByDefault && subs.isNotEmpty) {
      wantSub = subs.first.id;
    }
    // Each switch makes MDK read the file again; switch only on a change.
    if (wantSub != _controller.activeSubtitle) {
      _controller.selectSubtitle(wantSub);
    }
    emit(
      state.copyWith(
        audioTracks: audio,
        subtitleTracks: subs,
        activeAudio: _controller.activeAudio,
        activeSubtitle: _controller.activeSubtitle,
      ),
    );
  }

  void selectAudio(int id) {
    _tracksChosen = true;
    _controller.selectAudio(id);
    emit(state.copyWith(activeAudio: id));
  }

  /// Shows subtitle track [id], or turns subtitles off when null.
  void selectSubtitle(int? id) {
    _tracksChosen = true;
    _controller.selectSubtitle(id);
    emit(state.copyWith(activeSubtitle: id));
  }

  /// Sets the playback volume, clamped to [0.0, 1.0].
  Future<void> setVolume(double v) async {
    final clamped = v.clamp(0.0, 1.0);
    await _controller.setVolume(clamped);
    emit(state.copyWith(volume: clamped));
  }

  double? _preMuteVolume;

  /// Toggles mute. Stores pre-mute volume on mute and restores on un-mute.
  Future<void> toggleMute() async {
    if (state.muted) {
      // Un-mute: restore saved volume
      final restored = _preMuteVolume ?? 1.0;
      _preMuteVolume = null;
      await _controller.setVolume(restored);
      emit(state.copyWith(volume: restored, muted: false));
    } else {
      // Mute: save current volume and set to 0
      _preMuteVolume = state.volume;
      await _controller.setVolume(0.0);
      emit(state.copyWith(muted: true));
    }
  }

  /// Seeks to the given position.
  Future<void> seekTo(Duration position) async {
    _seekTimer?.cancel();
    _seekTarget = null;
    await _controller.seek(position);
  }

  /// Periodic checkpoint driven by [_progressTimer].
  void _tickSaveProgress() {
    if (isClosed) return;
    unawaited(_saveProgress());
  }

  /// Forces one progress checkpoint immediately. Called when the app is
  /// backgrounded/paused (the common TV exit, where [close] may never run) and
  /// usable by tests to avoid waiting on the periodic [Timer].
  Future<void> saveProgressNow() => _saveProgress();

  Future<void> _saveProgress() async {
    if (isLive) return;
    // A zero position carries no resume information and would clobber an
    // existing resume point — e.g. backing out while the stream is still
    // buffering, before the resume seek has landed. Applies to the periodic
    // tick, the app-background save, and close() alike.
    if (_controller.position <= Duration.zero) return;
    if (_replayingWatched && _controller.position < rewatchCommitAfter) return;
    await _playback.saveProgress(
      WatchProgress(
        itemKey: itemKey,
        playlistId: playlistId,
        kind: kind,
        positionSec: _controller.position.inSeconds,
        durationSec: _controller.duration.inSeconds,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  @override
  Future<void> close() async {
    _seekTimer?.cancel();
    _bitrateTimer?.cancel();
    _bitrateTimer = null;
    _controlsTimer?.cancel();
    _controlsTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    try {
      await _saveProgress();
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      await _statusSub?.cancel();
    } finally {
      await _controller.dispose();
      await _releaseRelay();
    }
    return super.close();
  }
}
