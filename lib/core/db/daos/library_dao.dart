import 'dart:convert';

import 'package:drift/drift.dart';

import '../../sources/source_dto.dart';
import '../../sources/source_id.dart';
import '../database.dart';

/// Библиотека пользователя: лайки и плейлисты поверх локальных строк треков.
class LibraryDao {
  LibraryDao(this._db);

  static final _genre = RegExp(r'"genre"\s*:\s*"([^"]+)"');

  /// Жанр и источники треков — для фильтра коллекции. Жанр берётся из
  /// карточки Яндекса (жанр альбома); JSON не разбираем целиком, а достаём
  /// поле регуляркой: на тысяче лайков полный разбор подтормаживал экран.
  Future<Map<String, TrackFacet>> trackFacets(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final out = <String, TrackFacet>{};
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, (i + 500).clamp(0, ids.length));
      final rows = await (_db.select(
        _db.remoteIdMappings,
      )..where((t) => t.localTrackId.isIn(chunk))).get();
      for (final row in rows) {
        final prev = out[row.localTrackId];
        final source = SourceId.fromWire(row.source);
        final genre =
            prev?.genre ??
            (row.remoteJson == null
                ? null
                : _genre.firstMatch(row.remoteJson!)?.group(1));
        out[row.localTrackId] = TrackFacet(
          genre: genre,
          sources: {...?prev?.sources, source},
        );
      }
    }
    return out;
  }

  final AppDatabase _db;

  /// state: 1 лайк, -1 дизлайк, 0 — снять отметку.
  ///
  /// [refreshTimestamp] = false держит `likedAt` первым: массовый импорт из
  /// Яндекса иначе переставляет всю коллекцию на каждый прогон.
  Future<void> setLike(
    String localTrackId,
    int state, {
    SourceId? remoteSource,
    bool refreshTimestamp = true,
    DateTime? likedAt,
  }) async {
    final synced = remoteSource != null;
    if (state == 0) {
      await (_db.delete(
        _db.likes,
      )..where((t) => t.localTrackId.equals(localTrackId))).go();
      return;
    }
    await _db
        .into(_db.likes)
        .insertOnConflictUpdate(
          LikesCompanion(
            localTrackId: Value(localTrackId),
            state: Value(state),
            likedAt: likedAt != null
                ? Value(likedAt)
                : refreshTimestamp
                ? Value(DateTime.now())
                : const Value.absent(),
            syncedToRemote: Value(synced),
            remoteSource: remoteSource == null
                ? const Value.absent()
                : Value(remoteSource.wire),
          ),
        );
  }

  /// Отметки, которые не дошли до [source] (поставлены без сети или при
  /// ошибке API): локальный id, id трека в источнике и сама отметка.
  Future<List<(String, String, int)>> unsyncedFeedback(
    SourceId source, {
    int limit = 50,
  }) async {
    final query =
        _db.select(_db.likes).join([
            innerJoin(
              _db.remoteIdMappings,
              _db.remoteIdMappings.localTrackId.equalsExp(
                    _db.likes.localTrackId,
                  ) &
                  _db.remoteIdMappings.source.equals(source.wire),
            ),
          ])
          ..where(
            _db.likes.syncedToRemote.equals(false) &
                _db.likes.state.equals(0).not(),
          )
          ..limit(limit);
    final seen = <String>{};
    return [
      for (final row in await query.get())
        if (seen.add(row.readTable(_db.likes).localTrackId))
          (
            row.readTable(_db.likes).localTrackId,
            row.readTable(_db.remoteIdMappings).remoteId,
            row.readTable(_db.likes).state,
          ),
    ];
  }

  /// Отметка дошла до источника — больше не повторяем.
  Future<void> markFeedbackSynced(String localTrackId, SourceId source) =>
      (_db.update(
        _db.likes,
      )..where((t) => t.localTrackId.equals(localTrackId))).write(
        LikesCompanion(
          syncedToRemote: const Value(true),
          remoteSource: Value(source.wire),
        ),
      );

  /// 1 любимое, -1 нелюбимое, 0 ничего.
  Future<int> likeState(String localTrackId) async {
    final row =
        await (_db.select(_db.likes)
              ..where((t) => t.localTrackId.equals(localTrackId))
              ..limit(1))
            .getSingleOrNull();
    return row?.state ?? 0;
  }

  /// Локальные id треков с несинхронизированной отметкой (лайк/дизлайк офлайн),
  /// чтобы серверный импорт не затирал локальное решение пользователя.
  Future<Set<String>> unsyncedLocalIds() async {
    final rows = await (_db.select(
      _db.likes,
    )..where((t) => t.syncedToRemote.equals(false))).get();
    return {for (final row in rows) row.localTrackId};
  }

  /// Локальные id из переданных, помеченные «не рекомендовать».
  Future<Set<String>> dislikedAmong(List<String> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final rows = await (_db.select(
      _db.likes,
    )..where((t) => t.state.equals(-1) & t.localTrackId.isIn(trackIds))).get();
    return {for (final row in rows) row.localTrackId};
  }

  /// Локальные id из переданных, добавленные в «Любимое».
  Future<Set<String>> likedAmong(List<String> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final rows = await (_db.select(
      _db.likes,
    )..where((t) => t.state.equals(1) & t.localTrackId.isIn(trackIds))).get();
    return {for (final row in rows) row.localTrackId};
  }

  /// Локальные id из переданных, уже добавленные в коллекцию («Любимое»
  /// или любой сохранённый плейлист): волна старается не крутить их по кругу.
  /// Также ловит другие релизы той же песни (`titleNorm` + `mainArtistId`).
  Future<Set<String>> inCollectionAmong(List<String> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final likedRows = await (_db.select(
      _db.likes,
    )..where((t) => t.state.equals(1) & t.localTrackId.isIn(trackIds))).get();
    final playlistRows = await (_db.select(
      _db.playlistTracks,
    )..where((t) => t.localTrackId.isIn(trackIds))).get();
    final matched = <String>{
      for (final row in likedRows) row.localTrackId,
      for (final row in playlistRows) row.localTrackId,
    };

    final remainingIds = [
      for (final id in trackIds)
        if (!matched.contains(id)) id,
    ];
    if (remainingIds.isEmpty) return matched;

    final candidates = await (_db.select(
      _db.tracks,
    )..where((t) => t.id.isIn(remainingIds))).get();
    final titleNorms = {
      for (final track in candidates)
        if (track.titleNorm.isNotEmpty) track.titleNorm,
    }.toList();
    if (titleNorms.isEmpty) return matched;

    final collectionPairs = <String>{};
    final likedMatchRows = await (_db.select(_db.likes).join([
      innerJoin(_db.tracks, _db.tracks.id.equalsExp(_db.likes.localTrackId)),
    ])..where(_db.likes.state.equals(1) & _db.tracks.titleNorm.isIn(titleNorms))).get();
    for (final row in likedMatchRows) {
      final track = row.readTable(_db.tracks);
      collectionPairs.add('${track.titleNorm}|${track.mainArtistId ?? ''}');
    }
    final playlistMatchRows = await (_db.select(_db.playlistTracks).join([
      innerJoin(
        _db.tracks,
        _db.tracks.id.equalsExp(_db.playlistTracks.localTrackId),
      ),
    ])..where(_db.tracks.titleNorm.isIn(titleNorms))).get();
    for (final row in playlistMatchRows) {
      final track = row.readTable(_db.tracks);
      collectionPairs.add('${track.titleNorm}|${track.mainArtistId ?? ''}');
    }
    for (final candidate in candidates) {
      if (collectionPairs.contains(
        '${candidate.titleNorm}|${candidate.mainArtistId ?? ''}',
      )) {
        matched.add(candidate.id);
      }
    }
    return matched;
  }

  Future<List<String>> likedTrackIds() async {
    final rows =
        await (_db.select(_db.likes)
              ..where((t) => t.state.equals(1))
              ..orderBy([(t) => OrderingTerm.desc(t.likedAt)]))
            .get();
    return [for (final row in rows) row.localTrackId];
  }

  static const String _coverKeyPrefix = 'playlist_cover:';

  /// Обложки, выбранные пользователем. Лежат отдельно от строки плейлиста:
  /// синхронизация Яндекса перезаписывает `coverUrl`, и выбор пропадал бы.
  Future<Map<String, String>> _coverOverrides() async {
    final rows = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.like('playlist%:%'))).get();
    final result = <String, String>{};
    for (final row in rows) {
      if (!row.key.startsWith(_coverKeyPrefix)) continue;
      try {
        final value = jsonDecode(row.valueJson);
        if (value is String && value.isNotEmpty) {
          result[row.key.substring(_coverKeyPrefix.length)] = value;
        }
      } on FormatException {
        continue;
      }
    }
    return result;
  }

  /// null — вернуть обложку по умолчанию (первый трек или сервис).
  Future<void> setPlaylistCover(String playlistId, String? coverUrl) =>
      _db.settingsDao.setValue('$_coverKeyPrefix$playlistId', coverUrl);

  /// Плейлист только на устройстве: в него можно класть любые треки, в том
  /// числе локальные файлы, которые Яндекс принять не может.
  Future<String> createLocalPlaylist(String title) async {
    final id = 'pl_${DateTime.now().millisecondsSinceEpoch}';
    await ensurePlaylistShell(
      id: id,
      source: SourceId.local,
      remotePlaylistId: id,
      title: title,
      kind: 'local',
      totalTracks: 0,
    );
    return id;
  }

  Future<void> deleteLocalPlaylist(String playlistId) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.playlistTracks,
      )..where((t) => t.playlistId.equals(playlistId))).go();
      await (_db.delete(_db.playlists)..where(
            (t) =>
                t.id.equals(playlistId) & t.source.equals(SourceId.local.wire),
          ))
          .go();
    });
    await setPlaylistCover(playlistId, null);
  }

  Future<List<PlaylistOverview>> playlistsOverview() async {
    final overrides = await _coverOverrides();
    final query =
        _db.selectOnly(_db.playlists).join([
            leftOuterJoin(
              _db.playlistTracks,
              _db.playlistTracks.playlistId.equalsExp(_db.playlists.id),
            ),
          ])
          ..addColumns([
            _db.playlists.id,
            _db.playlists.title,
            _db.playlists.coverUrl,
            _db.playlists.kind,
            _db.playlists.source,
            _db.playlistTracks.localTrackId.count(),
          ])
          ..groupBy([_db.playlists.id])
          ..orderBy([OrderingTerm.desc(_db.playlists.updatedAt)]);

    final overviews = [
      for (final row in await query.get())
        PlaylistOverview(
          id: row.read(_db.playlists.id)!,
          title: row.read(_db.playlists.title)!,
          coverUrl:
              overrides[row.read(_db.playlists.id)!] ??
              row.read(_db.playlists.coverUrl),
          kind: row.read(_db.playlists.kind)!,
          source: row.read(_db.playlists.source)!,
          trackCount: row.read(_db.playlistTracks.localTrackId.count()) ?? 0,
        ),
    ];

    // У пользовательских плейлистов Яндекса обложки часто нет: сервис
    // собирает мозаику на клиенте. Показываем обложку первого трека, иначе
    // целая лента выглядит серыми квадратами.
    final missing = [
      for (final overview in overviews)
        if (overview.coverUrl == null) overview.id,
    ];
    if (missing.isEmpty) return overviews;

    final links =
        await (_db.select(_db.playlistTracks)
              ..where((t) => t.playlistId.isIn(missing))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
    final tracksByPlaylist = <String, List<String>>{};
    final allTrackIds = <String>{};
    for (final link in links) {
      final list = tracksByPlaylist.putIfAbsent(link.playlistId, () => []);
      if (list.length < 4) {
        list.add(link.localTrackId);
        allTrackIds.add(link.localTrackId);
      }
    }
    if (allTrackIds.isEmpty) return overviews;

    final trackIdList = allTrackIds.toList();
    final localCovers = await _localCovers(trackIdList);
    final trackCovers = <String, String>{};
    for (final track in await _db.tracksDao.byIdList(trackIdList)) {
      final cover = track.coverUrl?.isNotEmpty == true
          ? track.coverUrl
          : localCovers[track.id];
      if (cover != null && cover.isNotEmpty) {
        trackCovers[track.id] = cover;
      }
    }
    String? pickCover(String playlistId) {
      for (final id in tracksByPlaylist[playlistId] ?? const <String>[]) {
        final cover = trackCovers[id];
        if (cover != null && cover.isNotEmpty) return cover;
      }
      return null;
    }

    final resolved = <PlaylistOverview>[];
    for (final overview in overviews) {
      final cover = overview.coverUrl ?? pickCover(overview.id);
      resolved.add(
        cover == overview.coverUrl
            ? overview
            : PlaylistOverview(
                id: overview.id,
                title: overview.title,
                kind: overview.kind,
                source: overview.source,
                coverUrl: cover,
                trackCount: overview.trackCount,
              ),
      );
    }
    return resolved;
  }

  /// Аватар из карточки артиста: у старых строк coverUrl пустой, потому что
  /// первый ingest не читал обложку артиста из ответа каталога.
  Future<void> setArtistCover(int artistId, String? url) async {
    if (url == null || url.isEmpty) return;
    await (_db.update(_db.artists)..where((t) => t.id.equals(artistId))).write(
      ArtistsCompanion(coverUrl: Value(url), updatedAt: Value(DateTime.now())),
    );
  }

  /// Список коллекции одним заходом: порядок задаёт раздел, а не SQLite.
  /// `byIdList` возвращает строки в порядке первичного ключа, поэтому
  /// сортировка здесь явная и результат не «раскидан» между перезаходами.
  Future<List<CollectionRow>> collectionRows(
    CollectionKind kind, {
    CollectionSort sort = CollectionSort.added,
    int limit = 5000,
  }) async {
    final ordered = switch (kind) {
      CollectionKind.liked || CollectionKind.disliked => await _fromLikes(
        state: kind == CollectionKind.liked ? 1 : -1,
        limit: limit,
      ),
      CollectionKind.files => await _fromMappings(limit: limit),
      CollectionKind.downloaded => await _fromDownloads(limit: limit),
      CollectionKind.recent => await _fromHistory(limit: limit),
    };
    if (ordered.isEmpty) return const [];

    final ids = [for (final (id, _) in ordered) id];
    final tracks = {
      for (final track in await _db.tracksDao.byIdList(ids)) track.id: track,
    };
    final artists = await mainArtistNames(ids);
    final allArtists = await artistNamesForTracks(ids);
    final artistRemoteIds = await artistRemoteIdsForTracks(ids);
    final localCovers = await _localCovers(ids);

    final rows = <CollectionRow>[
      for (final (id, markedAt) in ordered)
        if (tracks[id] case final track?)
          CollectionRow(
            localTrackId: id,
            title: track.title,
            artist: artists[id] ?? '',
            artists: allArtists[id] ?? const [],
            artistRemoteIds: artistRemoteIds[id] ?? const [],
            explicitFlag: track.explicitFlag,
            coverUrl: track.coverUrl,
            coverPath: localCovers[id],
            durationSec: track.durationSec,
            markedAt: markedAt,
            source: SourceId.fromWire(track.metadataSource),
          ),
    ];

    switch (sort) {
      case CollectionSort.added:
        break;
      case CollectionSort.title:
        rows.sort((a, b) => _compareFold(a.title, b.title));
      case CollectionSort.artist:
        rows.sort((a, b) {
          final byArtist = _compareFold(a.artist, b.artist);
          return byArtist != 0 ? byArtist : _compareFold(a.title, b.title);
        });
      case CollectionSort.duration:
        rows.sort((a, b) => b.durationSec.compareTo(a.durationSec));
    }
    return rows;
  }

  /// Главный исполнитель для пачки треков — один запрос вместо N.
  Future<Map<String, String>> mainArtistNames(List<String> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final query =
        _db.selectOnly(_db.trackArtists).join([
            innerJoin(
              _db.artists,
              _db.artists.id.equalsExp(_db.trackArtists.artistId),
            ),
          ])
          ..addColumns([_db.trackArtists.trackId, _db.artists.name])
          ..where(_db.trackArtists.trackId.isIn(trackIds))
          ..orderBy([OrderingTerm.asc(_db.trackArtists.position)]);

    final result = <String, String>{};
    for (final row in await query.get()) {
      final trackId = row.read(_db.trackArtists.trackId);
      if (trackId == null || result.containsKey(trackId)) continue;
      result[trackId] = row.read(_db.artists.name) ?? '';
    }
    return result;
  }

  /// Все имена артистов трека в порядке позиций — для проверки соавторов в AI-фильтре.
  Future<Map<String, List<String>>> artistNamesForTracks(
    List<String> trackIds,
  ) async {
    if (trackIds.isEmpty) return const {};
    final query =
        _db.selectOnly(_db.trackArtists).join([
            innerJoin(
              _db.artists,
              _db.artists.id.equalsExp(_db.trackArtists.artistId),
            ),
          ])
          ..addColumns([_db.trackArtists.trackId, _db.artists.name])
          ..where(_db.trackArtists.trackId.isIn(trackIds))
          ..orderBy([OrderingTerm.asc(_db.trackArtists.position)]);

    final result = <String, List<String>>{};
    for (final row in await query.get()) {
      final trackId = row.read(_db.trackArtists.trackId);
      final name = row.read(_db.artists.name);
      if (trackId == null || name == null || name.isEmpty) continue;
      result.putIfAbsent(trackId, () => []).add(name);
    }
    return result;
  }

  /// Удалённые id всех артистов трека — для AI-фильтра по списку Slopless.
  Future<Map<String, List<String>>> artistRemoteIdsForTracks(
    List<String> trackIds,
  ) async {
    if (trackIds.isEmpty) return const {};
    final query =
        _db.selectOnly(_db.trackArtists).join([
            innerJoin(
              _db.artists,
              _db.artists.id.equalsExp(_db.trackArtists.artistId),
            ),
          ])
          ..addColumns([_db.trackArtists.trackId, _db.artists.remoteArtistId])
          ..where(_db.trackArtists.trackId.isIn(trackIds));

    final result = <String, List<String>>{};
    for (final row in await query.get()) {
      final trackId = row.read(_db.trackArtists.trackId);
      final remoteId = row.read(_db.artists.remoteArtistId);
      if (trackId == null || remoteId == null || remoteId.isEmpty) continue;
      result.putIfAbsent(trackId, () => []).add(remoteId);
    }
    return result;
  }

  Future<List<(String, DateTime)>> _fromLikes({
    required int state,
    required int limit,
  }) async {
    final rows =
        await (_db.select(_db.likes)
              ..where((t) => t.state.equals(state))
              ..orderBy([(t) => OrderingTerm.desc(t.likedAt)])
              ..limit(limit))
            .get();
    return [for (final row in rows) (row.localTrackId, row.likedAt)];
  }

  Future<List<(String, DateTime)>> _fromMappings({required int limit}) async {
    final rows =
        await (_db.select(_db.remoteIdMappings)
              ..where((t) => t.source.equals(SourceId.local.wire))
              ..orderBy([(t) => OrderingTerm.desc(t.firstSeenAt)])
              ..limit(limit))
            .get();
    return [for (final row in rows) (row.localTrackId, row.firstSeenAt)];
  }

  Future<List<(String, DateTime)>> _fromDownloads({required int limit}) async {
    final rows =
        await (_db.select(_db.downloadedFiles)
              ..where((t) => t.state.equals('complete'))
              ..orderBy([(t) => OrderingTerm.desc(t.downloadedAt)])
              ..limit(limit))
            .get();
    return [for (final row in rows) (row.localTrackId, row.downloadedAt)];
  }

  Future<List<(String, DateTime)>> _fromHistory({required int limit}) async {
    final rows =
        await (_db.select(_db.history)
              ..orderBy([(t) => OrderingTerm.desc(t.playedAt)])
              ..limit(limit * 3))
            .get();
    final seen = <String>{};
    final result = <(String, DateTime)>[];
    for (final row in rows) {
      if (!seen.add(row.localTrackId)) continue;
      result.add((row.localTrackId, row.playedAt));
      if (result.length >= limit) break;
    }
    return result;
  }

  /// Локальные обложки скачанных треков: списки должны оставаться
  /// цветными в авиарежиме, даже если кэш картинок очистили.
  Future<Map<String, String>> _localCovers(List<String> trackIds) async {
    if (trackIds.isEmpty) return const {};
    final rows =
        await (_db.select(_db.downloadedFiles)..where(
              (t) =>
                  t.localTrackId.isIn(trackIds) &
                  t.state.equals('complete') &
                  t.coverPath.isNotNull(),
            ))
            .get();
    return {
      for (final row in rows)
        if (row.coverPath != null) row.localTrackId: row.coverPath!,
    };
  }

  static int _compareFold(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());

  /// Топ исполнителей по прослушиваниям — секция «Артисты» в коллекции.
  Future<List<ArtistPlaycount>> topArtists({int limit = 12}) async {
    final plays = _db.history.id.count();
    final seconds = _db.history.playedMs.sum();
    final query =
        _db.selectOnly(_db.artists).join([
            innerJoin(
              _db.trackArtists,
              _db.trackArtists.artistId.equalsExp(_db.artists.id),
            ),
            innerJoin(
              _db.history,
              _db.history.localTrackId.equalsExp(_db.trackArtists.trackId),
            ),
          ])
          ..addColumns([
            _db.artists.id,
            _db.artists.name,
            _db.artists.coverUrl,
            _db.artists.remoteArtistId,
            plays,
            seconds,
          ])
          ..groupBy([_db.artists.id])
          ..orderBy([OrderingTerm.desc(plays)])
          ..limit(limit);

    return [
      for (final row in await query.get())
        ArtistPlaycount(
          artistId: row.read(_db.artists.id)!,
          name: row.read(_db.artists.name)!,
          coverUrl: row.read(_db.artists.coverUrl),
          remoteId: row.read(_db.artists.remoteArtistId) ?? '',
          plays: row.read(plays) ?? 0,
          listenedMs: row.read(seconds) ?? 0,
        ),
    ];
  }

  /// Треки плейлиста в том порядке, в каком их положил источник:
  /// `position` пишется при импорте и не зависит от даты добавления.
  Future<List<CollectionRow>> playlistRows(String playlistId) async {
    final links =
        await (_db.select(_db.playlistTracks)
              ..where((t) => t.playlistId.equals(playlistId))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
    if (links.isEmpty) return const [];

    final ids = [for (final link in links) link.localTrackId];
    final tracks = {
      for (final track in await _db.tracksDao.byIdList(ids)) track.id: track,
    };
    final artists = await mainArtistNames(ids);
    final allArtists = await artistNamesForTracks(ids);
    final artistRemoteIds = await artistRemoteIdsForTracks(ids);
    final localCovers = await _localCovers(ids);

    return [
      for (final link in links)
        if (tracks[link.localTrackId] case final track?)
          CollectionRow(
            localTrackId: track.id,
            title: track.title,
            artist: artists[track.id] ?? '',
            artists: allArtists[track.id] ?? const [],
            artistRemoteIds: artistRemoteIds[track.id] ?? const [],
            explicitFlag: track.explicitFlag,
            coverUrl: track.coverUrl,
            coverPath: localCovers[track.id],
            durationSec: track.durationSec,
            markedAt: link.addedAt,
            source: SourceId.fromWire(track.metadataSource),
          ),
    ];
  }

  /// Строки очереди в её порядке. Дубликаты сохраняются: один трек может
  /// стоять в очереди несколько раз, и каждая позиция должна быть видна.
  Future<List<CollectionRow>> rowsForIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final tracks = {
      for (final track in await _db.tracksDao.byIdList(ids)) track.id: track,
    };
    final artists = await mainArtistNames(ids);
    final allArtists = await artistNamesForTracks(ids);
    final artistRemoteIds = await artistRemoteIdsForTracks(ids);
    final localCovers = await _localCovers(ids);
    return [
      for (final id in ids)
        if (tracks[id] case final track?)
          CollectionRow(
            localTrackId: id,
            title: track.title,
            artist: artists[id] ?? '',
            artists: allArtists[id] ?? const [],
            artistRemoteIds: artistRemoteIds[id] ?? const [],
            explicitFlag: track.explicitFlag,
            coverUrl: track.coverUrl,
            coverPath: localCovers[id],
            durationSec: track.durationSec,
            source: SourceId.fromWire(track.metadataSource),
          ),
    ];
  }

  Future<PlaylistOverview?> playlistById(String id) async {
    final row =
        await (_db.select(_db.playlists)
              ..where((t) => t.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;
    final count =
        await (_db.selectOnly(_db.playlistTracks)
              ..addColumns([_db.playlistTracks.localTrackId.count()])
              ..where(_db.playlistTracks.playlistId.equals(id)))
            .getSingle();
    var coverUrl = (await _coverOverrides())[id] ?? row.coverUrl;
    if (coverUrl == null) {
      final first =
          await (_db.select(_db.playlistTracks)
                ..where((t) => t.playlistId.equals(id))
                ..orderBy([(t) => OrderingTerm.asc(t.position)])
                ..limit(1))
              .getSingleOrNull();
      if (first != null) {
        coverUrl = (await _db.tracksDao.byId(first.localTrackId))?.coverUrl;
      }
    }
    return PlaylistOverview(
      id: row.id,
      title: row.title,
      kind: row.kind,
      source: row.source,
      coverUrl: coverUrl,
      trackCount: count.read(_db.playlistTracks.localTrackId.count()) ?? 0,
    );
  }

  /// Пустая оболочка плейлиста сразу после создания на сервере: список
  /// показывает его, не дожидаясь полного импорта всех треков.
  Future<void> ensurePlaylistShell({
    required String id,
    required SourceId source,
    required String remotePlaylistId,
    required String title,
    String kind = 'user',
    int? totalTracks,
  }) async {
    final now = DateTime.now();
    await _db
        .into(_db.playlists)
        .insertOnConflictUpdate(
          PlaylistsCompanion.insert(
            id: id,
            source: Value(source.wire),
            remotePlaylistId: Value(remotePlaylistId),
            title: title,
            kind: Value(kind),
            totalTracks: Value(totalTracks),
            canEdit: const Value(true),
            lastSyncedAt: Value(now),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  /// Дописывает трек в локальный плейлист после успешной записи на сервер.
  Future<void> appendPlaylistTrack({
    required String playlistId,
    required String localTrackId,
    required String sourceId,
    required String remoteId,
  }) async {
    await _db.transaction(() async {
      final last =
          await (_db.select(_db.playlistTracks)
                ..where((t) => t.playlistId.equals(playlistId))
                ..orderBy([(t) => OrderingTerm.desc(t.position)])
                ..limit(1))
              .getSingleOrNull();
      await _db
          .into(_db.playlistTracks)
          .insert(
            PlaylistTracksCompanion.insert(
              playlistId: playlistId,
              localTrackId: localTrackId,
              position: Value((last?.position ?? -1) + 1),
              sourceId: sourceId,
              remoteId: remoteId,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      final playlist =
          await (_db.select(_db.playlists)
                ..where((t) => t.id.equals(playlistId))
                ..limit(1))
              .getSingleOrNull();
      await (_db.update(
        _db.playlists,
      )..where((t) => t.id.equals(playlistId))).write(
        PlaylistsCompanion(
          totalTracks: Value((playlist?.totalTracks ?? 0) + 1),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
  }

  Future<void> appendPlaylistTracks(
    String playlistId,
    List<({String localTrackId, String sourceId, String remoteId})> entries,
  ) async {
    if (entries.isEmpty) {
      await setPlaylistTrackCount(playlistId, 0);
      return;
    }
    await _db.transaction(() async {
      final last =
          await (_db.select(_db.playlistTracks)
                ..where((t) => t.playlistId.equals(playlistId))
                ..orderBy([(t) => OrderingTerm.desc(t.position)])
                ..limit(1))
              .getSingleOrNull();
      final start = (last?.position ?? -1) + 1;
      await _db.batch((batch) {
        for (var i = 0; i < entries.length; i++) {
          final entry = entries[i];
          batch.insert(
            _db.playlistTracks,
            PlaylistTracksCompanion.insert(
              playlistId: playlistId,
              localTrackId: entry.localTrackId,
              position: Value(start + i),
              sourceId: entry.sourceId,
              remoteId: entry.remoteId,
            ),
            mode: InsertMode.insertOrIgnore,
          );
        }
      });
      final total =
          await (_db.selectOnly(_db.playlistTracks)
                ..addColumns([_db.playlistTracks.localTrackId.count()])
                ..where(_db.playlistTracks.playlistId.equals(playlistId)))
              .getSingle();
      await (_db.update(
        _db.playlists,
      )..where((t) => t.id.equals(playlistId))).write(
        PlaylistsCompanion(
          totalTracks: Value(
            total.read(_db.playlistTracks.localTrackId.count()) ?? 0,
          ),
          updatedAt: Value(DateTime.now()),
          lastSyncedAt: Value(DateTime.now()),
        ),
      );
    });
  }

  Future<void> clearPlaylistTracks(String playlistId) async {
    await (_db.delete(
      _db.playlistTracks,
    )..where((t) => t.playlistId.equals(playlistId))).go();
    await (_db.update(
      _db.playlists,
    )..where((t) => t.id.equals(playlistId))).write(
      PlaylistsCompanion(
        totalTracks: const Value(0),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> setPlaylistTrackCount(String playlistId, int count) async {
    await (_db.update(
      _db.playlists,
    )..where((t) => t.id.equals(playlistId))).write(
      PlaylistsCompanion(
        totalTracks: Value(count),
        updatedAt: Value(DateTime.now()),
        lastSyncedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Имиты удалённого плейлиста в локальный: строки треков уже сведены
  /// `TracksDao.ingest`, здесь остаются только связи.
  /// Удаляет локальные плейлисты, которых больше нет на сервере: иначе
  /// удалённый в другом клиенте плейлист остаётся в коллекции навсегда.
  Future<void> setPlaylistKind(String playlistId, String kind) =>
      (_db.update(_db.playlists)..where((t) => t.id.equals(playlistId))).write(
        PlaylistsCompanion(kind: Value(kind)),
      );

  /// Удаляет устаревшие плейлисты указанного источника (кроме переданных id).
  Future<int> removePlaylistsExcept(
    Set<String> keepIds, {
    SourceId source = SourceId.yandex,
  }) {
    return (_db.delete(_db.playlists)..where(
          (t) => keepIds.isEmpty
              ? t.source.equals(source.wire)
              : t.source.equals(source.wire) & t.id.isNotIn(keepIds),
        ))
        .go();
  }

  Future<String> importPlaylist({
    required SourceId source,
    required PlaylistSnapshot snapshot,
  }) async {
    final playlistId = '${source.wire}:${snapshot.remotePlaylistId}';
    final now = DateTime.now();

    await _db
        .into(_db.playlists)
        .insertOnConflictUpdate(
          PlaylistsCompanion.insert(
            id: playlistId,
            source: Value(source.wire),
            remotePlaylistId: Value(snapshot.remotePlaylistId),
            title: snapshot.title,
            description: Value(snapshot.description),
            coverUrl: Value(snapshot.coverUrl),
            kind: Value(snapshot.kind ?? 'imported'),
            totalTracks: Value(snapshot.total ?? snapshot.tracks.length),
            canEdit: const Value(false),
            lastSyncedAt: Value(now),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );

    // Каждое вхождение трека сохраняем отдельной строкой: в плейлистах
    // Яндекса повторы — норма, а ключ теперь (playlist_id, position).
    final entries = <_PlaylistEntry>[];
    for (final track in snapshot.tracks) {
      // Страховка от коротких ссылок источника: без названия и длительности
      // у всех таких записей один пустой отпечаток, и они сливаются в один
      // трек. Настоящий трек всегда несёт хотя бы название или длительность.
      if (track.title.trim().isEmpty && track.duration == Duration.zero) {
        continue;
      }
      final ingested = await _db.tracksDao.ingest(track);
      entries.add(_PlaylistEntry(ingested.localTrackId, track));
    }

    // Удаление старых связей и вставка новых — одной транзакцией: раньше kill
    // в этом окне оставлял плейлист пустым или обрезанным.
    await _db.transaction(() async {
      await (_db.delete(
        _db.playlistTracks,
      )..where((t) => t.playlistId.equals(playlistId))).go();
      await _db.batch((batch) {
        for (var i = 0; i < entries.length; i++) {
          final entry = entries[i];
          batch.insert(
            _db.playlistTracks,
            PlaylistTracksCompanion.insert(
              playlistId: playlistId,
              // Трек обязательно уже сведён: ingest идемпотентен и возвращает
              // тот же localTrackId для того же удалённого id.
              localTrackId: entry.localTrackId,
              position: Value(i),
              sourceId: entry.track.ref.source.wire,
              remoteId: entry.track.ref.remoteId,
              addedAt: Value(now),
            ),
          );
        }
      });
    });

    return playlistId;
  }

  /// Проверяет, добавлен ли альбом в понравившиеся (учитывая отложенные офлайн-операции).
  Future<bool> isAlbumLiked(SourceId source, String remoteAlbumId) async {
    final id = '${source.wire}:$remoteAlbumId';
    final row =
        await (_db.select(_db.likedAlbums)
              ..where((t) => t.id.equals(id))
              ..limit(1))
            .getSingleOrNull();
    return row != null && row.pendingOp != -1;
  }

  /// Список понравившихся альбомов от новых к старым.
  Future<List<LikedAlbumOverview>> likedAlbumsOverview() async {
    final rows =
        await (_db.select(_db.likedAlbums)
              ..where((t) => t.pendingOp.isNull() | t.pendingOp.equals(1))
              ..orderBy([(t) => OrderingTerm.desc(t.likedAt)]))
            .get();
    return [
      for (final row in rows)
        LikedAlbumOverview(
          id: row.id,
          source: SourceId.fromWire(row.source),
          remoteAlbumId: row.remoteAlbumId,
          title: row.title,
          artistName: row.artistName,
          coverUrl: row.coverUrl,
          year: row.year,
          trackCount: row.trackCount,
          likedAt: row.likedAt,
        ),
    ];
  }

  /// Локальный оптимистичный лайк / дизлайк альбома (до ответа Яндекса).
  Future<void> setAlbumLikedLocal({
    required SourceId source,
    required String remoteAlbumId,
    required String title,
    String artistName = '',
    String? coverUrl,
    int? year,
    int? trackCount,
    required bool liked,
  }) async {
    final id = '${source.wire}:$remoteAlbumId';
    final existing =
        await (_db.select(_db.likedAlbums)
              ..where((t) => t.id.equals(id))
              ..limit(1))
            .getSingleOrNull();

    if (liked) {
      await _db
          .into(_db.likedAlbums)
          .insertOnConflictUpdate(
            LikedAlbumsCompanion.insert(
              id: id,
              source: source.wire,
              remoteAlbumId: remoteAlbumId,
              title: title,
              artistName: Value(artistName),
              coverUrl: Value(coverUrl),
              year: Value(year),
              trackCount: Value(trackCount),
              likedAt: Value(DateTime.now()),
              syncedToRemote: const Value(false),
              pendingOp: const Value(1),
            ),
          );
      return;
    }

    if (existing == null || source == SourceId.local) {
      await (_db.delete(_db.likedAlbums)..where((t) => t.id.equals(id))).go();
      return;
    }
    await (_db.update(_db.likedAlbums)..where((t) => t.id.equals(id))).write(
      const LikedAlbumsCompanion(
        syncedToRemote: Value(false),
        pendingOp: Value(-1),
      ),
    );
  }

  Future<void> markAlbumLikeSynced(
    SourceId source,
    String remoteAlbumId, {
    required bool liked,
  }) async {
    final id = '${source.wire}:$remoteAlbumId';
    if (!liked) {
      await (_db.delete(_db.likedAlbums)..where((t) => t.id.equals(id))).go();
      return;
    }
    await (_db.update(_db.likedAlbums)..where((t) => t.id.equals(id))).write(
      const LikedAlbumsCompanion(
        syncedToRemote: Value(true),
        pendingOp: Value(null),
      ),
    );
  }

  Future<List<LikedAlbum>> unsyncedAlbumLikes(SourceId source) =>
      (_db.select(_db.likedAlbums)..where(
            (t) => t.source.equals(source.wire) & t.syncedToRemote.equals(false),
          ))
          .get();

  /// Импорт удалённых лайкнутых альбомов без затирания офлайн-операций.
  Future<int> syncRemoteLikedAlbums(
    SourceId source,
    List<AlbumBrief> albums,
  ) async {
    await _db.transaction(() async {
      final unsynced = await unsyncedAlbumLikes(source);
      final unsyncedById = {for (final row in unsynced) row.remoteAlbumId: row};

      await (_db.delete(_db.likedAlbums)..where(
            (t) =>
                t.source.equals(source.wire) & t.syncedToRemote.equals(true),
          ))
          .go();

      final base = DateTime.now();
      await _db.batch((batch) {
        for (var i = 0; i < albums.length; i++) {
          final album = albums[i];
          if (album.remoteId.isEmpty) continue;
          if (unsyncedById.containsKey(album.remoteId)) continue;
          batch.insert(
            _db.likedAlbums,
            LikedAlbumsCompanion.insert(
              id: '${source.wire}:${album.remoteId}',
              source: source.wire,
              remoteAlbumId: album.remoteId,
              title: album.title,
              artistName: Value(album.artists.join(', ')),
              coverUrl: Value(album.coverUrl),
              year: Value(album.year),
              trackCount: Value(album.trackCount),
              // Сохраняем порядок сервиса: ранние элементы в ответе — более свежие.
              likedAt: Value(base.subtract(Duration(seconds: i))),
              syncedToRemote: const Value(true),
              pendingOp: const Value(null),
            ),
            mode: InsertMode.insertOrReplace,
          );
        }
      });
    });
    return albums.length;
  }
}

final class _PlaylistEntry {
  const _PlaylistEntry(this.localTrackId, this.track);

  final String localTrackId;
  final SourceTrack track;
}

/// Жанр трека (код Яндекса, например `rusrap`) и откуда он в коллекции.
final class TrackFacet {
  const TrackFacet({this.genre, this.sources = const {}});

  final String? genre;
  final Set<SourceId> sources;
}

/// Строка списка коллекции: трек + то, что реально видно в строке.
final class CollectionRow {
  const CollectionRow({
    required this.localTrackId,
    required this.title,
    required this.artist,
    required this.durationSec,
    required this.source,
    this.coverUrl,
    this.coverPath,
    this.markedAt,
    this.artists = const [],
    this.artistRemoteIds = const [],
    this.explicitFlag = false,
  });

  final String localTrackId;
  final String title;
  final String artist;
  final List<String> artists;

  /// id артистов в их источниках: по ним AI-фильтр сверяется со списком.
  final List<String> artistRemoteIds;

  /// Явный контент (18+). Приходит из метаданных источника при ingest.
  final bool explicitFlag;
  final int durationSec;
  final SourceId source;
  final String? coverUrl;

  /// Локальная копия обложки у скачанного трека.
  final String? coverPath;

  /// Когда попало в раздел: лайк, скачивание или проигрывание.
  final DateTime? markedAt;
}

enum CollectionKind { liked, disliked, files, recent, downloaded }

enum CollectionSort { added, title, artist, duration }

final class ArtistPlaycount {
  const ArtistPlaycount({
    required this.artistId,
    required this.name,
    required this.plays,
    required this.listenedMs,
    this.coverUrl,
    this.remoteId = '',
  });

  final int artistId;
  final String name;
  final String? coverUrl;

  /// id артиста в Яндексе; пусто у артистов из локальных тегов.
  final String remoteId;
  final int plays;
  final int listenedMs;
}

final class PlaylistDetail {
  const PlaylistDetail({required this.overview, required this.rows});

  final PlaylistOverview overview;
  final List<CollectionRow> rows;
}

final class PlaylistOverview {
  const PlaylistOverview({
    required this.id,
    required this.title,
    required this.kind,
    required this.source,
    this.coverUrl,
    this.trackCount = 0,
  });

  final String id;
  final String title;
  final String kind;
  final String source;
  final String? coverUrl;
  final int trackCount;

  /// Безопасная классификация для старых строк с `kind = 'imported'`.
  String get effectiveKind {
    if (kind != 'imported') return kind;
    if (source == 'local') return 'local';
    if (id.split(':').length >= 3) return 'liked';
    return 'user';
  }
}

final class LikedAlbumOverview {
  const LikedAlbumOverview({
    required this.id,
    required this.source,
    required this.remoteAlbumId,
    required this.title,
    required this.artistName,
    this.coverUrl,
    this.year,
    this.trackCount,
    this.likedAt,
  });

  final String id;
  final SourceId source;
  final String remoteAlbumId;
  final String title;
  final String artistName;
  final String? coverUrl;
  final int? year;
  final int? trackCount;
  final DateTime? likedAt;
}
