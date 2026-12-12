import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';

part 'database.g.dart';

/// The app's local SQLite store (drift). Holds imported playlist content plus
/// favorites and watch progress. Pass an in-memory [executor] in tests.
@DriftDatabase(
  tables: [
    Playlists,
    Channels,
    VodItems,
    SeriesItems,
    Seasons,
    Episodes,
    EpgProgrammes,
    WatchProgressRows,
    Favorites,
    XtreamCredentials,
    Categories,
    CategoryUsageRows,
    RecentlyViewedRows,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'noor'));

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(xtreamCredentials);
      }
      if (from < 3) {
        await m.createTable(categories);
      }
      if (from < 4) {
        await m.createTable(recentlyViewedRows);
      }
      if (from < 5) {
        await m.addColumn(favorites, favorites.title);
      }
      if (from < 6) {
        await m.addColumn(categories, categories.position);
        await m.createTable(categoryUsageRows);
      }
    },
  );

  // --- Playlists ---
  Future<List<PlaylistRow>> getPlaylists() => select(playlists).get();
  Future<void> upsertPlaylist(PlaylistsCompanion p) =>
      into(playlists).insertOnConflictUpdate(p);

  /// Deletes a playlist with everything imported or saved for it, so a
  /// removed provider leaves no rows behind. TV-guide rows are keyed by
  /// channel, not playlist, and stay.
  Future<void> deletePlaylist(String id) => transaction(() async {
    final seriesIds = selectOnly(seriesItems)
      ..addColumns([seriesItems.id])
      ..where(seriesItems.playlistId.equals(id));
    final seasonIds = selectOnly(seasons)
      ..addColumns([seasons.id])
      ..where(seasons.seriesId.isInQuery(seriesIds));
    await (delete(
      episodes,
    )..where((t) => t.seasonId.isInQuery(seasonIds))).go();
    await (delete(seasons)..where((t) => t.seriesId.isInQuery(seriesIds))).go();
    await (delete(seriesItems)..where((t) => t.playlistId.equals(id))).go();
    await (delete(vodItems)..where((t) => t.playlistId.equals(id))).go();
    await (delete(channels)..where((t) => t.playlistId.equals(id))).go();
    await (delete(categories)..where((t) => t.playlistId.equals(id))).go();
    await (delete(
      categoryUsageRows,
    )..where((t) => t.playlistId.equals(id))).go();
    await (delete(
      recentlyViewedRows,
    )..where((t) => t.playlistId.equals(id))).go();
    await (delete(
      watchProgressRows,
    )..where((t) => t.playlistId.equals(id))).go();
    await (delete(favorites)..where((t) => t.playlistId.equals(id))).go();
    await (delete(
      xtreamCredentials,
    )..where((t) => t.playlistId.equals(id))).go();
    await (delete(playlists)..where((t) => t.id.equals(id))).go();
  });

  // --- Channels ---
  Stream<List<ChannelRow>> watchChannels(String playlistId) =>
      (select(channels)..where((t) => t.playlistId.equals(playlistId))).watch();
  Future<void> replaceChannels(
    String playlistId,
    List<ChannelsCompanion> rows,
  ) => batch((b) {
    b.deleteWhere(channels, (t) => t.playlistId.equals(playlistId));
    b.insertAll(channels, rows, mode: InsertMode.insertOrReplace);
  });

  // --- Movies ---
  Stream<List<VodRow>> watchMovies(String playlistId) =>
      (select(vodItems)..where((t) => t.playlistId.equals(playlistId))).watch();
  Future<void> replaceMovies(String playlistId, List<VodItemsCompanion> rows) =>
      batch((b) {
        b.deleteWhere(vodItems, (t) => t.playlistId.equals(playlistId));
        b.insertAll(vodItems, rows, mode: InsertMode.insertOrReplace);
      });

  // --- Series / seasons / episodes ---
  Stream<List<SeriesRow>> watchSeries(String playlistId) => (select(
    seriesItems,
  )..where((t) => t.playlistId.equals(playlistId))).watch();
  Future<void> replaceSeries(
    String playlistId,
    List<SeriesItemsCompanion> rows,
  ) => batch((b) {
    b.deleteWhere(seriesItems, (t) => t.playlistId.equals(playlistId));
    b.insertAll(seriesItems, rows, mode: InsertMode.insertOrReplace);
  });
  Future<List<SeasonRow>> getSeasons(String seriesId) =>
      (select(seasons)..where((t) => t.seriesId.equals(seriesId))).get();
  Future<void> upsertSeasons(List<SeasonsCompanion> rows) => batch(
    (b) => b.insertAll(seasons, rows, mode: InsertMode.insertOrReplace),
  );
  Future<List<EpisodeRow>> getEpisodes(String seasonId) =>
      (select(episodes)..where((t) => t.seasonId.equals(seasonId))).get();
  Future<SeasonRow?> getSeason(String id) =>
      (select(seasons)..where((t) => t.id.equals(id))).getSingleOrNull();
  Future<List<EpisodeRow>> getEpisodesByIds(List<String> ids) =>
      (select(episodes)..where((t) => t.id.isIn(ids))).get();

  /// Replaces the cached episodes of [seasonId]; a merge kept episodes the
  /// provider had since removed.
  Future<void> replaceEpisodes(String seasonId, List<EpisodesCompanion> rows) =>
      batch((b) {
        b.deleteWhere(episodes, (t) => t.seasonId.equals(seasonId));
        b.insertAll(episodes, rows, mode: InsertMode.insertOrReplace);
      });

  // --- EPG ---
  Future<List<EpgRow>> getEpg(String channelId, DateTime from, DateTime to) =>
      (select(epgProgrammes)
            ..where(
              (t) =>
                  t.channelId.equals(channelId) &
                  t.stopUtc.isBiggerThanValue(from) &
                  t.startUtc.isSmallerThanValue(to),
            )
            ..orderBy([(t) => OrderingTerm(expression: t.startUtc)]))
          .get();
  Future<void> upsertEpg(List<EpgProgrammesCompanion> rows) => batch(
    (b) => b.insertAll(epgProgrammes, rows, mode: InsertMode.insertOrReplace),
  );

  // --- Favorites ---
  Stream<List<FavoriteRow>> watchFavorites(String playlistId) => (select(
    favorites,
  )..where((t) => t.playlistId.equals(playlistId))).watch();
  Future<bool> isFavorite(String itemKey) async =>
      await (select(
        favorites,
      )..where((t) => t.itemKey.equals(itemKey))).getSingleOrNull() !=
      null;
  Future<void> addFavorite(FavoritesCompanion f) =>
      into(favorites).insertOnConflictUpdate(f);
  Future<void> removeFavorite(String itemKey) =>
      (delete(favorites)..where((t) => t.itemKey.equals(itemKey))).go();
  Future<FavoriteRow?> getFavorite(String itemKey) => (select(
    favorites,
  )..where((t) => t.itemKey.equals(itemKey))).getSingleOrNull();

  // --- Watch progress ---
  Future<WatchProgressRow?> getProgress(String itemKey) => (select(
    watchProgressRows,
  )..where((t) => t.itemKey.equals(itemKey))).getSingleOrNull();
  Future<void> saveProgress(WatchProgressRowsCompanion p) =>
      into(watchProgressRows).insertOnConflictUpdate(p);
  Future<void> deleteProgress(String itemKey) =>
      (delete(watchProgressRows)..where((t) => t.itemKey.equals(itemKey))).go();
  Stream<List<WatchProgressRow>> watchAllProgress(String playlistId) => (select(
    watchProgressRows,
  )..where((t) => t.playlistId.equals(playlistId))).watch();
  Stream<List<WatchProgressRow>> watchContinue(String playlistId) =>
      (select(watchProgressRows)
            ..where(
              (t) =>
                  t.playlistId.equals(playlistId) &
                  t.kind.equals('channel').not(),
            )
            ..orderBy([
              (t) => OrderingTerm(
                expression: t.updatedAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(20))
          .watch();

  // --- Categories ---
  Future<void> replaceCategories(
    String playlistId,
    String type,
    List<CategoriesCompanion> rows,
  ) => batch((b) {
    b.deleteWhere(
      categories,
      (t) => t.playlistId.equals(playlistId) & t.type.equals(type),
    );
    b.insertAll(categories, rows, mode: InsertMode.insertOrReplace);
  });

  /// Provider order. Rows imported before the `position` column exists all
  /// carry 0, so the name is the tie-break until the next sync backfills them.
  Future<List<CategoryRow>> getCategories(String playlistId, String type) =>
      (select(categories)
            ..where(
              (t) => t.playlistId.equals(playlistId) & t.type.equals(type),
            )
            ..orderBy([
              (t) => OrderingTerm(expression: t.position),
              (t) => OrderingTerm(expression: t.name),
            ]))
          .get();

  // --- Category usage (recency) ---
  Future<void> recordCategoryUse(CategoryUsageRowsCompanion r) =>
      into(categoryUsageRows).insertOnConflictUpdate(r);
  Stream<List<CategoryUsageRow>> watchCategoryUse(
    String playlistId,
    String type,
  ) =>
      (select(categoryUsageRows)
            ..where(
              (t) => t.playlistId.equals(playlistId) & t.type.equals(type),
            )
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.usedAt, mode: OrderingMode.desc),
            ]))
          .watch();

  // --- Recently viewed ---
  Future<void> recordRecentlyViewed(RecentlyViewedRowsCompanion r) =>
      into(recentlyViewedRows).insertOnConflictUpdate(r);

  /// [prefix] is the browsable-key prefix (`channel:` / `movie:` / `series:`).
  /// It must be filtered in SQL: one shared limit across all kinds let a movie
  /// binge push every channel out of Live's recent list.
  Stream<List<RecentlyViewedRow>> watchRecentlyViewed(
    String playlistId,
    String prefix,
    int limit,
  ) =>
      (select(recentlyViewedRows)
            ..where(
              (t) =>
                  t.playlistId.equals(playlistId) & t.itemKey.like('$prefix%'),
            )
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.viewedAt, mode: OrderingMode.desc),
            ])
            ..limit(limit))
          .watch();

  // --- Xtream credentials ---
  Future<void> upsertCredentials(XtreamCredentialsCompanion c) =>
      into(xtreamCredentials).insertOnConflictUpdate(c);
  Future<XtreamCredentialRow?> getCredentials(String playlistId) => (select(
    xtreamCredentials,
  )..where((t) => t.playlistId.equals(playlistId))).getSingleOrNull();
}
