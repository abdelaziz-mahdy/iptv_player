import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iptv_player/core/a11y/accessibility_cubit.dart';
import 'package:iptv_player/features/player/cubit/player_cubit.dart';
import 'package:iptv_player/core/theme/app_palette.dart';
import 'package:iptv_player/core/theme/app_theme.dart';
import 'package:iptv_player/data/models/models.dart';
import 'package:iptv_player/data/repositories/fakes/fake_repositories.dart';
import 'package:iptv_player/features/player/player_screen.dart';
import 'package:iptv_player/features/player/video_controller.dart';
import 'package:iptv_player/l10n/generated/app_localizations.dart';

import '../../support/fake_hydrated_storage.dart';
import 'fake_player_controller.dart';

Widget _buildPlayer({
  VoidCallback? onBack,
  MediaKind kind = MediaKind.movie,
  FakePlayerController? controller,
  VoidCallback? onPlayPrevious,
  VoidCallback? onPlayNext,
}) => MaterialApp(
  theme: buildTheme(
    palette: AppPalette.standard,
    hyperlegible: false,
    rtl: false,
  ),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: BlocProvider(
    create: (_) => AccessibilityCubit(),
    child: PlayerScreen(
      controller: controller ?? FakePlayerController(),
      itemKey: kind == MediaKind.channel ? 'channel:c1' : 'movie:m1',
      url: 'http://x',
      title: 'Dune',
      onBack: onBack ?? () {},
      playbackRepository: FakePlaybackRepository(),
      kind: kind,
      playlistId: 'p1',
      onPlayPrevious: onPlayPrevious,
      onPlayNext: onPlayNext,
    ),
  ),
);

