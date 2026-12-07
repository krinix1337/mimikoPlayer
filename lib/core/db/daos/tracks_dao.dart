import 'dart:convert';

import 'package:drift/drift.dart';

import '../../identity/normalizer.dart';
import '../../identity/track_identity.dart';
import '../../sources/source_dto.dart';
import '../../sources/source_id.dart';
import '../database.dart';

/// Точки сведения из карточки Яндекса (`fade`): где кончается вступление
/// и начинается концовка. Ими сводит треки и сам Яндекс.
final class FadePoints {
  const FadePoints({this.inStart, this.inStop, this.outStart, this.outStop});

  final Duration? inStart;
  final Duration? inStop;
  final Duration? outStart;
  final Duration? outStop;

  static Duration? _sec(Object? value) => value is num && value >= 0
      ? Duration(milliseconds: (value * 1000).round())
      : null;

  static FadePoints? fromJson(Object? value) {
    if (value is! Map) return null;
    final points = FadePoints(
      inStart: _sec(value['inStart']),
      inStop: _sec(value['inStop']),
      outStart: _sec(value['outStart']),
      outStop: _sec(value['outStop']),
    );
    return points.outStart == null && points.inStop == null ? null : points;
  }
}

final class IngestResult {
  const IngestResult(this.localTrackId, this.tier);

  final String localTrackId;
  final MatchTier tier;
}

/// Сведение удалённых треков из разных каталогов в одну локальную строку.
class TracksDao {
  TracksDao(this._db);

  final AppDatabase _db;

  /// Порядок совпадения: точный удалённый id → ISRC → отпечаток → нечёткое
  /// сравнение. Нечёткое совпадение крепит только mapping, строки не сливает.
  Future<IngestResult> ingest(SourceTrack track) => _db.transaction(() async {
    final source = track.ref.source;

    final existing =
        await (_db.select(_db.remoteIdMappings)
              ..where(
                (t) =>
                    t.source.equals(source.wire) &
                    t.remoteId.equals(track.ref.remoteId),
              )
              ..limit(1))
            .getSingleOrNull();

    if (existing != null) {
      // Связь, созданная из короткой ссылки плейлиста (`{id, albumId}` без
      // названия и длительности), могла свести разные треки в одну строку.
      // Когда приходит полноценный трек, такую связь не доверяем, а сводим
      // заново и перезаписываем mapping ниже.
      final poisoned =
          _isShortRefJson(existing.remoteJson) && track.title.trim().isNotEmpty;
      if (!poisoned) {
        await _touch(existing.localTrackId);
        await _fillMissingMetadata(existing.localTrackId, track);
        return IngestResult(existing.localTrackId, MatchTier.exactRemote);
      }
    }

    final isrc = normalizeIsrc(track.isrc);
    if (isrc.isNotEmpty) {
      final byIsrc =
          await (_db.select(_db.tracks)
                ..where((t) => t.isrc.equals(isrc))
                ..limit(1))
              .getSingleOrNull();
      if (byIsrc != null) {
        await _attachMapping(track, byIsrc.id, MatchTier.isrc);
        await _fillMissingMetadata(byIsrc.id, track);
        return IngestResult(byIsrc.id, MatchTier.isrc);
      }
    }

    final fingerprint = trackFingerprint(track);
    final byFingerprint =
        await (_db.select(_db.tracks)
              ..where((t) => t.fingerprint.equals(fingerprint))
              ..limit(1))
            .getSingleOrNull();
    if (byFingerprint != null) {
      await _attachMapping(track, byFingerprint.id, MatchTier.fingerprint);
      await _fillMissingMetadata(byFingerprint.id, track);
      return IngestResult(byFingerprint.id, MatchTier.fingerprint);
    }

    if (await _findFuzzyMatch(track) case final fuzzy?) {
      await _attachMapping(track, fuzzy, MatchTier.fuzzy);
      await _fillMissingMetadata(fuzzy, track);
      return IngestResult(fuzzy, MatchTier.fuzzy);
    }

    return _create(track, fingerprint);
  });

