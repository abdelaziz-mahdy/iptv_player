import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:iptv_player/core/di/injection.dart';
import 'package:iptv_player/core/theme/app_sizes.dart';
import 'package:iptv_player/core/theme/app_theme.dart';
import 'package:iptv_player/core/widgets/focusable_button.dart';
import 'package:iptv_player/core/widgets/remote_image.dart';
import 'package:iptv_player/core/widgets/status_views.dart';
import 'package:iptv_player/core/widgets/watch_labels.dart';
import 'package:iptv_player/data/models/models.dart';
import 'package:iptv_player/data/repositories/repositories.dart';
import 'package:iptv_player/l10n/generated/app_localizations.dart';

import 'cubit/details_cubit.dart';

// ---------------------------------------------------------------------------
// Entry-point widget with two named constructors
// ---------------------------------------------------------------------------

class DetailsScreen extends StatelessWidget {
  final VodItem? _movie;
  final Series? _series;
  final VoidCallback onBack;
  final void Function(VodItem)? _onPlay;
  final void Function(List<Episode> episodes, int index)? _onPlayEpisode;

  /// Show movie details.
  const DetailsScreen.movie(
    VodItem movie, {
    super.key,
    required this.onBack,
    required void Function(VodItem) this._onPlay,
  }) : _movie = movie,
       _series = null,
       _onPlayEpisode = null;

  /// Show series details with season/episode browsing. [onPlayEpisode] receives
  /// the shown season's episode list and the tapped index, so the player can
  /// offer Previous/Next within the season.
  const DetailsScreen.series(
    Series series, {
    super.key,
    required this.onBack,
    required void Function(List<Episode> episodes, int index)
    this._onPlayEpisode,
  }) : _movie = null,
       _series = series,
       _onPlay = null;

  @override
  Widget build(BuildContext context) {
    final series = _series;
    if (series != null) {
      final onPlayEpisode = _onPlayEpisode!;
      return BlocProvider<DetailsCubit>(
        create: (_) =>
            DetailsCubit(sl<ContentRepository>(), sl<PlaybackRepository>())
              ..loadSeries(series),
        child: _SeriesDetailBody(
          series: series,
          onBack: onBack,
          onPlayEpisode: onPlayEpisode,
        ),
      );
    }
    final movie = _movie!;
    return BlocProvider<DetailsCubit>(
      create: (_) =>
          DetailsCubit(sl<ContentRepository>(), sl<PlaybackRepository>())
            ..loadMovie(movie),
      child: _MovieDetailBody(movie: movie, onBack: onBack, onPlay: _onPlay!),
    );
  }
}

// ---------------------------------------------------------------------------
// Responsive detail scaffold: full-bleed blurred backdrop, poster on the left
// (wide) or on top (narrow), content/sections in the remaining space.
// ---------------------------------------------------------------------------

/// Width at/above which the two-column (poster-left) layout is used.
const double _wideBreakpoint = 840;

class _DetailScaffold extends StatelessWidget {
  final String? posterUrl;
  final String title;
  final VoidCallback onBack;

  /// Header block: title, meta chips, action buttons, synopsis.
  final Widget header;

  /// Optional extra sections shown after the header (e.g. seasons + episodes).
  final List<Widget> sections;

  const _DetailScaffold({
    required this.posterUrl,
    required this.title,
    required this.onBack,
    required this.header,
    this.sections = const [],
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final p = context.palette;

    return Scaffold(
      backgroundColor: p.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Ambient blurred backdrop fills the whole screen.
          _AmbientBackdrop(posterUrl: posterUrl, title: title),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= _wideBreakpoint;
                if (wide) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Left: poster column
                        SizedBox(
                          width: 280,
                          child: _Poster(posterUrl: posterUrl, title: title),
                        ),
                        const SizedBox(width: 28),
                        // Right: scrollable content
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                header,
                                ...sections,
                                const SizedBox(height: 24),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                // Narrow (phone): poster on top, content below.
                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 220),
                            child: _Poster(posterUrl: posterUrl, title: title),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            header,
                            ...sections,
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          // Back button
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 8,
            child: FocusableButton(
              semanticLabel: l10n.back,
              onPressed: onBack,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: p.surface.withAlpha(200),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.arrow_back, color: p.fg, size: IconSize.sm),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen blurred poster used as an ambient background, with a scrim so
/// foreground content stays readable.
class _AmbientBackdrop extends StatelessWidget {
  final String? posterUrl;
  final String title;
  const _AmbientBackdrop({required this.posterUrl, required this.title});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (posterUrl == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.surface, p.bg],
          ),
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
          child: RemoteImage(
            url: posterUrl!,
            memWidth: 400,
            fallback: ColoredBox(color: p.surface),
          ),
        ),
        // Darken + fade toward the bottom so text is legible.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                p.bg.withValues(alpha: 0.70),
                p.bg.withValues(alpha: 0.92),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Sharp, contained portrait poster with rounded corners.
class _Poster extends StatelessWidget {
  final String? posterUrl;
  final String title;
  const _Poster({required this.posterUrl, required this.title});

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: posterUrl == null
            ? _GradientPlaceholder(title: title)
            : RemoteImage(
                url: posterUrl!,
                memWidth: 600,
                fallback: _GradientPlaceholder(title: title),
              ),
      ),
    );
  }
}