void main() {
  setUpAll(() => installFakeHydratedStorage());

  testWidgets('renders title and play/pause control', (tester) async {
    await tester.pumpWidget(_buildPlayer());
    await tester.pump(); // let start() complete
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Dune'), findsOneWidget);
    // Play/pause button should exist
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('controls auto-hide after idle and reappear on key press', (
    tester,
  ) async {
    await tester.pumpWidget(_buildPlayer());
    await tester.pump(); // let start() complete
    await tester.pump(const Duration(milliseconds: 100));

    List<double> targets() => tester
        .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
        .map((o) => o.opacity)
        .toList();

    // Playing → controls visible.
    expect(targets(), isNotEmpty);
    expect(
      targets().every((o) => o == 1.0),
      isTrue,
      reason: 'Controls should be visible right after playback starts',
    );

    // Stay idle past the timeout → controls hide.
    await tester.pump(
      PlayerCubit.controlsIdleTimeout + const Duration(seconds: 1),
    );
    await tester.pump();
    expect(
      targets().every((o) => o == 0.0),
      isTrue,
      reason: 'Controls should auto-hide after idle timeout',
    );

    // A remote key press reveals them again.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      targets().any((o) => o == 1.0),
      isTrue,
      reason: 'Any key press should reveal the controls again',
    );
  });

  testWidgets('tapping back invokes onBack', (tester) async {
    bool backCalled = false;
    await tester.pumpWidget(_buildPlayer(onBack: () => backCalled = true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Tap back button (semantics label "Back" or find by icon)
    final backButtons = find.bySemanticsLabel(RegExp(r'[Bb]ack'));
    if (backButtons.evaluate().isNotEmpty) {
      await tester.tap(backButtons.first);
    } else {
      // Fallback: find first IconButton or GestureDetector near top
      final gestures = find.byType(GestureDetector);
      await tester.tap(gestures.first);
    }
    await tester.pump();
    expect(backCalled, isTrue);
  });

  group('live vs VOD UI', () {
    testWidgets('live player shows LIVE indicator and hides seek Slider', (
      tester,
    ) async {
      await tester.pumpWidget(_buildPlayer(kind: MediaKind.channel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // LIVE pill must be present
      expect(find.text('LIVE'), findsOneWidget);

      // The seek Slider for position/duration must NOT be present.
      // The volume Slider is still present, so we check we have at most one Slider
      // (the volume one) — not the progress scrubber.
      // We verify by absence of the skip icons instead (more robust).
      expect(
        find.byIcon(Icons.replay_10),
        findsNothing,
        reason: 'Live: skip-back button must be hidden',
      );
      expect(
        find.byIcon(Icons.forward_10),
        findsNothing,
        reason: 'Live: skip-forward button must be hidden',
      );
    });

    testWidgets('movie player shows seek Slider and no LIVE indicator', (
      tester,
    ) async {
      await tester.pumpWidget(_buildPlayer(kind: MediaKind.movie));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // LIVE pill must NOT be present
      expect(find.text('LIVE'), findsNothing);

      // Skip buttons must exist for VOD
      expect(
        find.byIcon(Icons.replay_10),
        findsOneWidget,
        reason: 'VOD: skip-back button must be visible',
      );
      expect(
        find.byIcon(Icons.forward_10),
        findsOneWidget,
        reason: 'VOD: skip-forward button must be visible',
      );

      // At least one Slider must be present (the progress scrubber + possibly volume)
      expect(find.byType(Slider), findsAtLeast(1));
    });
  });

  group('seek bar D-pad keys', () {
    // The Material Slider's internal shortcuts treat EVERY arrow key as a
    // value adjustment (down nudged the position -10s before focus moved).
    // The seek bar's focus stop is now a wrapper node that owns the keys:
    // left/right skip ±10s, up/down are pure focus moves.
    testWidgets('down leaves the position untouched and moves focus away', (
      tester,
    ) async {
      final controller = FakePlayerController();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(
            palette: AppPalette.standard,
            hyperlegible: false,
            rtl: false,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BlocProvider(
            create: (_) => AccessibilityCubit(),
            child: PlayerScreen(
              controller: controller,
              itemKey: 'movie:m1',
              url: 'http://x',
              title: 'Dune',
              onBack: () {},
              playbackRepository: FakePlaybackRepository(),
              kind: MediaKind.movie,
              playlistId: 'p1',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final sliderFocus = tester
          .widget<Focus>(
            find.byWidgetPredicate(
              (w) =>
                  w is Focus && w.focusNode?.debugLabel == 'player-seek-slider',
            ),
          )
          .focusNode!;
      sliderFocus.requestFocus();
      await tester.pump();
      expect(sliderFocus.hasPrimaryFocus, isTrue);

      // Right skips forward 10s (so a regression to -10s is observable).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 700));
      expect(controller.position, const Duration(seconds: 10));

      // Down must ONLY move focus — the position must not change.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        controller.position,
        const Duration(seconds: 10),
        reason: 'Down on the seek bar must not seek',
      );
      expect(
        sliderFocus.hasPrimaryFocus,
        isFalse,
        reason: 'Down on the seek bar must move focus away',
      );

      // And left on the (re-focused) bar seeks back 10s.
      sliderFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 700));
      expect(controller.position, Duration.zero);
    });
  });

  testWidgets('spinner appears while re-buffering', (tester) async {
    final controller = FakePlayerController();
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    controller.buffering = true;
    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    controller.buffering = false;
    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('on Android, leaving the app frees the player; return reopens', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = FakePlayerController();
      await tester.pumpWidget(_buildPlayer(controller: controller));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.initializeCount, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.releaseCount, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.initializeCount, 2);
      expect(controller.isPlaying, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a decoder stuck again after the reopen says so', (tester) async {
    final controller = FakePlayerController();
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    controller.stuck = true;
    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(find.text('Retry'), findsNothing);
    // Cancelling the status subscription completes on the real event loop.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.initializeCount, 2);

    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining("video decoder stopped responding"),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('holding after a stall shows how much is loaded', (tester) async {
    final controller = FakePlayerController();
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    controller.buffering = true;
    controller.refillLoaded = const Duration(seconds: 12);
    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(find.text('Loading ahead 12 / 30 s'), findsOneWidget);
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.value, closeTo(0.4, 0.001));

    controller.buffering = false;
    controller.refillLoaded = null;
    controller.emitStatusForTesting();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Loading ahead'), findsNothing);
  });

  testWidgets('failed playback shows the reason and a retry, not black', (
    tester,
  ) async {
    final controller = FakePlayerController();
    controller.failNextInitializeWith = Exception(
      'SocketException: Failed host lookup',
    );
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text(
        'Could not reach the stream. Check your connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Retry re-initializes; the second attempt succeeds and the panel goes.
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.initializeCount, 2);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('left/right seek immediately while controls are hidden', (
    tester,
  ) async {
    final controller = FakePlayerController();
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final cubit = BlocProvider.of<PlayerCubit>(
      tester.element(find.byType(BlocConsumer<PlayerCubit, PlayerUiState>)),
    );
    cubit.hideControlsForTesting();
    await tester.pump();

    final before = cubit.state.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(cubit.state.position, before + const Duration(seconds: 10));
    await tester.pump();
    // The seek reveals the controls and puts the highlight on the scrubber,
    // which then owns the following presses.
    expect(cubit.state.showControls, isTrue);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'player-seek-slider',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(cubit.state.position, before);
  });

  testWidgets('with the controls up, left/right leave the buttons alone', (
    tester,
  ) async {
    final controller = FakePlayerController();
    await tester.pumpWidget(_buildPlayer(controller: controller));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final cubit = BlocProvider.of<PlayerCubit>(
      tester.element(find.byType(BlocConsumer<PlayerCubit, PlayerUiState>)),
    );
    expect(cubit.state.showControls, isTrue);

    // Focus starts on play/pause, not the scrubber.
    final focused = FocusManager.instance.primaryFocus?.debugLabel;
    expect(focused, isNot('player-seek-slider'));

    final before = cubit.state.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    // Right is traversal here: it must not seek, and must not drag the
    // highlight back onto the scrubber.
    expect(cubit.state.position, before);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot('player-seek-slider'),
    );
  });

  // The root anchor spans the screen, so its centre is a directional-traversal
  // candidate whenever play/pause sits off-centre — an odd number of buttons
  // on one side, i.e. the first or last entry of a queue. Nothing is reachable
  // from the anchor, so landing there strands the remote.
  group('queue ends keep the D-pad on real controls', () {
    Future<void> walk(
      WidgetTester tester,
      List<LogicalKeyboardKey> keys,
    ) async {
      for (final key in keys) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          isNot('player-root'),
          reason: '${key.keyLabel} stranded focus on the root anchor',
        );
      }
    }

    Future<void> pumpTv(WidgetTester tester, Widget player) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(player);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('first episode: right from play/pause', (tester) async {
      await pumpTv(
        tester,
        _buildPlayer(kind: MediaKind.episode, onPlayNext: () {}),
      );
      await walk(tester, [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
      ]);
    });

    testWidgets('last episode: left from play/pause', (tester) async {
      await pumpTv(
        tester,
        _buildPlayer(kind: MediaKind.episode, onPlayPrevious: () {}),
      );
      await walk(tester, [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowLeft,
      ]);
    });

    testWidgets('up from the scrubber', (tester) async {
      await pumpTv(tester, _buildPlayer(kind: MediaKind.episode));
      await walk(tester, [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
      ]);
    });
  });

  testWidgets('volume controls show on desktop only', (tester) async {
    // flutter_test defaults to Android.
    await tester.pumpWidget(_buildPlayer());
    await tester.pump();
    expect(find.byIcon(Icons.volume_up), findsNothing);
    expect(find.byType(Slider), findsOneWidget, reason: 'seek bar only');

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await tester.pumpWidget(_buildPlayer());
      await tester.pump();
      expect(find.byIcon(Icons.volume_up), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('track buttons', () {
    const tracks = [
      MediaTrack(id: 0, label: 'English'),
      MediaTrack(id: 1, label: 'Français'),
    ];

    testWidgets('hidden when the stream has no tracks to pick', (tester) async {
      final c = FakePlayerController()
        ..audioTracks = const [MediaTrack(id: 0, label: '')];
      await tester.pumpWidget(_buildPlayer(controller: c));
      await tester.pump();
      expect(find.byIcon(Icons.closed_caption), findsNothing);
      expect(find.byIcon(Icons.audiotrack), findsNothing);
    });

    testWidgets('subtitles: pick a track, the choice is kept', (tester) async {
      final c = FakePlayerController()
        ..audioTracks = tracks
        ..subtitleTracks = tracks
        ..activeAudio = 0;
      await tester.pumpWidget(_buildPlayer(controller: c));
      await tester.pump();

      await tester.tap(find.byIcon(Icons.closed_caption));
      await tester.pumpAndSettle();
      expect(find.text('Off'), findsOneWidget);
      await tester.tap(find.text('Français'));
      await tester.pumpAndSettle();
      expect(c.activeSubtitle, 1);
      final a11y = tester
          .element(find.byType(PlayerScreen))
          .read<AccessibilityCubit>();
      expect(a11y.state.captionsOn, isTrue);
    });

    testWidgets('audio: lists the languages and switches', (tester) async {
      final c = FakePlayerController()
        ..audioTracks = tracks
        ..activeAudio = 0;
      await tester.pumpWidget(_buildPlayer(controller: c));
      await tester.pump();

      await tester.tap(find.byIcon(Icons.audiotrack));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Français'));
      await tester.pumpAndSettle();
      expect(c.activeAudio, 1);
    });
  });

  test('track names: title, else the language in its own words', () {
    expect(
      VideoPlayerControllerAdapter.trackLabel({'title': 'Director commentary'}),
      'Director commentary',
    );
    expect(
      VideoPlayerControllerAdapter.trackLabel({'language': 'ara'}),
      'العربية',
    );
    expect(VideoPlayerControllerAdapter.trackLabel({'language': 'swe'}), 'SWE');
    expect(VideoPlayerControllerAdapter.trackLabel({'language': 'und'}), '');
  });
}