  /// Раньше точное совпадение только трогало `lastSeenAt`, поэтому трек,
  /// попавший в базу пустым (например, из старого импорта), навсегда оставался
  /// без названия, обложки и артистов в плеере и меню. Заполняем только
  /// пустые поля, чтобы не затереть локальные правки.
  Future<void> _fillMissingMetadata(
    String localTrackId,
    SourceTrack track,
  ) async {
    final row = await byId(localTrackId);
    if (row == null) return;
    final fillTitle = row.title.trim().isEmpty && track.title.trim().isNotEmpty;
    final fillCover = row.coverUrl == null && track.coverUrl != null;
    final fillDuration = row.durationSec == 0 && track.duration.inSeconds > 0;
    final fillExplicit = track.explicitFlag && !row.explicitFlag;
    final fillSource =
        row.metadataSource == SourceId.local.wire &&
        track.ref.source != SourceId.local;

    final existingArtists = await artistNamesOf(localTrackId);
    _Artists? insertedArtists;
    if (existingArtists.isEmpty && track.artists.isNotEmpty) {
      insertedArtists = await _upsertArtists(track);
      await _db.batch((batch) {
        for (var i = 0; i < insertedArtists!.ids.length; i++) {
          batch.insert(
            _db.trackArtists,
            TrackArtistsCompanion.insert(
              trackId: localTrackId,
              artistId: insertedArtists.ids[i],
              position: Value(i),
            ),
            onConflict: DoUpdate(
              (_) => TrackArtistsCompanion(position: Value(i)),
            ),
          );
        }
      });
    }

    final fillMainArtist =
        row.mainArtistId == null && insertedArtists?.mainId != null;
    final nextAlbumId = row.albumId == null ? await _upsertAlbum(track) : null;
    final updatedArtists = existingArtists.isNotEmpty
        ? existingArtists
        : track.artists;
    final nextFingerprint =
        (fillTitle ||
            fillDuration ||
            (existingArtists.isEmpty && updatedArtists.isNotEmpty))
        ? trackFingerprint(
            SourceTrack(
              ref: track.ref,
              title: fillTitle ? track.title : row.title,
              artists: updatedArtists,
              duration: fillDuration
                  ? track.duration
                  : Duration(seconds: row.durationSec),
            ),
          )
        : null;

    if (fillTitle ||
        fillCover ||
        fillDuration ||
        fillExplicit ||
        fillSource ||
        fillMainArtist ||
        nextAlbumId != null ||
        nextFingerprint != null) {
      await (_db.update(
        _db.tracks,
      )..where((t) => t.id.equals(localTrackId))).write(
        TracksCompanion(
          title: fillTitle ? Value(track.title) : const Value.absent(),
          titleNorm: fillTitle
              ? Value(normalizeTitle(track.title))
              : const Value.absent(),
          coverUrl: fillCover ? Value(track.coverUrl) : const Value.absent(),
          durationSec: fillDuration
              ? Value(track.duration.inSeconds)
              : const Value.absent(),
          explicitFlag: fillExplicit ? const Value(true) : const Value.absent(),
          metadataSource: fillSource
              ? Value(track.ref.source.wire)
              : const Value.absent(),
          mainArtistId: fillMainArtist
              ? Value(insertedArtists!.mainId)
              : const Value.absent(),
          albumId: nextAlbumId != null
              ? Value(nextAlbumId)
              : const Value.absent(),
          fingerprint: nextFingerprint != null
              ? Value(nextFingerprint)
              : const Value.absent(),
          updatedAt: Value(DateTime.now()),
        ),
      );
    }
  }

  Future<IngestResult> _create(SourceTrack track, String fingerprint) async {
    final localId = localTrackIdFor(track);
    final artists = await _upsertArtists(track);
    final albumId = await _upsertAlbum(track);
    final now = DateTime.now();

    await _db
        .into(_db.tracks)
        .insert(
          TracksCompanion.insert(
            id: localId,
            title: track.title,
            titleNorm: normalizeTitle(track.title),
            durationSec: (track.duration.inMilliseconds / 1000).round(),
            mainArtistId: Value(artists.mainId),
            albumId: Value(albumId),
            coverUrl: Value(track.coverUrl),
            isrc: Value(
              normalizeIsrc(track.isrc).isEmpty
                  ? null
                  : normalizeIsrc(track.isrc),
            ),
            explicitFlag: Value(track.explicitFlag),
            lyricsAvailable: Value(track.lyricsAvailable ?? false),
            fingerprint: fingerprint,
            metadataSource: track.ref.source.wire,
            createdAt: Value(now),
            updatedAt: Value(now),
            lastSeenAt: Value(now),
          ),
          onConflict: DoUpdate(
            // Повторный ingest того же отпечатка не должен затирать локальные
            // правки и стирать обложку, если новые метаданные пришли без неё.
            (_) => TracksCompanion(
              title: Value(track.title),
              coverUrl: track.coverUrl == null
                  ? const Value.absent()
                  : Value(track.coverUrl),
              // Явный контент только накапливаем: источник без флага не
              // должен стирать уже известный 18+.
              explicitFlag: track.explicitFlag
                  ? const Value(true)
                  : const Value.absent(),
              updatedAt: Value(now),
              lastSeenAt: Value(now),
            ),
          ),
        );

    await _db.batch((batch) {
      for (var i = 0; i < artists.ids.length; i++) {
        final artistId = artists.ids[i];
        batch.insert(
          _db.trackArtists,
          TrackArtistsCompanion.insert(
            trackId: localId,
            artistId: artistId,
            position: Value(i),
          ),
          onConflict: DoUpdate(
            (_) => TrackArtistsCompanion(position: Value(i)),
          ),
        );
      }
    });

    await _attachMapping(track, localId, MatchTier.none);
    return IngestResult(localId, MatchTier.none);
  }