class _GradientPlaceholder extends StatelessWidget {
  final String title;
  const _GradientPlaceholder({required this.title});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [context.palette.surface, context.palette.surface2],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: context.palette.dim),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Meta chips (CC / AD / year / rating)
// ---------------------------------------------------------------------------

class _MetaChip extends StatelessWidget {
  final String label;
  const _MetaChip(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: context.palette.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: context.palette.dim),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// My-List (favorite) button — stateful, reads/writes via ContentRepository
// ---------------------------------------------------------------------------

class _FavoriteButton extends StatefulWidget {
  final String itemKey;
  final String playlistId;
  final MediaKind kind;
  final String title;

  const _FavoriteButton({
    required this.itemKey,
    required this.playlistId,
    required this.kind,
    required this.title,
  });

  @override
  State<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<_FavoriteButton> {
  bool _inList = false;
  StreamSubscription<dynamic>? _favSub;

  @override
  void initState() {
    super.initState();
    _favSub = sl<ContentRepository>().favorites(widget.playlistId).listen((
      favs,
    ) {
      if (!mounted) return;
      setState(() {
        _inList = favs.any((f) => f.itemKey == widget.itemKey);
      });
    });
  }

  @override
  void dispose() {
    _favSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return FocusableButton(
      semanticLabel: _inList ? l10n.removeFromFavorites : l10n.addToFavorites,
      onPressed: () => sl<ContentRepository>().toggleFavorite(
        widget.itemKey,
        widget.playlistId,
        widget.kind,
        title: widget.title,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: _inList
              ? context.palette.accent.withAlpha(30)
              : context.palette.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _inList ? context.palette.accent : context.palette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _inList ? Icons.favorite : Icons.favorite_border,
              color: _inList ? context.palette.accent : context.palette.fg,
              size: IconSize.sm,
            ),
            const SizedBox(width: 6),
            Text(
              l10n.favorites,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: _inList ? context.palette.accent : context.palette.fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Reusable play button
// ---------------------------------------------------------------------------

class _PlayButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool autofocus;

  /// What the button will actually play, e.g. "Resume S2E5". Null for a plain
  /// "Play" (movies, or a series whose target is unknown). Naming the episode
  /// matters because the target is not always the obvious one: rewatching part
  /// of an earlier episode makes Play continue *that* one.
  final String? label;
  const _PlayButton({
    required this.onPressed,
    this.autofocus = false,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final text = label ?? l10n.play;
    return FocusableButton(
      autofocus: autofocus,
      semanticLabel: text,
      onPressed: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
        decoration: BoxDecoration(
          color: context.palette.accent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.play_arrow,
              color: context.palette.bg,
              size: IconSize.sm,
            ),
            const SizedBox(width: 6),
            Text(
              text,
              style: tt.labelLarge?.copyWith(
                color: context.palette.bg,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Title + meta + synopsis header block
// ---------------------------------------------------------------------------

class _DetailHeader extends StatelessWidget {
  final String title;
  final List<Widget> chips;
  final List<Widget> actions;
  final String synopsis;

  /// Cast / director / genre / country, rendered under the synopsis. Absent
  /// entries are skipped — providers fill these in very unevenly.
  final MediaDetail? info;

  const _DetailHeader({
    required this.title,
    required this.chips,
    required this.actions,
    required this.synopsis,
    this.info,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: tt.headlineMedium?.copyWith(
            color: context.palette.fg,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Row(children: chips),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 12, children: actions),
        const SizedBox(height: 20),
        Text(
          l10n.synopsis,
          style: tt.titleMedium?.copyWith(
            color: context.palette.fg,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          synopsis,
          style: tt.bodyMedium?.copyWith(color: context.palette.dim),
        ),
        if (info?.hasCredits ?? false) ...[
          const SizedBox(height: 16),
          _CreditsBlock(info: info!),
        ],
      ],
    );
  }
}

/// Cast / director / genre / country lines. Each row is skipped when the
/// provider did not supply that field.
class _CreditsBlock extends StatelessWidget {
  final MediaDetail info;

  const _CreditsBlock({required this.info});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final p = context.palette;

    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: RichText(
        text: TextSpan(
          style: tt.bodyMedium?.copyWith(color: p.dim),
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(color: p.fg, fontWeight: FontWeight.w600),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (info.cast?.isNotEmpty ?? false) row(l10n.cast, info.cast!),
        if (info.director?.isNotEmpty ?? false)
          row(l10n.director, info.director!),
        if (info.genre?.isNotEmpty ?? false) row(l10n.genre, info.genre!),
        if (info.country?.isNotEmpty ?? false) row(l10n.country, info.country!),
      ],
    );
  }
}

/// Chips built from provider metadata, in a fixed order: year, rating,
/// runtime, first genre. Falls back to the catalog values when the detail
/// request supplied nothing.
List<Widget> _metaChips({
  required MediaDetail info,
  String? fallbackYear,
  double? fallbackRating,
}) {
  final year = info.releaseDate?.year.toString() ?? fallbackYear;
  final rating = info.rating ?? fallbackRating;
  final runtimeMin = info.durationSec != null && info.durationSec! > 0
      ? (info.durationSec! / 60).round()
      : null;
  final firstGenre = info.genre?.split(',').first.trim();
  return [
    if (year != null && year.isNotEmpty) _MetaChip(year),
    if (rating != null && rating > 0)
      _MetaChip('${rating.toStringAsFixed(1)}★'),
    if (runtimeMin != null) _MetaChip('$runtimeMin min'),
    if (firstGenre != null && firstGenre.isNotEmpty) _MetaChip(firstGenre),
  ];
}

// ---------------------------------------------------------------------------
// Movie detail body
// ---------------------------------------------------------------------------

class _MovieDetailBody extends StatelessWidget {
  final VodItem movie;
  final VoidCallback onBack;
  final void Function(VodItem) onPlay;

  const _MovieDetailBody({
    required this.movie,
    required this.onBack,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BlocBuilder<DetailsCubit, DetailsState>(
      builder: (ctx, state) {
        final info = state.info;
        final progress = state.progressByKey['movie:${movie.id}'];
        final resume =
            progress != null && progress.isStarted && !progress.isWatched;
        final left = progress?.remainingSec;
        return _DetailScaffold(
          posterUrl: movie.posterUrl,
          title: movie.title,
          onBack: onBack,
          header: _DetailHeader(
            title: movie.title,
            chips: _metaChips(
              info: info,
              fallbackYear: movie.year,
              fallbackRating: movie.rating,
            ),
            actions: [
              _PlayButton(
                autofocus: true,
                onPressed: () => onPlay(movie),
                label: !resume
                    ? null
                    : left == null
                    ? l10n.resume
                    : l10n.resumeWithTimeLeft(timeLeftLabel(l10n, left)),
              ),
              _FavoriteButton(
                itemKey: 'movie:${movie.id}',
                playlistId: movie.playlistId,
                kind: MediaKind.movie,
                title: movie.title,
              ),
            ],
            // Plot comes from the provider's per-item info request, which the
            // cubit fires when this screen opens; providers leave it empty
            // often enough that the fallback text still earns its place.
            synopsis: state.loading && info.description == null
                ? l10n.loading
                : (info.description?.isNotEmpty ?? false)
                ? info.description!
                : l10n.noSynopsis,
            info: info,
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Series detail body
// ---------------------------------------------------------------------------

class _SeriesDetailBody extends StatelessWidget {
  final Series series;
  final VoidCallback onBack;
  final void Function(List<Episode> episodes, int index) onPlayEpisode;

  const _SeriesDetailBody({
    required this.series,
    required this.onBack,
    required this.onPlayEpisode,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;

    return BlocBuilder<DetailsCubit, DetailsState>(
      builder: (ctx, state) {
        final hasEpisodes = !state.loading && state.episodes.isNotEmpty;
        return _DetailScaffold(
          posterUrl: series.posterUrl,
          title: series.title,
          onBack: onBack,
          header: _DetailHeader(
            title: series.title,
            chips: _metaChips(
              info: state.info,
              fallbackYear: series.year,
              fallbackRating: series.rating,
            ),
            actions: [
              if (hasEpisodes)
                Builder(
                  builder: (btnCtx) {
                    // Resume-aware: the unfinished episode you played last, or
                    // the one after the last finished episode — not just S01E01.
                    // The label names it, so the choice is visible before you
                    // commit to it.
                    final t = btnCtx.watch<DetailsCubit>().state.seasons.isEmpty
                        ? null
                        : btnCtx.read<DetailsCubit>().playTarget();
                    return _PlayButton(
                      autofocus: true,
                      label: t == null
                          ? null
                          : t.isRestart
                          ? l10n.watchAgain
                          : t.isResume
                          ? l10n.resumeSeasonEpisode(
                              t.seasonNumber,
                              t.episodeNumber,
                            )
                          : l10n.playSeasonEpisode(
                              t.seasonNumber,
                              t.episodeNumber,
                            ),
                      onPressed: () {
                        final target = btnCtx.read<DetailsCubit>().playTarget();
                        if (target != null) {
                          onPlayEpisode(target.episodes, target.episodeIndex);
                        }
                      },
                    );
                  },
                ),
              _FavoriteButton(
                itemKey: 'episode:${series.id}',
                playlistId: series.playlistId,
                kind: MediaKind.episode,
                title: series.title,
              ),
            ],
            synopsis: (state.info.description?.isNotEmpty ?? false)
                ? state.info.description!
                : l10n.noSynopsis,
            info: state.info,
          ),
          sections: [
            const SizedBox(height: 20),
            if (state.loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: LoadingState(),
              )
            else if (state.seasons.isEmpty)
              Text(
                l10n.noEpisodes,
                style: tt.bodyMedium?.copyWith(color: context.palette.dim),
              )
            else ...[
              Text(
                l10n.episodes,
                style: tt.titleMedium?.copyWith(
                  color: context.palette.fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              _SeasonChips(
                seasons: state.seasons,
                selectedIndex: state.selectedSeasonIndex,
                onSelect: (i) => ctx.read<DetailsCubit>().selectSeason(i),
              ),
              const SizedBox(height: 12),
              _EpisodeList(
                episodes: state.episodes,
                progressByKey: state.progressByKey,
                // Hand the player the whole series, not just this season, so
                // Next continues into the following season at a boundary.
                onPlayAt: (i) {
                  final cubit = ctx.read<DetailsCubit>();
                  final index = cubit.indexInSeries(state.episodes[i]);
                  if (index < 0) return;
                  onPlayEpisode(cubit.allEpisodes, index);
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Season chips
// ---------------------------------------------------------------------------

class _SeasonChips extends StatefulWidget {
  final List<Season> seasons;
  final int selectedIndex;
  final void Function(int) onSelect;

  const _SeasonChips({
    required this.seasons,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  State<_SeasonChips> createState() => _SeasonChipsState();
}

class _SeasonChipsState extends State<_SeasonChips> {
  final _nodes = <FocusNode>[];

  void _syncNodes() {
    while (_nodes.length < widget.seasons.length) {
      _nodes.add(FocusNode());
    }
    while (_nodes.length > widget.seasons.length) {
      _nodes.removeLast().dispose();
    }
  }

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  // Up or Down into the row lands on the nearest chip; send it to the
  // selected season instead. Taps don't move focus, so this is D-pad only.
  void _onRowFocus(bool hasFocus) {
    if (!hasFocus) return;
    final i = widget.selectedIndex;
    if (i < 0 || i >= _nodes.length || _nodes[i].hasFocus) return;
    _nodes[i].requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    _syncNodes();
    final seasons = widget.seasons;
    final l10n = AppLocalizations.of(context)!;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Past the row's end, directional focus picked the nearest control in
    // that direction: Right on the last season dropped to episode 1, Left on
    // the first jumped to Back. The row's ends now hold the focus.
    KeyEventResult holdEdge(int i, KeyEvent e) {
      if (e is KeyUpEvent) return KeyEventResult.ignored;
      final key = e.logicalKey;
      final towardStart = rtl
          ? LogicalKeyboardKey.arrowRight
          : LogicalKeyboardKey.arrowLeft;
      final towardEnd = rtl
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight;
      if ((key == towardStart && i == 0) ||
          (key == towardEnd && i == seasons.length - 1)) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onRowFocus,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: List.generate(seasons.length, (i) {
            final selected = i == widget.selectedIndex;
            return Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, e) => holdEdge(i, e),
                child: FocusableButton(
                  focusNode: _nodes[i],
                  semanticLabel: l10n.seasonNumber(seasons[i].number),
                  onPressed: () => widget.onSelect(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? context.palette.accent
                          : context.palette.surface2,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'S${seasons[i].number}',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected
                            ? context.palette.bg
                            : context.palette.fg,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Episode list
// ---------------------------------------------------------------------------

class _EpisodeList extends StatelessWidget {
  final List<Episode> episodes;

  /// Watch progress keyed by `episode:<id>`; drives the per-row indicator.
  final Map<String, WatchProgress> progressByKey;

  /// Called with the tapped episode's index within [episodes].
  final void Function(int index) onPlayAt;

  const _EpisodeList({
    required this.episodes,
    required this.progressByKey,
    required this.onPlayAt,
  });

  static String _fmt(int? secs) {
    if (secs == null) return '';
    final m = secs ~/ 60;
    return '${m}m';
  }

  @override
  Widget build(BuildContext context) {
    if (episodes.isEmpty) return const SizedBox.shrink();
    // Rows span the width: Left or Right would leave the list for Back.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) =>
          e is! KeyUpEvent &&
              (e.logicalKey == LogicalKeyboardKey.arrowLeft ||
                  e.logicalKey == LogicalKeyboardKey.arrowRight)
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
      child: Column(
        children: [
          for (var i = 0; i < episodes.length; i++)
            _EpisodeRow(
              episode: episodes[i],
              progress: progressByKey['episode:${episodes[i].id}'],
              onPlay: () => onPlayAt(i),
              duration: _fmt(episodes[i].durationSec),
            ),
        ],
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  final Episode episode;
  final WatchProgress? progress;
  final VoidCallback onPlay;
  final String duration;

  const _EpisodeRow({
    required this.episode,
    required this.progress,
    required this.onPlay,
    required this.duration,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final itemKey = 'episode:${episode.id}';
    final watched = progress?.isWatched ?? false;
    final fraction = progress?.fraction ?? 0.0;
    final showBar = !watched && fraction > 0;
    final remaining = progress?.remainingSec;
    final palette = context.palette;
    return FocusableButton(
      semanticLabel: l10n.playEpisode(episode.number, episode.title),
      onPressed: onPlay,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: context.palette.surface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Text(
                '${episode.number}',
                style: tt.titleMedium?.copyWith(
                  color: context.palette.dim,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    episode.title,
                    style: tt.bodyMedium?.copyWith(
                      color: watched ? palette.dim : palette.fg,
                    ),
                  ),
                  if (duration.isNotEmpty)
                    Text(
                      duration,
                      style: tt.bodySmall?.copyWith(color: context.palette.dim),
                    ),
                  // Episode synopsis, when the provider ships one. Clamped:
                  // these run long and the row is a list item, not a page.
                  if (episode.plot?.isNotEmpty ?? false)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        episode.plot!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: context.palette.dim,
                        ),
                      ),
                    ),
                  if (showBar)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                key: Key('episode-progress-$itemKey'),
                                value: fraction,
                                minHeight: 8,
                                backgroundColor: palette.surface2,
                                color: palette.accent,
                              ),
                            ),
                          ),
                          if (remaining != null) ...[
                            const SizedBox(width: 12),
                            Text(
                              timeLeftLabel(l10n, remaining),
                              style: tt.labelMedium?.copyWith(
                                color: palette.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (watched)
              _WatchedPill(
                key: Key('episode-watched-$itemKey'),
                label: l10n.watched,
              )
            else
              Icon(
                Icons.play_circle_outline,
                color: palette.dim,
                size: IconSize.md,
              ),
          ],
        ),
      ),
    );
  }
}

/// Filled "✓ Watched" label at the end of a finished episode's row: big
/// enough to read from the sofa, unlike the small check icon it replaced.
class _WatchedPill extends StatelessWidget {
  const _WatchedPill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: p.accent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, size: 18, color: p.onAccent),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: p.onAccent, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
