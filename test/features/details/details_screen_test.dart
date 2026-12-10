import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/di/injection.dart';
import 'package:iptv_player/core/theme/app_palette.dart';
import 'package:iptv_player/core/theme/app_theme.dart';
import 'package:iptv_player/core/widgets/focusable_button.dart';
import 'package:iptv_player/data/models/models.dart';
import 'package:iptv_player/data/repositories/repositories.dart';
import 'package:iptv_player/features/details/details_screen.dart';
import 'package:iptv_player/l10n/generated/app_localizations.dart';

import '../../support/fake_hydrated_storage.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: buildTheme(
      palette: AppPalette.standard,
      hyperlegible: false,
      rtl: false,
    ),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  setUp(() async {
    installFakeHydratedStorage();
    await configureDependencies();
  });

  tearDown(() async {
    await sl.reset();
  });

  // -------------------------------------------------------------------------
  // Movie
  // -------------------------------------------------------------------------

  testWidgets('DetailsScreen.movie renders title and Play button', (
    tester,
  ) async {
    const movie = VodItem(
      id: 'm1',
      playlistId: 'p1',
      title: 'Dune',
      streamUrl: 'http://x',
    );

    await tester.pumpWidget(
      _wrap(DetailsScreen.movie(movie, onBack: () {}, onPlay: (_) {})),
    );

    await tester.pumpAndSettle();

    // Title is present
    expect(find.text('Dune'), findsAtLeast(1));

    // Play button text is present
    expect(find.text('Play'), findsAtLeast(1));
  });

  testWidgets('DetailsScreen.movie calls onPlay when Play button tapped', (
    tester,
  ) async {
    VodItem? played;
    const movie = VodItem(
      id: 'm2',
      playlistId: 'p1',
      title: 'Arrival',
      streamUrl: 'http://x',
    );

    await tester.pumpWidget(
      _wrap(
        DetailsScreen.movie(movie, onBack: () {}, onPlay: (v) => played = v),
      ),
    );

    await tester.pumpAndSettle();

    // Tap the first 'Play' text label
    await tester.tap(find.text('Play').first);
    await tester.pumpAndSettle();

    expect(played, equals(movie));
  });

  // -------------------------------------------------------------------------
  // Series
  // -------------------------------------------------------------------------

  testWidgets(
    'DetailsScreen.series renders title and episode list after settle',
    (tester) async {
      const series = Series(id: 's1', playlistId: 'p1', title: 'Deep Field');

      await tester.pumpWidget(
        _wrap(
          DetailsScreen.series(series, onBack: () {}, onPlayEpisode: (_, _) {}),
        ),
      );

      // Allow cubit loadSeries to complete
      await tester.pumpAndSettle();

      // Series title is visible
      expect(find.text('Deep Field'), findsAtLeast(1));

      // Two seeded episodes should appear (offstage acceptable)
      expect(find.text('Pilot', skipOffstage: false), findsOneWidget);
      expect(find.text('Contact', skipOffstage: false), findsOneWidget);
    },
  );

  testWidgets('DetailsScreen.series calls onPlayEpisode when episode tapped', (
    tester,
  ) async {
    Episode? played;
    const series = Series(id: 's1', playlistId: 'p1', title: 'Deep Field');

    await tester.pumpWidget(
      _wrap(
        DetailsScreen.series(
          series,
          onBack: () {},
          onPlayEpisode: (episodes, index) => played = episodes[index],
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Ensure the 'Pilot' text widget is scrolled into view
    await tester.ensureVisible(find.text('Pilot'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pilot'));
    await tester.pumpAndSettle();

    expect(played, isNotNull);
    expect(played!.title, 'Pilot');
  });

  testWidgets(
    'DetailsScreen.series shows a Play button when episodes are loaded',
    (tester) async {
      const series = Series(id: 's1', playlistId: 'p1', title: 'Deep Field');

      await tester.pumpWidget(
        _wrap(
          DetailsScreen.series(series, onBack: () {}, onPlayEpisode: (_, _) {}),
        ),
      );

      await tester.pumpAndSettle();

      // After episodes are loaded the series detail must have a Play button,
      // and it names the episode it will start (nothing watched -> S1E1).
      expect(find.text('Play S1E1'), findsAtLeast(1));
    },
  );

  testWidgets(
    'DetailsScreen.series Play button calls onPlayEpisode with first episode',
    (tester) async {
      Episode? played;
      const series = Series(id: 's1', playlistId: 'p1', title: 'Deep Field');

      await tester.pumpWidget(
        _wrap(
          DetailsScreen.series(
            series,
            onBack: () {},
            onPlayEpisode: (episodes, index) => played = episodes[index],
          ),
        ),
      );

      await tester.pumpAndSettle();

      // The Play button (localized label) should be visible.
      final playFinder = find.text('Play S1E1');
      expect(playFinder, findsAtLeast(1));

      // Tap the first occurrence of Play (the primary series Play button).
      await tester.tap(playFinder.first);
      await tester.pumpAndSettle();

      // Should call back with the first episode (Pilot).
      expect(played, isNotNull);
      expect(played!.title, 'Pilot');
    },
  );

  testWidgets('episode rows show a progress bar when partially watched and a '
      'checkmark when watched', (tester) async {
    const series = Series(id: 's1', playlistId: 'p1', title: 'Deep Field');

    final playback = sl<PlaybackRepository>();
    // Pilot (s1-1-e1): a third in — expect a progress bar.
    await playback.saveProgress(
      WatchProgress(
        itemKey: 'episode:s1-1-e1',
        playlistId: 'p1',
        kind: MediaKind.episode,
        positionSec: 900,
        durationSec: 2700,
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    // Contact (s1-1-e2): ~98% — expect a watched checkmark, no bar.
    await playback.saveProgress(
      WatchProgress(
        itemKey: 'episode:s1-1-e2',
        playlistId: 'p1',
        kind: MediaKind.episode,
        positionSec: 2650,
        durationSec: 2700,
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );

    await tester.pumpWidget(
      _wrap(
        DetailsScreen.series(series, onBack: () {}, onPlayEpisode: (_, _) {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(
        const Key('episode-progress-episode:s1-1-e1'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const Key('episode-watched-episode:s1-1-e2'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    // The watched row has no bar; the partial row has no checkmark.
    expect(
      find.byKey(
        const Key('episode-progress-episode:s1-1-e2'),
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        const Key('episode-watched-episode:s1-1-e1'),
        skipOffstage: false,
      ),
      findsNothing,
    );
    // At TV distance the state is spelled out: time left on the partial
    // row, a "Watched" label on the finished one.
    expect(find.text('30m left', skipOffstage: false), findsOneWidget);
    expect(find.text('Watched', skipOffstage: false), findsOneWidget);
  });

  testWidgets('DetailsScreen.movie Play button has autofocus: true', (
    tester,
  ) async {
    const movie = VodItem(
      id: 'm3',
      playlistId: 'p1',
      title: 'Blade Runner',
      streamUrl: 'http://x',
    );

    await tester.pumpWidget(
      _wrap(DetailsScreen.movie(movie, onBack: () {}, onPlay: (_) {})),
    );
    await tester.pumpAndSettle();

    // The Play FocusableButton should have autofocus: true.
    // There may be multiple FocusableButtons (back, play, my-list).
    // The play button is identifiable by its semantic label 'Play'.
    final playButtons = find.byWidgetPredicate(
      (w) => w is FocusableButton && w.semanticLabel == 'Play',
    );
    expect(playButtons, findsOneWidget);
    expect(tester.widget<FocusableButton>(playButtons).autofocus, isTrue);
  });

  testWidgets('movie Play says Resume with the time left once started', (
    tester,
  ) async {
    const movie = VodItem(
      id: 'm1',
      playlistId: 'p1',
      title: 'Dune',
      streamUrl: 'http://x',
    );
    await sl<PlaybackRepository>().saveProgress(
      WatchProgress(
        itemKey: 'movie:m1',
        playlistId: 'p1',
        kind: MediaKind.movie,
        positionSec: 1200,
        durationSec: 3480,
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );

    await tester.pumpWidget(
      _wrap(DetailsScreen.movie(movie, onBack: () {}, onPlay: (_) {})),
    );
    await tester.pumpAndSettle();

    expect(find.text('Resume · 38m left'), findsOneWidget);
    expect(find.text('Play'), findsNothing);
  });

  testWidgets('Left and Right at the ends of the season row stay on it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const series = Series(
      id: 'p1:series:s4',
      playlistId: 'p1',
      title: 'Two Seasons',
    );
    await tester.pumpWidget(
      _wrap(
        DetailsScreen.series(series, onBack: () {}, onPlayEpisode: (_, _) {}),
      ),
    );
    await tester.pumpAndSettle();

    String? focusedLabel() {
      String? label;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        final w = e.widget;
        if (w is Semantics && w.properties.label != null) {
          label = w.properties.label;
          return false;
        }
        return true;
      });
      return label;
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('S2'));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('S2'))).requestFocus();
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'Season 2');

    await press(LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), 'Season 2', reason: 'not down to episode 1');

    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(), 'Season 1');
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(), 'Season 1', reason: 'not out to Back');
  });

  testWidgets('Up and Down into the season row land on the selected season', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const series = Series(
      id: 'p1:series:s4',
      playlistId: 'p1',
      title: 'Two Seasons',
    );
    await tester.pumpWidget(
      _wrap(
        DetailsScreen.series(series, onBack: () {}, onPlayEpisode: (_, _) {}),
      ),
    );
    await tester.pumpAndSettle();

    String? focusedLabel() {
      String? label;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        final w = e.widget;
        if (w is Semantics && w.properties.label != null) {
          label = w.properties.label;
          return false;
        }
        return true;
      });
      return label;
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    // Play is autofocused; Season 1 is selected.
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(), 'Season 1', reason: 'not the nearest chip');

    await press(LogicalKeyboardKey.arrowDown);
    final episode = focusedLabel();
    expect(episode, startsWith('Play episode 1'));

    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(), episode, reason: 'not out to Back');
    await press(LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), episode);

    await press(LogicalKeyboardKey.arrowUp);
    expect(focusedLabel(), 'Season 1');
  });
}