  /// Пакетный ingest в одной транзакции: поштучный на 40 найденных треках
  /// давал ~10 секунд между тапом и стартом воспроизведения.
  Future<List<String>> ingestAll(List<SourceTrack> tracks) =>
      _db.transaction(() async {
        return [for (final track in tracks) (await ingest(track)).localTrackId];
      });

  Future<List<Track>> byIdList(List<String> localTrackIds) =>
      (_db.select(_db.tracks)..where((t) => t.id.isIn(localTrackIds))).get();

  Future<Track?> byId(String localTrackId) => (_db.select(
    _db.tracks,
  )..where((t) => t.id.equals(localTrackId))).getSingleOrNull();

  /// Точки сведения трека; null — источник их не отдал.
  Future<FadePoints?> fadePointsOf(String localTrackId) async {
    final mappings =
        await (_db.select(_db.remoteIdMappings)..where(
              (t) =>
                  t.localTrackId.equals(localTrackId) &
                  t.source.equals(SourceId.yandex.wire),
            ))
            .get();
    for (final mapping in mappings) {
      final raw = mapping.remoteJson;
      if (raw == null) continue;
      try {
        final json = jsonDecode(raw);
        if (json is Map) {
          final points = FadePoints.fromJson(json['fade']);
          if (points != null) return points;
        }
      } on Object {
        // Битый JSON — сводим без точек.
      }
    }
    return null;
  }

  Future<List<String>> artistNamesOf(String trackId) async {
    final query =
        _db.select(_db.trackArtists).join([
            innerJoin(
              _db.artists,
              _db.artists.id.equalsExp(_db.trackArtists.artistId),
            ),
          ])
          ..where(_db.trackArtists.trackId.equals(trackId))
          ..orderBy([OrderingTerm.asc(_db.trackArtists.position)]);

    return (await query.get())
        .map((row) => row.readTable(_db.artists).name)
        .toList();
  }

  /// Пакетное получение имён исполнителей для списка локальных треков.
  Future<Map<String, List<String>>> artistNamesForTracks(
    List<String> trackIds,
  ) async {
    if (trackIds.isEmpty) return const {};
    final out = <String, List<String>>{};
    for (var i = 0; i < trackIds.length; i += 500) {
      final chunk = trackIds.sublist(i, (i + 500).clamp(0, trackIds.length));
      final query =
          _db.select(_db.trackArtists).join([
              innerJoin(
                _db.artists,
                _db.artists.id.equalsExp(_db.trackArtists.artistId),
              ),
            ])
            ..where(_db.trackArtists.trackId.isIn(chunk))
            ..orderBy([OrderingTerm.asc(_db.trackArtists.position)]);
      for (final row in await query.get()) {
        final trackId = row.readTable(_db.trackArtists).trackId;
        final name = row.readTable(_db.artists).name;
        out.putIfAbsent(trackId, () => []).add(name);
      }
    }
    return out;
  }

  /// Локальная строка для удалённого трека, если он уже сводился.
  /// Нужна спискам поиска/чарта, чтобы показать «скачано» ещё до ingest.
  Future<String?> localIdForRemote(RemoteTrackRef ref) async {
    final mapping =
        await (_db.select(_db.remoteIdMappings)..where(
              (t) =>
                  t.source.equals(ref.source.wire) &
                  t.remoteId.equals(ref.remoteId),
            ))
            .getSingleOrNull();
    return mapping?.localTrackId;
  }

