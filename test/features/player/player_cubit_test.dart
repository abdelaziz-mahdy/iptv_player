import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/data/models/models.dart';
import 'package:iptv_player/features/player/cubit/player_cubit.dart';
import 'package:iptv_player/features/player/video_controller.dart';
import 'package:iptv_player/data/repositories/fakes/fake_repositories.dart';

import 'fake_player_controller.dart';

void main() {
  group('PlayerCubit', () {
    late FakePlayerController controller;
    late FakePlaybackRepository playback;
    late PlayerCubit cubit;

    setUp(() {
      controller = FakePlayerController();
      playback = FakePlaybackRepository();
      cubit = PlayerCubit(
        controller,
        playback,
        itemKey: 'movie:m1',
        url: 'http://x',
        title: 'Dune',
        kind: MediaKind.movie,
        playlistId: 'p1',
      );
    });

    tearDown(() => cubit.close());

    group('controls auto-hide', () {
      test('controls start visible after start()', () async {
        await cubit.start();
        expect(cubit.state.showControls, isTrue);
      });

      test('revealControls re-shows controls after being hidden', () async {
        await cubit.start();
        cubit.hideControlsForTesting();
        expect(cubit.state.showControls, isFalse);

        cubit.revealControls();
        expect(cubit.state.showControls, isTrue);
      });

      test(
        'pausing keeps controls visible (no auto-hide while paused)',
        () async {
          await cubit.start();
          expect(cubit.state.isPlaying, isTrue);
          cubit.hideControlsForTesting();
          expect(cubit.state.showControls, isFalse);

          await cubit.togglePlayPause(); // pause
          await Future<void>.delayed(const Duration(milliseconds: 10));

          expect(cubit.state.isPlaying, isFalse);
          expect(
            cubit.state.showControls,
            isTrue,
            reason: 'Controls must reappear and stay when paused',
          );
        },
      );
    });

    group('live-aware progress', () {
      test('channel kind: after start()+close(), no progress saved', () async {
        final liveController = FakePlayerController();
        final livePlayback = FakePlaybackRepository();
        final liveCubit = PlayerCubit(
          liveController,
          livePlayback,
          itemKey: 'channel:c1',
          url: 'http://live',
          title: 'NOOR One',
          kind: MediaKind.channel,
          playlistId: 'p1',
        );
        await liveCubit.start();
        await liveCubit.close();

        final saved = await livePlayback.progressFor('channel:c1');
        expect(
          saved,
          isNull,
          reason: 'Live channels must not persist watch progress',
        );
      });

      test('movie kind: after start()+close(), progress IS saved', () async {
        final movieController = FakePlayerController();
        final moviePlayback = FakePlaybackRepository();
        final movieCubit = PlayerCubit(
          movieController,
          moviePlayback,
          itemKey: 'movie:m1',
          url: 'http://vod',
          title: 'Dune',
          kind: MediaKind.movie,
          playlistId: 'p1',
        );
        await movieCubit.start();
        await movieController.seek(const Duration(seconds: 60));
        await movieCubit.close();

        final saved = await moviePlayback.progressFor('movie:m1');
        expect(
          saved,
          isNotNull,
          reason: 'VOD (movie) must persist watch progress on close',
        );
        expect(saved!.positionSec, 60);
      });

      test(
        'movie kind: saveProgressNow() persists mid-playback (no close)',
        () async {
          final controller = FakePlayerController();
          final playback = FakePlaybackRepository();
          final cubit = PlayerCubit(
            controller,
            playback,
            itemKey: 'movie:m2',
            url: 'http://vod',
            title: 'Dune',
            kind: MediaKind.movie,
            playlistId: 'p1',
          );
          await cubit.start();
          await controller.seek(const Duration(seconds: 120));

          // Simulates the periodic timer / app-background checkpoint firing
          // before any clean close().
          await cubit.saveProgressNow();

          final saved = await playback.progressFor('movie:m2');
          expect(
            saved,
            isNotNull,
            reason: 'progress must persist mid-playback, not only on close',
          );
          expect(saved!.positionSec, 120);
          await cubit.close();
        },
      );

      test('channel kind: saveProgressNow() persists nothing (live)', () async {
        final controller = FakePlayerController();
        final playback = FakePlaybackRepository();
        final cubit = PlayerCubit(
          controller,
          playback,
          itemKey: 'channel:c2',
          url: 'http://live',
          title: 'NOOR One',
          kind: MediaKind.channel,
          playlistId: 'p1',
        );
        await cubit.start();
        await controller.seek(const Duration(seconds: 120));
        await cubit.saveProgressNow();

        expect(await playback.progressFor('channel:c2'), isNull);
        await cubit.close();
      });

      test(
        'start() records the item in recently-viewed (live included)',
        () async {
          final playback = FakePlaybackRepository();
          final cubit = PlayerCubit(
            FakePlayerController(),
            playback,
            itemKey: 'channel:c1',
            url: 'http://live',
            title: 'NOOR One',
            kind: MediaKind.channel,
            playlistId: 'p1',
          );
          await cubit.start();
          await Future<void>.delayed(Duration.zero);

          final recent = await playback
              .recentlyViewed('p1', prefix: 'channel:')
              .first;
          expect(recent, contains('channel:c1'));

          await cubit.close();
        },
      );

      test(
        'start() records recentKey (series) when playing an episode',
        () async {
          final playback = FakePlaybackRepository();
          final cubit = PlayerCubit(
            FakePlayerController(),
            playback,
            itemKey: 'episode:e9',
            url: 'http://vod',
            title: 'Ep 9',
            kind: MediaKind.episode,
            playlistId: 'p1',
            recentKey: 'series:s1',
          );
          await cubit.start();
          await Future<void>.delayed(Duration.zero);

          final recent = await playback
              .recentlyViewed('p1', prefix: 'series:')
              .first;
          expect(recent, contains('series:s1'));
          expect(recent, isNot(contains('episode:e9')));

          await cubit.close();
        },
      );

      test('isLive returns true for channel, false for movie', () {
        final liveController = FakePlayerController();
        final liveCubit = PlayerCubit(
          liveController,
          FakePlaybackRepository(),
          itemKey: 'channel:c1',
          url: 'http://live',
          title: 'Live',
          kind: MediaKind.channel,
          playlistId: 'p1',
        );
        expect(liveCubit.isLive, isTrue);
        liveCubit.close();

        expect(cubit.isLive, isFalse);
      });

      test('channel start() does NOT resume from saved progress', () async {
        // Seed a fake progress entry before the live cubit starts
        final liveController = FakePlayerController();
        final livePlayback = FakePlaybackRepository();
        await livePlayback.saveProgress(
          WatchProgress(
            itemKey: 'channel:c1',
            playlistId: 'p1',
            kind: MediaKind.channel,
            positionSec: 300,
            durationSec: 0,
            updatedAt: DateTime.utc(2026),
          ),
        );

        final liveCubit = PlayerCubit(
          liveController,
          livePlayback,
          itemKey: 'channel:c1',
          url: 'http://live',
          title: 'NOOR One',
          kind: MediaKind.channel,
          playlistId: 'p1',
        );
        await liveCubit.start();

        // The controller should NOT have been seeked (position stays at zero)
        expect(
          liveController.position,
          Duration.zero,
          reason: 'Live channels must not seek to a resume position',
        );

        await liveCubit.close();
      });
    });

    group('resume & watched handling', () {
      // FakePlayerController reports a 90-minute (5400 s) duration.
      WatchProgress progressAt(int pos) => WatchProgress(
        itemKey: 'movie:m1',
        playlistId: 'p1',
        kind: MediaKind.movie,
        positionSec: pos,
        durationSec: 5400,
        updatedAt: DateTime.utc(2026),
      );

      test('partially watched item resumes at the saved position', () async {
        await playback.saveProgress(progressAt(2400));
        await cubit.start();
        expect(controller.position, const Duration(seconds: 2400));
      });

      test('watched item (>= 95%) restarts from the beginning', () async {
        await playback.saveProgress(progressAt(5300)); // ~98% watched
        await cubit.start();
        expect(
          controller.position,
          Duration.zero,
          reason:
              'A finished item must replay from the start, not resume '
              'at the last seconds',
        );
      });

      test('a brief replay of a watched item keeps it watched', () async {
        // TV log: Previous/Next hopping opened a finished episode for two
        // seconds and saved 0:01 over its "watched" row.
        await playback.saveProgress(progressAt(5300));
        await cubit.start();
        await controller.seek(const Duration(seconds: 2));
        await cubit.saveProgressNow();
        expect((await playback.progressFor('movie:m1'))!.isWatched, isTrue);
      });

      test('a real rewatch of a watched item saves its position', () async {
        await playback.saveProgress(progressAt(5300));
        await cubit.start();
        await controller.seek(const Duration(minutes: 5));
        await cubit.saveProgressNow();
        expect((await playback.progressFor('movie:m1'))!.positionSec, 300);
      });

      test(
        'closing before playback begins keeps the existing resume point',
        () async {
          // User backs out while the stream is still buffering: the controller
          // position is still zero. That zero must not clobber the real
          // resume point saved by an earlier session.
          await playback.saveProgress(progressAt(2400));

          final earlyExitCubit = PlayerCubit(
            FakePlayerController(),
            playback,
            itemKey: 'movie:m1',
            url: 'http://vod',
            title: 'Dune',
            kind: MediaKind.movie,
            playlistId: 'p1',
          );
          await earlyExitCubit.close(); // never started

          final saved = await playback.progressFor('movie:m1');
          expect(
            saved!.positionSec,
            2400,
            reason: 'a zero-position save must not overwrite real progress',
          );
        },
      );
    });

    test('start() → isPlaying true', () async {
      await cubit.start();
      expect(cubit.state.isPlaying, isTrue);
    });

    test('togglePlayPause() flips isPlaying', () async {
      await cubit.start();
      expect(cubit.state.isPlaying, isTrue);
      await cubit.togglePlayPause();
      expect(cubit.state.isPlaying, isFalse);
      await cubit.togglePlayPause();
      expect(cubit.state.isPlaying, isTrue);
    });

    test('skipForward() advances position by 10s', () async {
      await cubit.start();
      cubit.skipForward();
      expect(
        cubit.state.position,
        const Duration(seconds: 10),
        reason: 'the target shows at once',
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(controller.position, const Duration(seconds: 10));
    });

    group('skip presses', () {
      late PlayerCubit quick;

      setUp(() {
        quick = PlayerCubit(
          controller,
          playback,
          itemKey: 'movie:m1',
          url: 'http://x',
          title: 'Dune',
          kind: MediaKind.movie,
          playlistId: 'p1',
          seekSettle: const Duration(milliseconds: 20),
        );
      });

      tearDown(() => quick.close());

      test('rapid presses become one seek to the summed target', () async {
        await quick.start();
        quick.skipForward();
        quick.skipForward();
        quick.skipForward();
        expect(quick.state.position, const Duration(seconds: 30));
        expect(
          controller.seekCount,
          0,
          reason: 'nothing reaches the backend while presses keep coming',
        );

        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(controller.seekCount, 1);
        expect(controller.position, const Duration(seconds: 30));
      });

      test('backward presses add up and stop at zero', () async {
        await quick.start();
        await quick.seekTo(const Duration(seconds: 15));
        controller.seekCount = 0;

        quick.skipBackward();
        quick.skipBackward();
        expect(quick.state.position, Duration.zero);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(controller.seekCount, 1);
        expect(controller.position, Duration.zero);
      });

      test('playback ticks do not pull the shown time back mid-skip', () async {
        await quick.start();
        quick.skipForward();
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(quick.state.position, const Duration(seconds: 10));
      });
    });

    group('tracks', () {
      const tracks = [
        MediaTrack(id: 0, label: 'English'),
        MediaTrack(id: 1, label: 'العربية'),
      ];

      PlayerCubit make({bool subtitlesByDefault = false}) => PlayerCubit(
        controller,
        playback,
        itemKey: 'movie:m1',
        url: 'http://x',
        title: 'Dune',
        kind: MediaKind.movie,
        playlistId: 'p1',
        subtitlesByDefault: subtitlesByDefault,
      );

      setUp(() {
        controller.audioTracks = tracks;
        controller.subtitleTracks = tracks;
        // MDK opens a stream with the first track of each kind on.
        controller.activeAudio = 0;
        controller.activeSubtitle = 0;
      });

      test('start lists the stream tracks, subtitles off', () async {
        final c = make();
        addTearDown(c.close);
        await c.start();
        expect(c.state.audioTracks, tracks);
        expect(c.state.subtitleTracks, tracks);
        expect(c.state.activeAudio, 0);
        expect(c.state.activeSubtitle, isNull);
        expect(controller.trackSwitches, ['subtitle:off']);
      });

      test('subtitles on by default keeps the track MDK opened with', () async {
        final c = make(subtitlesByDefault: true);
        addTearDown(c.close);
        await c.start();
        expect(c.state.activeSubtitle, 0);
        expect(controller.activeSubtitle, 0);
        expect(controller.trackSwitches, isEmpty);
      });

      test('a reopen does not switch tracks that are already right', () async {
        final c = make(subtitlesByDefault: true);
        addTearDown(c.close);
        await c.start();
        await c.suspendForBackground();
        await c.resumeFromBackground();
        expect(controller.activeSubtitle, 0);
        expect(controller.trackSwitches, isEmpty);
      });

      test('picking tracks reaches the player and survives a reopen', () async {
        final c = make();
        addTearDown(c.close);
        await c.start();
        c.selectAudio(1);
        c.selectSubtitle(1);
        expect(controller.activeAudio, 1);
        expect(controller.activeSubtitle, 1);

        // The reopened stream starts on its defaults again.
        controller.activeAudio = 0;
        controller.activeSubtitle = 0;
        await c.suspendForBackground();
        await c.resumeFromBackground();
        expect(controller.activeAudio, 1);
        expect(controller.activeSubtitle, 1);
        expect(c.state.activeSubtitle, 1);
      });
    });

    test('kind and playlistId are stored on the cubit', () {
      expect(cubit.kind, MediaKind.movie);
      expect(cubit.playlistId, 'p1');
    });

    test('setVolume(0.3) sets state.volume to 0.3', () async {
      await cubit.start();
      await cubit.setVolume(0.3);
      expect(cubit.state.volume, closeTo(0.3, 0.001));
    });

    test('setVolume clamps values outside 0..1', () async {
      await cubit.start();
      await cubit.setVolume(1.5);
      expect(cubit.state.volume, 1.0);
      await cubit.setVolume(-0.5);
      expect(cubit.state.volume, 0.0);
    });

    test('toggleMute() sets muted=true and volume 0 on controller', () async {
      await cubit.start();
      await cubit.setVolume(0.7);
      await cubit.toggleMute();
      expect(cubit.state.muted, isTrue);
      expect(controller.volume, closeTo(0.0, 0.001));
    });

    test('toggleMute() twice restores original volume', () async {
      await cubit.start();
      await cubit.setVolume(0.3);
      await cubit.toggleMute();
      expect(cubit.state.muted, isTrue);
      await cubit.toggleMute();
      expect(cubit.state.muted, isFalse);
      expect(cubit.state.volume, closeTo(0.3, 0.001));
      expect(controller.volume, closeTo(0.3, 0.001));
    });

    // ── computeStreamBadge pure-function unit tests ──────────────────────────

    group('computeStreamBadge()', () {
      test('≥ 1 MB/s → "X.X MB/s" with one decimal', () {
        expect(
          PlayerCubit.computeStreamBadge(
            bitRate: 20 * 1024 * 1024,
            resolutionBadge: null,
          ),
          '2.5 MB/s',
        );
      });

      test('exactly 1 MB/s → "1.0 MB/s"', () {
        expect(
          PlayerCubit.computeStreamBadge(
            bitRate: 8 * 1024 * 1024,
            resolutionBadge: null,
          ),
          '1.0 MB/s',
        );
      });

      test('< 1 MB/s → "X KB/s"', () {
        expect(
          PlayerCubit.computeStreamBadge(
            bitRate: 1400000,
            resolutionBadge: null,
          ),
          '171 KB/s',
        );
      });

      test('bitRate == 0 → falls back to resolutionBadge', () {
        expect(
          PlayerCubit.computeStreamBadge(
            bitRate: 0,
            resolutionBadge: '1280×720',
          ),
          '1280×720',
        );
      });

      test('bitRate == null → falls back to resolutionBadge', () {
        expect(
          PlayerCubit.computeStreamBadge(
            bitRate: null,
            resolutionBadge: '1920×1080',
          ),
          '1920×1080',
        );
      });

      test('bitRate == 0 and resolutionBadge == null → returns null', () {
        expect(
          PlayerCubit.computeStreamBadge(bitRate: 0, resolutionBadge: null),
          isNull,
        );
      });
    });

    // ── Integration: streamBadge in cubit state ───────────────────────────────

    test(
      'start() → streamBadge reflects the fake controller bitrate in bytes',
      () async {
        controller.currentBitRate = 4200000;
        await cubit.start();
        expect(cubit.state.streamBadge, '513 KB/s');
      },
    );

    test('start() with currentBitRate=0 → badge falls back to null (no resolution in fake)', () async {
      controller.currentBitRate = 0;
      await cubit.start();
      // FakePlayerController.streamBadge returns null → no badge
      expect(cubit.state.streamBadge, isNull);
    });

    test(
      'pollBitrateBadgeForTesting() shows the average of recent samples',
      () async {
        // Start with 2 Mb/s
        controller.currentBitRate = 2000000;
        await cubit.start();
        expect(cubit.state.streamBadge, '244 KB/s');

        // Simulate a timer tick with a different bitrate
        controller.currentBitRate = 500000;
        cubit.pollBitrateBadgeForTesting();
        expect(cubit.state.streamBadge, '61 KB/s');

        // Another tick: the badge averages the samples, (0.5 + 1.5) / 2.
        controller.currentBitRate = 1500000;
        cubit.pollBitrateBadgeForTesting();
        expect(cubit.state.streamBadge, '122 KB/s');

        // bitRate drops to 0 → fallback to resolution (null in fake)
        controller.currentBitRate = 0;
        cubit.pollBitrateBadgeForTesting();
        expect(cubit.state.streamBadge, isNull);
      },
    );

    test('pollBitrateBadgeForTesting() is a no-op after close()', () async {
      controller.currentBitRate = 1000000;
      await cubit.start();
      expect(cubit.state.streamBadge, '122 KB/s');

      // Close the cubit
      await cubit.close();

      // Calling the poll after close must not throw even though isClosed==true
      expect(() => cubit.pollBitrateBadgeForTesting(), returnsNormally);
    });
    group('background', () {
      test('releases the player and saves the position', () async {
        await cubit.start();
        await controller.seek(const Duration(minutes: 5));
        await cubit.suspendForBackground();

        expect(controller.releaseCount, 1);
        final saved = await playback.progressFor('movie:m1');
        expect(saved?.positionSec, 300);
      });

      test('coming back reopens at the saved position and plays', () async {
        await cubit.start();
        await controller.seek(const Duration(minutes: 5));
        await cubit.suspendForBackground();
        await cubit.resumeFromBackground();
        await Future<void>.delayed(Duration.zero);

        expect(controller.initializeCount, 2);
        expect(controller.position, const Duration(minutes: 5));
        expect(cubit.state.isPlaying, isTrue);
      });

      test('a paused video stays paused when coming back', () async {
        await cubit.start();
        await controller.seek(const Duration(minutes: 5));
        await cubit.togglePlayPause();
        expect(cubit.state.isPlaying, isFalse);

        await cubit.suspendForBackground();
        await cubit.resumeFromBackground();
        await Future<void>.delayed(Duration.zero);
        expect(controller.isPlaying, isFalse);
      });

      test('resume without a suspend does nothing', () async {
        await cubit.start();
        await cubit.resumeFromBackground();
        expect(controller.initializeCount, 1);
      });

      test(
        'a frozen picture while going to the background does not reopen',
        () async {
          await cubit.start();
          await Future<void>.delayed(Duration.zero);
          expect(controller.playCount, 1);

          // Standby froze the app mid-suspend: the stuck check still fires.
          final suspending = cubit.suspendForBackground();
          controller.stuck = true;
          controller.emitStatusForTesting();
          controller.stuck = false;
          await suspending;
          await Future<void>.delayed(Duration.zero);
          expect(controller.initializeCount, 1);

          await cubit.resumeFromBackground();
          await Future<void>.delayed(Duration.zero);
          expect(controller.initializeCount, 2);
          expect(controller.playCount, 2);
          expect(cubit.state.isPlaying, isTrue);
        },
      );

      test('a second suspend does not release twice', () async {
        await cubit.start();
        await cubit.suspendForBackground();
        await cubit.suspendForBackground();
        expect(controller.releaseCount, 1);
      });
    });

    group('loading and failures', () {
      test('start() clears loading once playback produces motion', () async {
        expect(cubit.state.loading, isTrue, reason: 'spinner before start');
        await cubit.start();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.loading, isFalse);
        expect(cubit.state.error, isNull);
      });

      test('re-buffering mid-playback shows the spinner again', () async {
        await cubit.start();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.loading, isFalse);

        controller.buffering = true;
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.loading, isTrue);

        controller.buffering = false;
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.loading, isFalse);
      });

      test('holding after a stall reports how much is loaded', () async {
        await cubit.start();
        await Future<void>.delayed(Duration.zero);

        controller.buffering = true;
        controller.refillLoaded = const Duration(seconds: 12);
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.loading, isTrue);
        expect(cubit.state.refillLoadedSec, 12);
        expect(cubit.state.refillTargetSec, 30);

        controller.buffering = false;
        controller.refillLoaded = null;
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.refillLoadedSec, isNull);
      });

      test('a deliberate pause does NOT bring the spinner back', () async {
        await cubit.start();
        await Future<void>.delayed(Duration.zero);
        await cubit.togglePlayPause();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.isPlaying, isFalse);
        expect(cubit.state.loading, isFalse);
      });

      test('an empty url fails fast, without asking the backend', () async {
        final empty = PlayerCubit(
          controller,
          playback,
          itemKey: 'movie:m1',
          url: '',
          title: 'Dune',
          kind: MediaKind.movie,
          playlistId: 'p1',
        );
        addTearDown(empty.close);

        await empty.start();
        expect(empty.state.error, PlaybackFailure.unavailable);
        expect(empty.state.loading, isFalse);
        expect(controller.initializeCount, 0);
      });

      test('start() surfaces a failure instead of throwing', () async {
        controller.failNextInitializeWith = Exception(
          'SocketException: Failed host lookup',
        );
        await expectLater(cubit.start(), completes);
        expect(cubit.state.error, PlaybackFailure.network);
        expect(cubit.state.loading, isFalse);
      });

      test('retry() clears the error and starts again', () async {
        controller.failNextInitializeWith = Exception('HTTP 404 not found');
        await cubit.start();
        expect(cubit.state.error, PlaybackFailure.unavailable);

        await cubit.retry();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.error, isNull);
        expect(cubit.state.isPlaying, isTrue);
        expect(controller.initializeCount, 2);
      });

      test('a frozen picture reopens by itself, no Retry needed', () async {
        await cubit.start();
        await Future<void>.delayed(Duration.zero);

        controller.stuck = true;
        controller.emitStatusForTesting();
        controller.stuck = false;
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.error, isNull);
        expect(controller.initializeCount, 2);
      });

      test('frozen again right after the reopen shows Retry', () async {
        await cubit.start();
        await Future<void>.delayed(Duration.zero);

        controller.stuck = true;
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(controller.initializeCount, 2);
        controller.emitStatusForTesting();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.error, PlaybackFailure.stuck);
        expect(cubit.state.loading, isFalse);

        controller.stuck = false;
        await cubit.retry();
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.error, isNull);
        expect(controller.initializeCount, 3);
      });

      test('retry() without an error is a no-op', () async {
        await cubit.start();
        expect(controller.initializeCount, 1);
        await cubit.retry();
        expect(controller.initializeCount, 1);
      });

      test('classifyStartFailure maps provider responses', () {
        expect(
          PlayerCubit.classifyStartFailure(Exception('HTTP 403 Forbidden')),
          PlaybackFailure.refused,
        );
        expect(
          PlayerCubit.classifyStartFailure(Exception('401 Unauthorized')),
          PlaybackFailure.refused,
        );
        expect(
          PlayerCubit.classifyStartFailure(Exception('404 Not Found')),
          PlaybackFailure.unavailable,
        );
        expect(
          PlayerCubit.classifyStartFailure(Exception('Connection timed out')),
          PlaybackFailure.timeout,
        );
        expect(
          PlayerCubit.classifyStartFailure(Exception('SocketException')),
          PlaybackFailure.network,
        );
        expect(
          PlayerCubit.classifyStartFailure(Exception('weird backend text')),
          PlaybackFailure.unknown,
        );
      });
    });
  });

  group('stream relay', () {
    Future<String?> openedUrl(
      MediaKind kind,
      Future<String> Function(String) wrap, {
      List<String>? released,
    }) async {
      final controller = FakePlayerController();
      final cubit = PlayerCubit(
        controller,
        FakePlaybackRepository(),
        itemKey: 'x:1',
        url: 'http://provider/1.mkv',
        title: 'T',
        kind: kind,
        playlistId: 'p1',
        wrapUrl: wrap,
        releaseUrl: (u) async => released?.add(u),
      );
      await cubit.start();
      await cubit.close();
      return controller.openedUrl;
    }

    Future<String> relay(String url) async => 'http://127.0.0.1:1/v/a';

    test('movies and episodes play through the relay', () async {
      expect(await openedUrl(MediaKind.movie, relay), 'http://127.0.0.1:1/v/a');
      expect(
        await openedUrl(MediaKind.episode, relay),
        'http://127.0.0.1:1/v/a',
      );
    });

    test('closing the player releases its relay', () async {
      final released = <String>[];
      await openedUrl(MediaKind.episode, relay, released: released);
      expect(released, ['http://127.0.0.1:1/v/a']);
    });

    test('live channels play the provider URL', () async {
      expect(
        await openedUrl(MediaKind.channel, relay),
        'http://provider/1.mkv',
      );
    });

    test(
      'a relay that fails to start falls back to the provider URL',
      () async {
        expect(
          await openedUrl(
            MediaKind.movie,
            (_) async => throw const SocketException('bind'),
          ),
          'http://provider/1.mkv',
        );
      },
    );
  });
}
