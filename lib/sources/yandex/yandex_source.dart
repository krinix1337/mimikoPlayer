import 'dart:async';
import 'dart:convert';

import '../../core/content/censor_base.dart';
import '../../core/sources/music_source.dart';
import '../../core/sources/source_dto.dart';
import '../../core/sources/source_errors.dart';
import '../../core/sources/source_id.dart';
import '../../core/logging/app_logger.dart';
import '../../core/sources/stream_target.dart';
import '../lyrics/lrclib.dart';
import 'yandex_api.dart';
import 'yandex_auth.dart';
import 'yandex_dto.dart';
import 'yandex_station.dart';
import 'yandex_stream.dart';

export '../../core/sources/source_dto.dart' show AlbumBrief;

/// Я.Музыка как источник: поиск, метаданные, поток, лайки, плейлисты, волна.
class YandexSource implements MusicSource {
  YandexSource({YandexApi? api}) : _api = api ?? YandexApi();

  final YandexApi _api;
  late final YandexStream _stream = YandexStream(_api);
  late final YandexStation station = YandexStation(_api);
  YandexAuth? _auth;

  final StreamController<AuthState> _authChanges =
      StreamController<AuthState>.broadcast();

  @override
  SourceId get id => SourceId.yandex;

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    canSearch: true,
    canStream: true,
    canBrowse: true,
    canImportPlaylist: true,
    canRadio: true,
    canReportPlay: true,
    requiresAuth: true,
  );

  @override
  AuthState get auth => _auth?.state ?? const AuthNeedsDeviceLogin();

  @override
  Stream<AuthState> get authChanges => _authChanges.stream;

  /// Позволяет источнику переживать переподключение авторизации: auth
  /// приходит извне (он же нужен экрану входа).
  void attachAuth(YandexAuth auth) {
    _auth = auth;
    auth.changes.listen((state) {
      if (!_authChanges.isClosed) _authChanges.add(state);
    });
  }

  @override
  Future<void> warmUp() => _auth?.ensureValid() ?? Future<void>.value();

  /// Экран входа работает через источник, а не через auth напрямую: источник
  /// знает, что авторизация у него обязательна.
  Future<DeviceLogin> requestDeviceLogin() async =>
      _requireAuth().startDeviceLogin();

  Future<bool> completeDeviceLogin(DeviceLogin login) =>
      _requireAuth().completeDeviceLogin(login);

  void cancelDeviceLogin() => _auth?.cancelDeviceLogin();

  Future<void> signOut() => _requireAuth().logout();

  YandexAuth _requireAuth() =>
      _auth ?? (throw StateError('YandexSource без YandexAuth'));

  @override
  Future<SearchResult> search(
    String query, {
    int page = 0,
    int pageSize = 50,
  }) async {
    final result = await _api.get('/search', {
      'text': query,
      'type': 'track',
      'page': '$page',
      'page-size': '$pageSize',
    });
    if (!result.isOk) {
      throw result.failure!;
    }

    // Страница поиска лежит в `results`, а не в `items` (проверено живым
    // запросом; донорский клиент читал `items` и потому видел пустой поиск).
    final paging = result.asMap?['tracks'];
    final items = paging is Map ? paging['results'] : null;
    final tracks = YandexDto.tracks(items is List ? items : const []);
    final total = paging is Map ? (paging['total'] as num?)?.toInt() : null;

    return SearchResult(
      tracks: tracks,
      page: page,
      total: total,
      hasMore: total == null
          ? tracks.length >= pageSize
          : (page + 1) * pageSize < total,
    );
  }

  @override
  Future<SourceTrack?> getTrack(RemoteTrackRef ref) async {
    final tracks = await getTracksByIds([ref]);
    return tracks.isEmpty ? null : tracks.first;
  }

  @override
  Future<List<SourceTrack>> getTracksByIds(List<RemoteTrackRef> refs) async {
    if (refs.isEmpty) return const [];
    // Яндекс не принимает композитные id вида `track-album`: только числа,
    // и слишком длинный query режет, поэтому делим запрос по 50 id.
    final out = <SourceTrack>[];
    for (var i = 0; i < refs.length; i += 50) {
      final batch = refs.sublist(i, (i + 50).clamp(0, refs.length));
      final part = await _fetchTrackBatch(batch);
      if (part != null) out.addAll(part);
    }
    return out;
  }

  /// Лайки и «нелюбимое» аккаунта: эндпоинт отдаёт только пары id/albumId,
  /// поэтому метаданные добираются через [getTracksByIds].
  ///
  /// `limit: null` — сколько отдал Я.Музыка: страница `/likes/tracks`
  /// не пагинируется и приносит всю коллекцию целиком (на аккаунте
  /// владельца это 1028 пары), поэтому резать её по умолчанию нельзя.
  /// Сколько лайков пришло в последнем ответе: сравнение с числом
  /// разрезолвленных показывает, потерялись ли треки в пачках.
  int lastLikesExpected = 0;
  bool lastLikesOk = false;

  Future<List<LikedTrack>> likedTracks({int? limit}) async {
    final tracks = await _libraryTracks('likes', limit: limit);
    lastLikesExpected = _lastLibraryExpected;
    lastLikesOk = _lastLibraryOk;
    return tracks;
  }

  /// «Нелюбимое»: тот же формат, что у лайков, только путь `dislikes`.
  Future<List<LikedTrack>> dislikedTracks({int? limit}) async {
    final tracks = await _libraryTracks('dislikes', limit: limit);
    lastDislikesExpected = _lastLibraryExpected;
    lastDislikesOk = _lastLibraryOk;
    return tracks;
  }

  int lastDislikesExpected = 0;
  bool lastDislikesOk = false;
  bool lastAlbumsOk = false;
  int _lastLibraryExpected = 0;
  bool _lastLibraryOk = false;

  Future<List<LikedTrack>> _libraryTracks(String kind, {int? limit}) async {
    _lastLibraryExpected = 0;
    _lastLibraryOk = false;
    final uid = await _ensureUid();
    if (uid == null) return const [];

    final result = await _api.get('/users/$uid/$kind/tracks');
    if (!result.isOk) return const [];
    final library = result.asMap?['library'];
    final pairs = library is Map ? library['tracks'] : null;
    if (pairs is! List) return const [];

    final entries = <(RemoteTrackRef, DateTime?)>[
      for (final pair in (limit == null ? pairs : pairs.take(limit)))
        if (pair is Map && pair['id'] != null)
          (
            RemoteTrackRef(
              SourceId.yandex,
              '${pair['id']}',
              albumId: pair['albumId'] == null ? null : '${pair['albumId']}',
            ),
            DateTime.tryParse('${pair['timestamp']}'),
          ),
    ];

    // Пакет режем: слишком длинный query Яндекс тоже не любит. Дату лайка
    // приклеиваем к треку по remoteId после пакетной загрузки.
    final byId = <String, DateTime?>{};
    final refs = <RemoteTrackRef>[];
    for (final (ref, at) in entries) {
      byId[ref.remoteId] = at;
      refs.add(ref);
    }

    _lastLibraryExpected = refs.length;
    final liked = <LikedTrack>[];
    var allBatchesOk = true;
    for (var i = 0; i < refs.length; i += 50) {
      final chunk = refs.sublist(i, (i + 50).clamp(0, refs.length));
      final batch = await _fetchTrackBatch(chunk);
      if (batch == null) {
        allBatchesOk = false;
        continue;
      }
      for (final track in batch) {
        liked.add(LikedTrack(track, likedAt: byId[track.ref.remoteId]));
      }
    }
    _lastLibraryOk = allBatchesOk;
    return liked;
  }

  /// null — список не получен (нет входа или ошибка сети), а не «пусто».
  Future<List<PlaylistSummary>?> playlists() async {
    final uid = await _ensureUid();
    if (uid == null) return null;

    final result = await _api.get('/users/$uid/playlists/list');
    if (!result.isOk) return null;

    return [
      for (final playlist in result.asList)
        PlaylistSummary(
          remotePlaylistId: '${playlist['kind']}',
          title: '${playlist['title'] ?? 'Без названия'}',
          trackCount: (playlist['trackCount'] as num?)?.toInt(),
          coverUrl:
              YandexDto.coverFrom(playlist['cover']) ??
              YandexDto.coverUrl(playlist['coverUri']),
          isSystem: playlist['type'] != null && '${playlist['type']}' != 'user',
          playlistKind:
              playlist['type'] != null && '${playlist['type']}' != 'user'
              ? 'system'
              : 'user',
        ),
    ];
  }

  /// Плейлисты, которые пользователь лайкнул у других авторов.
  Future<List<PlaylistSummary>?> likedPlaylists() async {
    final uid = await _ensureUid();
    if (uid == null) return null;
    final result = await _api.get('/users/$uid/likes/playlists');
    if (!result.isOk) return null;
    final out = <PlaylistSummary>[];
    for (final item in result.asList) {
      final playlist = item['playlist'];
      if (playlist is! Map) continue;
      final owner = (playlist['owner'] as Map?)?['uid'];
      final kind = playlist['kind'];
      if (owner == null || kind == null) continue;
      out.add(
        PlaylistSummary(
          remotePlaylistId: '$owner:$kind',
          title: (playlist['title'] ?? 'Плейлист').toString(),
          trackCount: (playlist['trackCount'] as num?)?.toInt(),
          coverUrl:
              YandexDto.coverFrom(playlist['cover']) ??
              YandexDto.coverUrl(playlist['coverUri']),
          isSystem: true,
          playlistKind: 'liked',
        ),
      );
    }
    return out;
  }

  @override
  Future<PlaylistSnapshot?> getPlaylist(String remotePlaylistId) async {
    final uid = await _ensureUid();
    if (uid == null) return null;

    // Понравившийся чужой плейлист приходит как «ownerUid:kind»: запрашивать
    // его надо у владельца, а не у себя.
    final parts = remotePlaylistId.split(':');
    final owner = parts.length == 2 ? parts.first : uid;
    final kind = parts.length == 2 ? parts.last : remotePlaylistId;
    final result = await _api.get('/users/$owner/playlists', {'kinds': kind});
    if (!result.isOk) return null;

    final fetched = result.asList.where(
      (item) => item['kind'].toString() == kind,
    );
    final first = fetched.isEmpty ? null : fetched.first;
    if (first == null) return null;

    // `/playlists` отдаёт короткие ссылки `{id, albumId}`, а публичные —
    // полные объекты `{id, track: {...}}`, иногда вперемешку.
    final tracks = await _resolvePlaylistItems(first['tracks']);
    // При сетевом отказе импорт не заменяет локальный плейлист пустотой.
    if (tracks == null) return null;

    final isSystem =
        parts.length == 2 && parts.first != uid
        ? false
        : first['type'] != null && '${first['type']}' != 'user';
    final kindTag = (parts.length == 2 && parts.first != uid)
        ? 'liked'
        : isSystem
        ? 'system'
        : 'user';

    return PlaylistSnapshot(
      remotePlaylistId: remotePlaylistId,
      title: '${first['title'] ?? 'Плейлист'}',
      description: first['description']?.toString(),
      // У пользовательских плейлистов обложки часто нет вовсе — Яндекс
      // рисует мозаику на клиенте. Берём обложку первого трека: карточка
      // перестаёт быть серым квадратом и после импорта не зависит от сети.
      coverUrl:
          YandexDto.coverFrom(first['cover']) ??
          YandexDto.coverUrl(first['coverUri']) ??
          (tracks.isEmpty ? null : tracks.first.coverUrl),
      total: (first['trackCount'] as num?)?.toInt(),
      tracks: tracks,
      kind: kindTag,
    );
  }

  /// Короткие ссылки из смешанного плейлиста (у которых нет вложенного `track`).
  static List<RemoteTrackRef> missingPlaylistRefs(Object? value) => [
    for (final item in (value is List ? value : const <Object>[]))
      if (item is Map && item['track'] is! Map && item['id'] != null)
        RemoteTrackRef(
          SourceId.yandex,
          '${item['id']}',
          albumId: item['albumId'] == null ? null : '${item['albumId']}',
        ),
  ];

  /// Собирает итоговый список треков из вложенных объектов и дозагруженного
  /// батча, сохраняя порядок и повторы исходного плейлиста.
  static List<SourceTrack> assemblePlaylistTracks(
    Object? rawItems,
    Iterable<SourceTrack> resolvedBatch,
  ) {
    final byRemote = {
      for (final track in resolvedBatch) track.ref.remoteId: track,
    };
    final out = <SourceTrack>[];
    for (final item in (rawItems is List ? rawItems : const <Object>[])) {
      if (item is! Map) continue;
      if (item['track'] is Map) {
        out.add(
          YandexDto.track(Map<String, dynamic>.from(item['track'] as Map)),
        );
      } else if (item['id'] != null) {
        final found = byRemote['${item['id']}'];
        if (found != null) out.add(found);
      }
    }
    return out;
  }

  /// Только обложка плейлиста — для карточки станции без выгрузки всех треков.
  Future<String?> playlistCover(String remotePlaylistId) async {
    final uid = await _ensureUid();
    if (uid == null) return null;
    final parts = remotePlaylistId.split(':');
    final owner = parts.length == 2 ? parts.first : uid;
    final kind = parts.length == 2 ? parts.last : remotePlaylistId;
    final result = await _api.get('/users/$owner/playlists', {'kinds': kind});
    if (!result.isOk) return null;
    final first = result.asList
        .where((item) => item['kind'].toString() == kind)
        .firstOrNull;
    if (first == null) return null;
    return YandexDto.coverFrom(first['cover']) ??
        YandexDto.coverUrl(first['coverUri']);
  }

  /// Треки плейлиста без импорта в коллекцию: нужны станции «Крутая музыка».
  Future<List<SourceTrack>> playlistTracks(String remotePlaylistId) async =>
      (await getPlaylist(remotePlaylistId))?.tracks ?? const [];

  /// Короткие ссылки из ответа `/playlists`: `{timestamp, id, albumId}`.
  static List<RemoteTrackRef> playlistTrackRefs(Object? value) => [
    for (final item in (value is List ? value : const <Object>[]))
      if (item is Map && item['id'] != null)
        RemoteTrackRef(
          SourceId.yandex,
          '${item['id']}',
          albumId: item['albumId'] == null ? null : '${item['albumId']}',
        ),
  ];

  /// Восстанавливает порядок и повторы плейлиста по загруженным трекам:
  /// батч `/tracks` дедуплицирует ответ, а плейлист — нет.
  static List<SourceTrack> orderPlaylistTracks(
    List<RemoteTrackRef> refs,
    Iterable<SourceTrack> full,
  ) {
    final byRemote = {for (final track in full) track.ref.remoteId: track};
    return [for (final ref in refs) ?byRemote[ref.remoteId]];
  }

  Future<List<SourceTrack>?> _resolvePlaylistItems(Object? rawItems) async {
    if (rawItems is! List || rawItems.isEmpty) return const [];
    final missing = missingPlaylistRefs(rawItems);
    if (missing.isEmpty) {
      return assemblePlaylistTracks(rawItems, const []);
    }

    // Тот же размер пачки, что у лайков: длинный query Яндекс не любит.
    final batches = <List<RemoteTrackRef>>[
      for (var i = 0; i < missing.length; i += 50)
        missing.sublist(i, (i + 50).clamp(0, missing.length)),
    ];
    final full = <SourceTrack>[];
    // Пачки идут последовательно: залп из десятка запросов Яндекс режет.
    // Одну неудачную пачку повторяем, прежде чем отдать null.
    for (final batch in batches) {
      var part = await _fetchTrackBatch(batch);
      part ??= await _fetchTrackBatch(batch);
      if (part == null) {
        AppLogger.instance.warn('плейлист: полные треки не загрузились');
        return null;
      }
      full.addAll(part);
    }
    final ordered = assemblePlaylistTracks(rawItems, full);
    final rawCount = rawItems.whereType<Map>().length;
    if (ordered.length != rawCount) {
      AppLogger.instance.warn(
        'плейлист: разрешилось ${ordered.length} из $rawCount треков '
        '(вероятно, удалены из каталога)',
      );
    }
    return ordered;
  }

  Future<List<SourceTrack>?> _fetchTrackBatch(
    List<RemoteTrackRef> batch,
  ) async {
    final result = await _api.get('/tracks', {
      'track-ids': [for (final ref in batch) ref.remoteId].join(','),
    });
    if (!result.isOk) return null;
    return YandexDto.tracks(result.data);
  }

  /// Карточка исполнителя: фото, счётчики, популярные треки и альбомы
  /// приходят одним запросом `brief-info`.
  Future<ArtistBrief?> artist(String artistId) async {
    final result = await _api.get('/artists/$artistId/brief-info');
    if (!result.isOk) return null;
    final data = result.asMap;
    if (data == null) return null;

    final artist = data['artist'];
    if (artist is! Map) return null;
    final counts = artist['counts'];

    return ArtistBrief(
      remoteId: artistId,
      name: '${artist['name'] ?? ''}',
      coverUrl:
          YandexDto.coverFrom(artist['cover'], size: '1000x1000') ??
          YandexDto.coverUrl(artist['ogImage'], size: '1000x1000'),
      trackCount: counts is Map ? (counts['tracks'] as num?)?.toInt() : null,
      albumCount: counts is Map
          ? (counts['directAlbums'] as num?)?.toInt()
          : null,
      listeners: (data['stats'] as Map?)?['lastMonthListeners'] as num?,
      popular: YandexDto.tracks(data['popularTracks']),
      albums: [
        for (final item in (data['albums'] as List? ?? const []))
          if (item is Map)
            AlbumBrief(
              remoteId: '${item['id']}',
              title: '${item['title'] ?? ''}',
              coverUrl:
                  YandexDto.coverFrom(item['cover']) ??
                  YandexDto.coverUrl(item['coverUri']),
              year: (item['year'] as num?)?.toInt(),
              trackCount: (item['trackCount'] as num?)?.toInt(),
            ),
      ],
    );
  }

  /// Полный список треков артиста, а не только популярная пятёрка из
  /// `brief-info`. Яндекс отдаёт его постранично.
  Future<List<SourceTrack>> artistTracks(
    String artistId, {
    int page = 0,
    int pageSize = 100,
  }) async {
    final result = await _api.get('/artists/$artistId/tracks', {
      'page': page,
      'page-size': pageSize,
    });
    if (!result.isOk) return const [];
    return YandexDto.tracks(result.asMap?['tracks']);
  }

  /// Полная дискография артиста. В `brief-info` приходит только несколько
  /// альбомов, а здесь — все прямые альбомы.
  Future<List<AlbumBrief>> artistAlbums(
    String artistId, {
    int page = 0,
    int pageSize = 100,
  }) async {
    final result = await _api.get('/artists/$artistId/direct-albums', {
      'page': page,
      'page-size': pageSize,
    });
    if (!result.isOk) return const [];
    final items = result.asMap?['albums'];
    return [
      for (final item in (items as List? ?? const []))
        if (item is Map)
          AlbumBrief(
            remoteId: '${item['id']}',
            title: '${item['title'] ?? ''}',
            coverUrl:
                YandexDto.coverFrom(item['cover']) ??
                YandexDto.coverUrl(item['coverUri']),
            year: (item['year'] as num?)?.toInt(),
            trackCount: (item['trackCount'] as num?)?.toInt(),
          ),
    ];
  }

  /// Чарт Яндекса: позиция + трек. Полный чарт (100 позиций) отдаёт
  /// `/landing3/chart/russia`; блок `landing3?blocks=chart` — только топ-10.
  Future<List<ChartEntry>> chart() async {
    final result = await _api.get('/landing3/chart/russia');
    if (!result.isOk) return const [];
    return parseChart(result.asMap);
  }

  /// Разбор ответа чарта отдельно от сети: структура вложенная, и её проще
  /// держать под тестом, чем ловить регрессию на живом аккаунте.
  static List<ChartEntry> parseChart(Map<String, dynamic>? result) {
    final chart = result?['chart'];
    final items = chart is Map ? chart['tracks'] : null;
    if (items is! List) return const [];

    final entries = <ChartEntry>[];
    for (final item in items) {
      if (item is! Map || item['track'] is! Map) continue;
      entries.add(
        ChartEntry(
          position:
              ((item['chart'] as Map?)?['position'] as num?)?.toInt() ??
              entries.length + 1,
          track: YandexDto.track(
            Map<String, dynamic>.from(item['track'] as Map),
          ),
        ),
      );
    }
    return entries;
  }

  /// Обычный текст из supplement-ответа (без таймкодов).
  Future<Lyrics?> lyrics(String trackId) async {
    if (!_hasAuth && _auth != null) await warmUp();
    if (!_hasAuth) return null;
    final result = await _api.supplement(trackId);
    if (!result.isOk) return null;
    final parsed = parseSupplement(result.data);
    if (parsed != null) {
      AppLogger.instance.info('текст: yandex supplement $trackId');
    }
    return parsed;
  }

  static Lyrics? parseSupplement(Object? data) {
    if (data is! Map) return null;
    final lyrics = data['lyrics'];
    final text = switch (lyrics) {
      Map() =>
        (lyrics['fullLyrics'] ?? lyrics['lyrics'] ?? lyrics['text'])
            ?.toString(),
      String() => lyrics,
      _ => null,
    };
    if (text == null || text.trim().isEmpty) return null;
    return Lyrics.fromPlain(text);
  }

  /// Новинки лендинга Яндекса. Лендинг отдаёт только id — детали добираем
  /// одним пакетным запросом, чтобы не дёргать альбомы по одному.
  Future<List<AlbumBrief>> newReleases({int limit = 10}) async {
    final landing = await _api.get('/landing3/new-releases');
    if (!landing.isOk) return const [];
    final raw = landing.asMap?['newReleases'];
    if (raw is! List) return const [];
    final ids = [
      for (final item in raw.take(limit))
        if (item != null) '$item',
    ];
    if (ids.isEmpty) return const [];

    final albums = await _api.get('/albums', {'album-ids': ids.join(',')});
    if (!albums.isOk) return const [];
    return [
      for (final item in albums.asList)
        AlbumBrief(
          remoteId: '${item['id'] ?? ''}',
          title: '${item['title'] ?? ''}',
          artists: [
            for (final artist in (item['artists'] as List? ?? const []))
              if (artist is Map) '${artist['name'] ?? ''}',
          ],
          artistIds: [
            for (final artist in (item['artists'] as List? ?? const []))
              if (artist is Map) '${artist['id'] ?? ''}',
          ],
          coverUrl:
              YandexDto.coverFrom(item['cover'], size: '400x400') ??
              YandexDto.coverUrl(item['coverUri'], size: '400x400'),
          year: (item['year'] as num?)?.toInt(),
          trackCount: (item['trackCount'] as num?)?.toInt(),
        ),
    ];
  }

  /// Альбом целиком: метаданные и треки в порядке диска.
  Future<AlbumSnapshot?> album(String albumId) async {
    final result = await _api.get('/albums/$albumId/with-tracks');
    if (!result.isOk) return null;
    final data = result.asMap;
    if (data == null) return null;

    final parsedTracks = YandexDto.tracks(
      data['volumes'] is List
          ? [
              for (final volume in data['volumes'] as List)
                if (volume is List) ...volume,
            ]
          : data['tracks'],
    );
    final resolvedCover =
        YandexDto.coverFrom(data['cover'], size: '1000x1000') ??
        YandexDto.coverUrl(data['coverUri'], size: '1000x1000') ??
        YandexDto.coverUrl(data['ogImage'], size: '1000x1000') ??
        (parsedTracks.isEmpty ? null : parsedTracks.first.coverUrl);

    return AlbumSnapshot(
      remoteId: albumId,
      title: '${data['title'] ?? ''}',
      coverUrl: resolvedCover,
      year: (data['year'] as num?)?.toInt(),
      artists: [
        for (final item in (data['artists'] as List? ?? const []))
          if (item is Map) '${item['name'] ?? ''}',
      ],
      artistIds: [
        for (final item in (data['artists'] as List? ?? const []))
          if (item is Map) '${item['id'] ?? ''}',
      ],
      tracks: parsedTracks,
    );
  }

  @override
  Future<StreamResult> resolveStream(
    SourceTrack track, {
    Quality preferred = Quality.auto,
  }) async {
    if (track.ref.source != id) {
      return StreamFailed(
        SourceFailure(source: id, reason: SourceFailReason.notInCatalog),
      );
    }
    // База FckCensorData: незацензуренная версия важнее того, что отдаёт
    // Яндекс, и не требует его токена. Проверка ссылки кэшируется. Стоит до
    // гейта available: снятый с публикации трек тоже может иметь файл в базе.
    if (CensorBase.instance.enabled) {
      final replacement = await CensorBase.instance.replacementFor(
        track.ref.remoteId,
      );
      if (replacement != null) {
        return StreamReady(
          target: StreamUrl(
            url: Uri.parse(replacement),
            expiresAt: DateTime.now().add(const Duration(days: 3650)),
            cacheKey: track.ref.remoteId,
          ),
          source: id,
          quality: preferred,
          codec: 'mp3',
          ttlHint: const Duration(days: 3650),
        );
      }
    }

    if (!track.available) {
      return StreamFailed(
        SourceFailure(
          source: id,
          reason: SourceFailReason.unavailable,
          message: 'трек снят с публикации',
        ),
      );
    }

    if (!_hasAuth && _auth != null) {
      await warmUp();
    }
    if (!_hasAuth) {
      return StreamFailed(
        SourceFailure(source: id, reason: SourceFailReason.authRequired),
      );
    }

    await warmUp();
    var result = await _stream.resolve(
      track.ref.remoteId,
      source: id,
      preferred: preferred,
    );

    if (result case StreamFailed(:final failure)
        when failure.reason == SourceFailReason.authExpired && _auth != null) {
      final refreshed = await _auth!.refreshAfterUnauthorized();
      if (refreshed) {
        result = await _stream.resolve(
          track.ref.remoteId,
          source: id,
          preferred: preferred,
        );
      }
    }

    // 403 с пометкой not-allowed у Я.Музыки означает «нужен Плюс», а не «нет
    // доступа к аккаунту».
    if (result case StreamFailed(:final failure)
        when failure.reason == SourceFailReason.geoBlocked &&
            failure.message != null) {
      if (failure.message!.contains('not-allowed')) {
        return StreamFailed(
          SourceFailure(
            source: id,
            reason: SourceFailReason.needsPlus,
            httpStatus: failure.httpStatus,
          ),
        );
      }
    }
    return result;
  }

  /// Фиксирует запуск радио-станции для корректной привязки последующих событий.
  Future<void> reportRadioStarted(String station) async {
    if (station.isEmpty || station.startsWith('playlist:')) return;
    final result = await this.station.radioStarted(station: station);
    if (!result.isOk) {
      AppLogger.instance.warn(
        'rotor radioStarted ($station) не принят: '
        '${result.failure?.reason.name} http=${result.failure?.httpStatus}',
      );
    } else {
      AppLogger.instance.info('rotor radioStarted: station=$station');
    }
  }

  @override
  Future<void> reportPlaybackEvent(
    SourceTrack track,
    PlaybackEventType type,
    Duration played, {
    String? station,
  }) async {
    // Обычные плейлисты и альбомы не должны уходить в `user:onyourwave`, чтобы
    // не искажать обучение волны чужим контекстом.
    if (station == null || station.isEmpty) return;
    final result = await this.station.feedback(
      trackId: track.ref.remoteId,
      type: type,
      played: played,
      station: station,
    );
    if (!result.isOk) {
      // Без этого «Моя волна» молча перестаёт учиться, а воспроизведение
      // продолжает работать и ничего не показывает.
      AppLogger.instance.warn(
        'rotor feedback ${type.wire} не принят ($station/${track.ref.remoteId}): '
        '${result.failure?.reason.name} http=${result.failure?.httpStatus}',
      );
    } else {
      AppLogger.instance.info(
        'rotor feedback: ${type.wire} track=${track.ref.remoteId} '
        'played=${played.inSeconds}s station=$station',
      );
    }
  }

  /// Добавить трек в свой плейлист. Правка идёт через `change` с diff, и
  /// сервер принимает её только с актуальной revision - поэтому сначала
  /// читаем плейлист (заодно узнаём позицию вставки: в конец).
  Future<bool> addTrackToPlaylist({
    required String kind,
    required String trackId,
    required String albumId,
  }) async {
    final uid = await _ensureUid();
    if (uid == null) return false;

    final current = await _api.get('/users/$uid/playlists', {'kinds': kind});
    if (!current.isOk) return false;
    final fetched = current.asList.where(
      (item) => item['kind'].toString() == kind,
    );
    final first = fetched.isEmpty ? null : fetched.first;
    if (first == null) return false;

    final revision = (first['revision'] as num?)?.toInt() ?? 1;
    final tracks = first['tracks'];
    final at =
        (first['trackCount'] as num?)?.toInt() ??
        (tracks is List ? tracks.length : 0);
    final diff = jsonEncode([
      {
        'op': 'insert',
        'at': at,
        'tracks': [
          {'id': trackId, 'album_id': albumId},
        ],
      },
    ]);

    final result = await _api.post(
      '/users/$uid/playlists/$kind/change',
      body: {'kind': kind, 'revision': revision, 'diff': diff},
      form: true,
    );
    if (!result.isOk) {
      AppLogger.instance.warn(
        'добавление в плейлист не принято: ${result.failure?.reason.name} '
        'http=${result.failure?.httpStatus}',
      );
    }
    return result.isOk;
  }

  /// Понравившиеся альбомы аккаунта: эндпоинт может отдавать как полные
  /// объекты `{album: {...}, timestamp}`, так и облегчённый список `{id}`.
  Future<List<AlbumBrief>?> likedAlbums() async {
    lastAlbumsOk = false;
    final uid = await _ensureUid();
    if (uid == null) return null;

    final result = await _api.get('/users/$uid/likes/albums');
    if (!result.isOk) return null;

    final rawItems = result.asList;
    final parsed = <({String id, AlbumBrief? brief})>[];
    final missingIds = <String>[];

    for (final item in rawItems) {
      final raw = item['album'] is Map ? item['album'] as Map : item;
      final id = raw['id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      final title = raw['title']?.toString().trim() ?? '';
      if (title.isEmpty) {
        parsed.add((id: id, brief: null));
        missingIds.add(id);
      } else {
        parsed.add((id: id, brief: _albumBriefFromMap(raw)));
      }
    }

    final resolved = <String, AlbumBrief>{};
    var allBatchesOk = true;
    for (var i = 0; i < missingIds.length; i += 50) {
      final chunk = missingIds.sublist(i, (i + 50).clamp(0, missingIds.length));
      final batch = await _api.get('/albums', {'album-ids': chunk.join(',')});
      if (!batch.isOk) {
        allBatchesOk = false;
        continue;
      }
      for (final item in batch.asList) {
        final brief = _albumBriefFromMap(item);
        if (brief.remoteId.isNotEmpty) {
          resolved[brief.remoteId] = brief;
        }
      }
    }

    lastAlbumsOk = allBatchesOk;
    return [
      for (final entry in parsed)
        if (entry.brief != null)
          entry.brief!
        else
          ?resolved[entry.id],
    ];
  }

  /// Ставит или снимает лайк альбому на сервере Яндекса.
  Future<bool> setAlbumLiked(String albumId, bool liked) async {
    final uid = await _ensureUid();
    if (uid == null) return false;
    final action = liked ? 'add-multiple' : 'remove';
    final result = await _api.post(
      '/users/$uid/likes/albums/$action',
      body: {'album-ids': albumId},
      form: true,
    );
    if (!result.isOk) {
      AppLogger.instance.warn(
        'яндекс likes/albums/$action не принят: '
        '${result.failure?.reason.name} http=${result.failure?.httpStatus}',
      );
    }
    return result.isOk;
  }

  static AlbumBrief _albumBriefFromMap(
    Map<dynamic, dynamic> item, {
    String size = '400x400',
  }) => AlbumBrief(
    remoteId: '${item['id'] ?? ''}',
    title: '${item['title'] ?? ''}',
    artists: [
      for (final artist in (item['artists'] as List? ?? const []))
        if (artist is Map) '${artist['name'] ?? ''}',
    ],
    artistIds: [
      for (final artist in (item['artists'] as List? ?? const []))
        if (artist is Map) '${artist['id'] ?? ''}',
    ],
    coverUrl:
        YandexDto.coverFrom(item['cover'], size: size) ??
        YandexDto.coverUrl(item['coverUri'], size: size) ??
        YandexDto.coverUrl(item['ogImage'], size: size),
    year: (item['year'] as num?)?.toInt(),
    trackCount: (item['trackCount'] as num?)?.toInt(),
  );

  /// Ставит отметку «нравится» (1), «не рекомендовать» (-1) или снимает её
  /// (0). Яндекс сам убирает противоположную отметку, но для предсказуемого
  /// состояния локальной базы сначала снимаем её явно.
  ///
  /// [previous] — какая отметка стояла до этого: при снятии успехом считается
  /// именно снятие той отметки, что была. Раньше хватало любого из двух
  /// запросов, и удачное снятие несуществующего дизлайка выдавало провалившееся
  /// снятие лайка за успех — трек оставался в Яндексе и возвращался при
  /// синхронизации.
  Future<bool> setTrackFeedback(
    String trackId,
    int state, {
    int previous = 0,
  }) async {
    final uid = await _ensureUid();
    if (uid == null) return false;

    Future<bool> send(String kind, String action) async {
      final result = await _api.post(
        '/users/$uid/$kind/tracks/$action',
        body: {'track-ids': trackId},
        form: true,
      );
      if (!result.isOk) {
        AppLogger.instance.warn(
          'яндекс $kind/$action не принят: ${result.failure?.reason.name} '
          'http=${result.failure?.httpStatus} ${result.failure?.message ?? ''}',
        );
      }
      return result.isOk;
    }

    switch (state) {
      case 1:
        await send('dislikes', 'remove');
        return send('likes', 'add-multiple');
      case -1:
        await send('likes', 'remove');
        return send('dislikes', 'add-multiple');
      default:
        final like = await send('likes', 'remove');
        final dislike = await send('dislikes', 'remove');
        return switch (previous) {
          1 => like,
          -1 => dislike,
          _ => like && dislike,
        };
    }
  }

  /// Создаёт пустой плейлист на сервере и возвращает его `kind`.
  Future<String?> createPlaylist({
    required String title,
    String visibility = 'public',
  }) async {
    final uid = await _ensureUid();
    if (uid == null) return null;
    final result = await _api.post(
      '/users/$uid/playlists/create',
      body: {'title': title, 'visibility': visibility},
      form: true,
    );
    if (!result.isOk) return null;
    final kind = result.asMap?['kind'];
    return kind == null ? null : '$kind';
  }

  /// Артисты и альбомы одним запросом `type=all`; треки на экране поиска
  /// приходят из общего каскада, поэтому здесь они не дублируются.
  Future<SearchSections> searchSections(String query, {int limit = 6}) async {
    if (query.trim().isEmpty) return const SearchSections();
    final result = await _api.get('/search', {
      'text': query,
      'type': 'all',
      'page': '0',
      'page-size': '$limit',
    });
    if (!result.isOk) return const SearchSections();
    final data = result.asMap;

    List<Map<String, dynamic>> section(String key) {
      final block = data?[key];
      final results = block is Map ? block['results'] : null;
      return [
        for (final item in (results is List ? results : const []))
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    }

    return SearchSections(
      artists: [
        for (final item in section('artists').take(limit))
          SearchArtistHit(
            remoteId: '${item['id']}',
            name: '${item['name'] ?? ''}',
            coverUrl:
                YandexDto.coverFrom(item['cover'], size: '400x400') ??
                YandexDto.coverUrl(item['ogImage'], size: '400x400'),
            trackCount: (item['counts'] as Map?)?['tracks'] as num?,
          ),
      ],
      albums: [
        for (final item in section('albums').take(limit))
          AlbumBrief(
            remoteId: '${item['id']}',
            title: '${item['title'] ?? ''}',
            artists: [
              for (final artist in (item['artists'] as List? ?? const []))
                if (artist is Map) '${artist['name'] ?? ''}',
            ],
            artistIds: [
              for (final artist in (item['artists'] as List? ?? const []))
                if (artist is Map) '${artist['id'] ?? ''}',
            ],
            coverUrl:
                YandexDto.coverFrom(item['cover']) ??
                YandexDto.coverUrl(item['coverUri']),
            year: (item['year'] as num?)?.toInt(),
            trackCount: (item['trackCount'] as num?)?.toInt(),
          ),
      ],
    );
  }

  @override
  Future<void> dispose() async {
    await _authChanges.close();
  }

  /// Тoken живёт в api; auth нужен, чтобы его продлить. Без auth источник
  /// всё равно может отдавать поток валидным токеном.
  bool get _hasAuth => _api.hasToken || (_auth?.hasUsableToken ?? false);

  Future<String?> _ensureUid() async {
    if (_auth != null) await warmUp();
    return auth is AuthReady ? (auth as AuthReady).uid : null;
  }
}

final class PlaylistSummary {
  const PlaylistSummary({
    required this.remotePlaylistId,
    required this.title,
    this.trackCount,
    this.coverUrl,
    this.isSystem = false,
    this.playlistKind = 'user',
  });

  final String remotePlaylistId;
  final String title;
  final int? trackCount;
  final String? coverUrl;
  final bool isSystem;

  /// Классификация для разделов коллекции: `user`, `liked`, `system`.
  final String playlistKind;
}

/// Трек из лайков вместе с настоящей датой лайка: порядок коллекции должен
/// совпадать с Яндексом, а не с временем импорта.
final class LikedTrack {
  const LikedTrack(this.track, {this.likedAt});

  final SourceTrack track;
  final DateTime? likedAt;
}

final class SearchArtistHit {
  const SearchArtistHit({
    required this.remoteId,
    required this.name,
    this.coverUrl,
    this.trackCount,
  });

  final String remoteId;
  final String name;
  final String? coverUrl;
  final num? trackCount;
}

final class SearchSections {
  const SearchSections({this.artists = const [], this.albums = const []});

  final List<SearchArtistHit> artists;
  final List<AlbumBrief> albums;

  bool get isEmpty => artists.isEmpty && albums.isEmpty;
}

final class ArtistBrief {
  const ArtistBrief({
    required this.remoteId,
    required this.name,
    required this.popular,
    required this.albums,
    this.coverUrl,
    this.trackCount,
    this.albumCount,
    this.listeners,
  });

  final String remoteId;
  final String name;
  final String? coverUrl;
  final int? trackCount;
  final int? albumCount;
  final num? listeners;
  final List<SourceTrack> popular;
  final List<AlbumBrief> albums;
}

final class AlbumSnapshot {
  const AlbumSnapshot({
    required this.remoteId,
    required this.title,
    required this.artists,
    required this.tracks,
    this.artistIds = const [],
    this.coverUrl,
    this.year,
  });

  final String remoteId;
  final String title;
  final String? coverUrl;
  final int? year;
  final List<String> artists;
  final List<String> artistIds;
  final List<SourceTrack> tracks;
}

final class ChartEntry {
  const ChartEntry({required this.position, required this.track});

  final int position;
  final SourceTrack track;
}