  /// Пакетный поиск удалённых id указанного источника по локальным id треков.
  Future<Map<String, String>> remoteIdsOf(
    List<String> localTrackIds,
    SourceId source,
  ) async {
    if (localTrackIds.isEmpty) return const {};
    final out = <String, String>{};
    for (var i = 0; i < localTrackIds.length; i += 500) {
      final chunk = localTrackIds.sublist(
        i,
        (i + 500).clamp(0, localTrackIds.length),
      );
      final rows =
          await (_db.select(_db.remoteIdMappings)..where(
                (t) =>
                    t.source.equals(source.wire) & t.localTrackId.isIn(chunk),
              ))
              .get();
      for (final row in rows) {
        out.putIfAbsent(row.localTrackId, () => row.remoteId);
      }
    }
    return out;
  }

  /// Все известные варианты этого трека по источникам — ровно то, с чем
  /// работает цепочка резервных источников.
  Future<List<SourceTrack>> variantsOf(String localTrackId) async {
    final track = await byId(localTrackId);
    if (track == null) return const [];

    final mappings = await (_db.select(
      _db.remoteIdMappings,
    )..where((t) => t.localTrackId.equals(localTrackId))).get();
    final artists = await artistNamesOf(localTrackId);

    return [
      for (final mapping in mappings)
        SourceTrack(
          ref: RemoteTrackRef(
            SourceId.fromWire(mapping.source),
            mapping.remoteId,
            albumId: mapping.albumRemoteId,
          ),
          title: track.title,
          artists: artists,
          duration: Duration(seconds: track.durationSec),
          album: track.albumId == null
              ? null
              : await _albumTitle(track.albumId!),
          albumRemoteId: mapping.albumRemoteId,
          coverUrl: track.coverUrl,
          isrc: track.isrc,
          explicitFlag: track.explicitFlag,
          lyricsAvailable: track.lyricsAvailable,
        ),
    ];
  }

  /// Все исполнители трека по порядку значимости вместе с удалённым id.
  Future<List<({String name, String remoteId})>> artistsOf(
    String trackId,
  ) async {
    final query =
        _db.select(_db.trackArtists).join([
            innerJoin(
              _db.artists,
              _db.artists.id.equalsExp(_db.trackArtists.artistId),
            ),
          ])
          ..where(_db.trackArtists.trackId.equals(trackId))
          ..orderBy([OrderingTerm.asc(_db.trackArtists.position)]);
    final rows = await query.get();
    return [
      for (final row in rows)
        (
          name: row.readTable(_db.artists).name,
          remoteId: row.readTable(_db.artists).remoteArtistId,
        ),
    ];
  }

  /// Главный исполнитель вместе с удалённым id: по нему открывается
  /// карточка артиста, а не только строка с именем.
  Future<({String name, String remoteId})?> mainArtistOf(
    String trackId,
  ) async => (await artistsOf(trackId)).firstOrNull;

  /// Данные для системного «Поделиться» по локальному id трека: название,
  /// исполнители, числовой id Яндекса с альбомом и `permalink_url` SoundCloud.
  Future<
    ({
      String title,
      List<String> artists,
      String? yandexTrackId,
      String? yandexAlbumId,
      String? soundCloudPermalinkUrl,
    })?
  >
  shareDataOf(String trackId) async {
    final track = await byId(trackId);
    if (track == null) return null;
    final artists = await artistNamesOf(trackId);
    final mappings = await (_db.select(
      _db.remoteIdMappings,
    )..where((t) => t.localTrackId.equals(trackId))).get();
    String? yandexTrackId;
    String? yandexAlbumId;
    String? soundCloudPermalinkUrl;
    for (final mapping in mappings) {
      if (mapping.source == SourceId.yandex.wire) {
        yandexTrackId ??= mapping.remoteId;
        if ((yandexAlbumId == null || yandexAlbumId.isEmpty) &&
            mapping.albumRemoteId != null &&
            mapping.albumRemoteId!.isNotEmpty) {
          yandexAlbumId = mapping.albumRemoteId;
        }
      } else if (mapping.source == SourceId.soundcloud.wire) {
        final raw = mapping.remoteJson;
        if (raw != null && raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map && decoded['permalink_url'] is String) {
              soundCloudPermalinkUrl ??= decoded['permalink_url'] as String;
            }
          } on FormatException {
            // Битый JSON в кэше не мешает поделиться текстом трека.
          }
        }
      }
    }
    return (
      title: track.title,
      artists: artists,
      yandexTrackId: yandexTrackId,
      yandexAlbumId: yandexAlbumId,
      soundCloudPermalinkUrl: soundCloudPermalinkUrl,
    );
  }

  /// Удалённый id альбома из связки с источником — для перехода на альбом.
  Future<String?> albumRemoteIdOf(
    String trackId, {
    SourceId source = SourceId.yandex,
  }) async {
    final mapping =
        await (_db.select(_db.remoteIdMappings)
              ..where(
                (t) =>
                    t.localTrackId.equals(trackId) &
                    t.source.equals(source.wire) &
                    t.albumRemoteId.isNotNull() &
                    t.albumRemoteId.equals('').not(),
              )
              ..limit(1))
            .getSingleOrNull();
    return mapping?.albumRemoteId;
  }

  /// Название альбома трека — нужно для запроса текста в LRCLIB.
  Future<String?> albumTitleOf(String trackId) async {
    final track = await byId(trackId);
    if (track?.albumId == null) return null;
    return _albumTitle(track!.albumId!);
  }

  Future<int?> albumYearOf(String trackId) async {
    final track = await byId(trackId);
    if (track?.albumId == null) return null;
    final album =
        await (_db.select(_db.albums)
              ..where((t) => t.id.equals(track!.albumId!))
              ..limit(1))
            .getSingleOrNull();
    return album?.year;
  }

  Future<String?> _albumTitle(int albumId) async {
    final album =
        await (_db.select(_db.albums)
              ..where((t) => t.id.equals(albumId))
              ..limit(1))
            .getSingleOrNull();
    return album?.title;
  }

  Future<String?> _findFuzzyMatch(SourceTrack track) async {
    final seconds = (track.duration.inMilliseconds / 1000).round();
    final candidates =
        await (_db.select(_db.tracks)
              ..where((t) => t.titleNorm.equals(normalizeTitle(track.title)))
              ..where(
                (t) =>
                    t.durationSec.isBiggerOrEqualValue(seconds - 3) &
                    t.durationSec.isSmallerOrEqualValue(seconds + 3),
              ))
            .get();

    for (final candidate in candidates) {
      final asSource = SourceTrack(
        ref: RemoteTrackRef(track.ref.source, candidate.id),
        title: candidate.title,
        artists: await artistNamesOf(candidate.id),
        duration: Duration(seconds: candidate.durationSec),
      );
      if (isFuzzyMatch(track, asSource)) return candidate.id;
    }
    return null;
  }

  /// JSON короткой ссылки плейлиста: в нём нет ни названия, ни длительности.
  static bool _isShortRefJson(String? raw) {
    if (raw == null) return false;
    try {
      final json = jsonDecode(raw);
      return json is Map &&
          !json.containsKey('title') &&
          !json.containsKey('durationMs');
    } on FormatException {
      return false;
    }
  }

  Future<void> _touch(String localTrackId) =>
      (_db.update(_db.tracks)..where((t) => t.id.equals(localTrackId))).write(
        TracksCompanion(lastSeenAt: Value(DateTime.now())),
      );

  Future<void> _attachMapping(
    SourceTrack track,
    String localTrackId,
    MatchTier tier,
  ) => _db
      .into(_db.remoteIdMappings)
      .insertOnConflictUpdate(
        RemoteIdMappingsCompanion.insert(
          source: track.ref.source.wire,
          // Ключ — id в терминах источника: составной `track-album` Яндекс
          // отвергает на download-info, а эндпоинты принимают именно число.
          remoteId: track.ref.remoteId,
          albumRemoteId: Value(track.albumRemoteId ?? track.ref.albumId),
          localTrackId: localTrackId,
          mappingConfidence: Value(switch (tier) {
            MatchTier.none => 'exact',
            _ => tier.name,
          }),
          remoteJson: Value(track.raw == null ? null : jsonEncode(track.raw)),
          firstSeenAt: Value(DateTime.now()),
          lastSeenAt: Value(DateTime.now()),
        ),
      );

  Future<_Artists> _upsertArtists(SourceTrack track) async {
    final source = track.ref.source;
    final ids = <int>[];

    for (var i = 0; i < track.artists.length; i++) {
      final name = track.artists[i];
      final nameNorm = normalizeArtist(name);
      final rawRemoteId = i < track.artistIds.length
          ? track.artistIds[i].trim()
          : '';
      final remoteArtistId = rawRemoteId.isEmpty ? null : rawRemoteId;
      final cover = i < track.artistCovers.length
          ? track.artistCovers[i]
          : null;

      if (remoteArtistId != null) {
        final bySource =
            await (_db.select(_db.artists)
                  ..where(
                    (t) =>
                        t.source.equals(source.wire) &
                        t.remoteArtistId.equals(remoteArtistId),
                  )
                  ..limit(1))
                .getSingleOrNull();
        if (bySource != null) {
          final updateName =
              name.trim().isNotEmpty &&
              (bySource.name != name || bySource.nameNorm != nameNorm);
          final nextCover = bySource.coverUrl == null && cover != null
              ? cover
              : null;
          if (updateName || nextCover != null) {
            await (_db.update(
              _db.artists,
            )..where((t) => t.id.equals(bySource.id))).write(
              ArtistsCompanion(
                name: updateName ? Value(name) : const Value.absent(),
                nameNorm: updateName ? Value(nameNorm) : const Value.absent(),
                coverUrl: nextCover == null
                    ? const Value.absent()
                    : Value(nextCover),
                updatedAt: Value(DateTime.now()),
              ),
            );
          }
          ids.add(bySource.id);
          continue;
        }
      }

      final byNameCandidates = await (_db.select(
        _db.artists,
      )..where((t) => t.nameNorm.equals(nameNorm))).get();

      if (remoteArtistId == null && byNameCandidates.isNotEmpty) {
        final existing = byNameCandidates.first;
        if (existing.coverUrl == null && cover != null) {
          await (_db.update(
            _db.artists,
          )..where((t) => t.id.equals(existing.id))).write(
            ArtistsCompanion(coverUrl: Value(cover)),
          );
        }
        ids.add(existing.id);
        continue;
      }

      if (remoteArtistId != null) {
        final surrogate =
            byNameCandidates
                .where(
                  (a) =>
                      a.source == source.wire &&
                      a.remoteArtistId.startsWith('name:'),
                )
                .firstOrNull ??
            byNameCandidates
                .where((a) => a.remoteArtistId.startsWith('name:'))
                .firstOrNull;
        if (surrogate != null) {
          final updateName =
              name.trim().isNotEmpty &&
              (surrogate.name != name || surrogate.nameNorm != nameNorm);
          final nextCover = surrogate.coverUrl == null && cover != null
              ? cover
              : null;
          await (_db.update(
            _db.artists,
          )..where((t) => t.id.equals(surrogate.id))).write(
            ArtistsCompanion(
              source: Value(source.wire),
              remoteArtistId: Value(remoteArtistId),
              name: updateName ? Value(name) : const Value.absent(),
              nameNorm: updateName ? Value(nameNorm) : const Value.absent(),
              coverUrl: nextCover == null
                  ? const Value.absent()
                  : Value(nextCover),
              updatedAt: Value(DateTime.now()),
            ),
          );
          ids.add(surrogate.id);
          continue;
        }
      }

      final fallbackRemoteId = remoteArtistId ?? 'name:$nameNorm';
      final id = await _db
          .into(_db.artists)
          .insert(
            ArtistsCompanion.insert(
              name: name,
              nameNorm: nameNorm,
              coverUrl: Value(cover),
              source: source.wire,
              remoteArtistId: fallbackRemoteId,
              updatedAt: Value(DateTime.now()),
            ),
          );
      ids.add(id);
    }

    return _Artists(ids, ids.isEmpty ? null : ids.first);
  }

  Future<int?> _upsertAlbum(SourceTrack track) async {
    final title = track.album?.trim();
    if (title == null || title.isEmpty) return null;

    final sourceWire = track.ref.source.wire;
    final remoteId = track.albumRemoteId;
    final key = remoteId ?? 'title:${title.toLowerCase()}';
    final existing =
        await (_db.select(_db.albums)
              ..where((t) => t.source.equals(sourceWire))
              ..where(
                (t) => remoteId == null
                    ? t.remoteAlbumId.equals(key) | t.title.equals(title)
                    : t.remoteAlbumId.equals(remoteId),
              )
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return existing.id;

    return _db
        .into(_db.albums)
        .insert(
          AlbumsCompanion.insert(
            title: title,
            coverUrl: Value(track.coverUrl),
            source: sourceWire,
            remoteAlbumId: key,
            artistIdsCsv: Value(track.artistIds.join(',')),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}

final class _Artists {
  _Artists(this.ids, this.mainId);

  final List<int> ids;
  final int? mainId;
}
