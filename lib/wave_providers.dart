import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_providers.dart';
import 'core/content/ai_filter.dart';
import 'core/logging/app_logger.dart';
import 'core/sources/source_dto.dart';
import 'core/sources/source_id.dart';
import 'features/player/wave_mix.dart';
import 'sources/soundcloud/soundcloud_source.dart';
import 'sources/yandex/yandex_station.dart';

/// Понятный список жанров вместо серверной выдачи: `/rotor/stations/list`
/// отдаёт 700+ станций вперемешку с колыбельными и детскими подборками.
const _genreOrder = [
  'genre:pop',
  'genre:ruspop',
  'genre:rap',
  'genre:rusrap',
  'genre:rock',
  'genre:rusrock',
  'genre:alternative',
  'genre:indie',
  'genre:electronics',
  'genre:dance',
  'genre:edmgenre',
  'genre:metal',
  'genre:jazz',
  'genre:classical',
  'genre:rnb',
  'genre:soul',
  'genre:funk',
  'genre:disco',
  'genre:reggae',
  'genre:shanson',
  'genre:estrada',
  'genre:folk',
  'genre:soundtrack',
  'genre:animemusic',
  'genre:kpop',
  'genre:phonkgenre',
];

/// Станции волн из Яндекса: `user:onyourwave`, `genre:pop`, …
final waveStationsProvider = FutureProvider<List<WaveStation>>((ref) async {
  final source = ref.watch(yandexSourceProvider);
  if (source == null) return const [];
  // Без готового токена станции не отдаются: ждём вход, а не кэшируем пусто.
  if (!ref.watch(yandexReadyProvider)) return const [];
  await source.warmUp();
  final cover = source.playlistCover(WaveStationIds.coolMusicPlaylist);
  final all = await source.station.stations(limit: 200);
  if (all.isEmpty) {
    throw StateError('wave stations unavailable');
  }
  final byId = {for (final station in all) station.id: station};
  return [
    for (final id in _genreOrder) ?byId[id],
    WaveStation(
      id: WaveStationIds.coolMusic,
      title: 'Крутая музыка',
      iconUrl: await cover,
    ),
  ];
});

/// Выбранная станция — общая для главной и настроек.
class StationController extends Notifier<String> {
  @override
  String build() => WaveStationIds.myVibe;

  void select(String station) => state = station;
}

final stationProvider = NotifierProvider<StationController, String>(
  StationController.new,
);

/// Название выбранной станции. Пустая строка — это «моя волна»: подпись
/// берётся из локализации, потому что у станции нет собственного имени.
final waveStationTitleProvider = Provider<String>((ref) {
  final id = ref.watch(stationProvider);
  if (id == WaveStationIds.myVibe) return '';
  final stations =
      ref.watch(waveStationsProvider).value ?? const <WaveStation>[];
  return stations.where((s) => s.id == id).firstOrNull?.title ?? id;
});

/// Треки текущей волны, уже сведённые в локальные строки.
final waveTracksProvider = FutureProvider<List<WaveTrack>>((ref) async {
  final source = ref.watch(yandexSourceProvider);
  if (source == null) return const [];
  if (!ref.watch(yandexReadyProvider)) return const [];
  final station = ref.watch(stationProvider);
  final services = ref.watch(appServicesProvider);
  final withSoundCloud = ref.watch(
    prefsProvider.select((p) => p.waveSoundCloud),
  );

  await source.warmUp();
  final hideAi = ref.watch(prefsProvider.select((p) => p.hideAiTracks));
  ref.watch(prefsProvider.select((p) => p.remixFilter));
  if (hideAi) await AiFilter.instance.ensureLoaded();
  final snap = ref.read(playbackControllerProvider).snapshot;
  final queued = snap.queue;
  var base = station == WaveStationIds.coolMusic
      ? (List<SourceTrack>.of(
          await source.playlistTracks(WaveStationIds.coolMusicPlaylist),
        )..shuffle())
      : await source.station.waveMany(
          station: station,
          batches: 5,
          target: 25,
          freshSession: true,
        );
  if (base.isEmpty) {
    throw StateError('wave tracks unavailable');
  }
  // Всё, что уже звучало или было пропущено вручную, плюс текущая очередь
  // исключаются и из Яндекс-пачки, и из рекомендаций SoundCloud.
  final heard = await services.db.historyDao.recentlyHeardIds(
    limit: 500,
    minPlayedMs: 10000,
  );
  final recent = {...heard, ...queued};
  final fetched = withSoundCloud && station != WaveStationIds.coolMusic
      ? await _soundCloudWave(ref, base, heardIds: heard, queuedIds: queued)
      : base;
  var tracks = hideAi
      ? [
          for (final track in fetched)
            if (!AiFilter.instance.isAiTrack(track)) track,
        ]
      : fetched;
  var ids = await services.db.tracksDao.ingestAll(tracks);
  var disliked = await services.db.libraryDao.dislikedAmong(ids);
  final diversity = source.station.cachedSettings?.diversity;
  final allowCollection =
      station == WaveStationIds.coolMusic || diversity == 'favorite';
  var downloaded = allowCollection
      ? const <String>{}
      : await services.db.streamsDao.downloadedTrackIds(among: ids);
  var collection = allowCollection
      ? const <String>{}
      : await services.db.libraryDao.inCollectionAmong(ids);
  // Разные remote id (сингл/альбом, копия из SoundCloud) сводятся в один
  // локальный трек, а один исполнитель не занимает всю выдачу.
  var picked = pickWaveIndexes(
    tracks: tracks,
    ids: ids,
    recent: recent,
    disliked: disliked,
    downloaded: downloaded,
    collection: collection,
    minFresh: 6,
    allowCollectionFallback: allowCollection,
  );
  if (!withSoundCloud &&
      station != WaveStationIds.coolMusic &&
      !allowCollection &&
      picked.length < 6) {
    // Коллекция пользователя отсеяла большую часть первой выдачи: добираем
    // ещё пачку в той же сессии ротора, чтобы не подмешивать лайки назад.
    final extra = await source.station.waveMany(
      station: station,
      batches: 3,
      target: 20,
      queueSeed: [for (final t in base) t.ref.remoteId],
      excludeIds: {for (final t in base) t.ref.remoteId},
    );
    if (extra.isNotEmpty) {
      final seenIds = {for (final t in fetched) t.ref.remoteId};
      final combined = [
        ...fetched,
        for (final t in extra)
          if (seenIds.add(t.ref.remoteId)) t,
      ];
      tracks = hideAi
          ? [
              for (final track in combined)
                if (!AiFilter.instance.isAiTrack(track)) track,
            ]
          : combined;
      ids = await services.db.tracksDao.ingestAll(tracks);
      disliked = await services.db.libraryDao.dislikedAmong(ids);
      downloaded = await services.db.streamsDao.downloadedTrackIds(among: ids);
      collection = await services.db.libraryDao.inCollectionAmong(ids);
      picked = pickWaveIndexes(
        tracks: tracks,
        ids: ids,
        recent: recent,
        disliked: disliked,
        downloaded: downloaded,
        collection: collection,
        minFresh: 6,
        allowCollectionFallback: false,
      );
    }
  }
  AppLogger.instance.info(
    'волна $station: получено=${tracks.length} выбрано=${picked.length} '
    '(recent=${recent.length} downloaded=${downloaded.length} '
    'collection=${collection.length})',
  );
  return [
    for (final i in picked)
      WaveTrack(
        localTrackId: ids[i],
        source: tracks[i],
        allowCollection: allowCollection,
      ),
  ];
});

/// Настройки всегда относятся к «Моей волне»: у жанровых станций Яндекс
/// их не сохраняет, а лист настроек больше не переключает станции.
/// AsyncNotifier позволяет менять выбранный режим оптимистично в 0 мс,
/// без мигания старой пилюли на время повторного чтения `/info` (BUG-31).
class WaveSettingsController extends AsyncNotifier<WaveSettings?> {
  @override
  Future<WaveSettings?> build() async {
    final source = ref.watch(yandexSourceProvider);
    if (source == null) return null;
    if (!ref.watch(yandexReadyProvider)) return null;
    await source.warmUp();
    final settings = await source.station.settings(WaveStationIds.myVibe);
    if (settings == null) {
      throw StateError('wave settings unavailable');
    }
    return settings;
  }

  /// Немедленно обновляет видимые настройки до ответа сервера.
  void setOptimistic(WaveSettings? value) {
    ref.read(yandexSourceProvider)?.station.setCachedSettings(value);
    state = AsyncData(value);
  }
}

final waveSettingsProvider =
    AsyncNotifierProvider<WaveSettingsController, WaveSettings?>(
      WaveSettingsController.new,
    );

/// Запуск выбранной волны: берёт треки станции и кладёт их в очередь радио.
/// Общая для главной и баннера в коллекции, чтобы логика старта не дублировалась.
Future<bool> startWave(WidgetRef ref) async {
  // Плеер, станция и флаги берутся до await: виджет (а вместе с ним ref)
  // может исчезнуть, пока грузится пачка треков.
  final controller = ref.read(playbackControllerProvider);
  final station = ref.read(stationProvider);
  final title = ref.read(waveStationTitleProvider);
  final soundCloud = ref.read(prefsProvider).waveSoundCloud;
  try {
    if (ref.read(waveTracksProvider).hasError) {
      ref.invalidate(waveTracksProvider);
    }
    final tracks = await ref.read(waveTracksProvider.future);
    if (tracks.isEmpty) return false;
    unawaited(
      controller.playQueue(
        [for (final track in tracks) track.localTrackId],
        sourceHint: {
          'kind': 'radio',
          'station': station,
          'title': title,
          if (tracks.first.allowCollection) 'allowCollection': true,
          'soundcloud': soundCloud && station != WaveStationIds.coolMusic,
        },
      ),
    );
    return true;
  } on Object {
    if (ref.context.mounted) ref.invalidate(waveTracksProvider);
    return false;
  }
}

/// Режим «SoundCloud»: волна целиком из SoundCloud. Используем недавние
/// понравившиеся или дослушанные треки SoundCloud + добираем затравки по
/// исполнителям из волны Яндекса, исключая уже прослушанное и пропущенное.
/// Если SoundCloud недоступен, остаётся обычная волна, а не пустой экран.
Future<List<SourceTrack>> _soundCloudWave(
  Ref ref,
  List<SourceTrack> base, {
  required Set<String> heardIds,
  required List<String> queuedIds,
}) async {
  final services = ref.read(appServicesProvider);
  final sc = services.registry.byId(SourceId.soundcloud);
  if (sc is! SoundCloudSource) return base;

  final db = services.db;
  final signals = await db.historyDao.recentWaveSignals(limit: 40);
  final uniqueSignalIds = {for (final s in signals) s.localTrackId}.toList();
  final likedSignals = await db.libraryDao.likedAmong(uniqueSignalIds);
  final dislikedSignals = await db.libraryDao.dislikedAmong(uniqueSignalIds);
  final scRemoteIds = await db.tracksDao.remoteIdsOf(
    uniqueSignalIds,
    SourceId.soundcloud,
  );
  final skippedManual = <String>{
    for (final s in signals)
      if (s.skipReason == 'manual' && s.playedMs < 20000) s.localTrackId,
  };

  final seeds = <String>[];
  for (final s in signals) {
    if (dislikedSignals.contains(s.localTrackId) ||
        skippedManual.contains(s.localTrackId)) {
      continue;
    }
    final positive =
        likedSignals.contains(s.localTrackId) ||
        s.completed ||
        s.playedMs >= 60000;
    if (!positive) continue;
    final scId = scRemoteIds[s.localTrackId];
    if (scId != null && !seeds.contains(scId)) seeds.add(scId);
    if (seeds.length == 2) break;
  }

  final artists = <String>[];
  for (final track in base) {
    final artist = track.artists.isEmpty ? '' : track.artists.first.trim();
    if (artist.isNotEmpty && !artists.contains(artist)) artists.add(artist);
    if (artists.length == 4 - seeds.length) break;
  }
  if (artists.isNotEmpty) {
    final fromArtists = await Future.wait([
      for (final artist in artists) sc.seedFor(artist),
    ]);
    for (final id in fromArtists) {
      if (id != null && !seeds.contains(id)) seeds.add(id);
    }
  }
  if (seeds.isEmpty) return base;

  final excludeIds = {
    ...queuedIds.take(30),
    ...skippedManual.take(20),
    ...heardIds.take(40),
  }.toList();
  final excludeTracks = await db.tracksDao.byIdList(excludeIds);
  final excludeArtists = await db.tracksDao.artistNamesForTracks(excludeIds);
  final excludeSongs = <String>{};
  for (final track in excludeTracks) {
    final names = excludeArtists[track.id] ?? const <String>[];
    excludeSongs.addAll(SoundCloudSource.songKeys(track.title, names));
  }

  final tracks = await sc.radio(
    seedIds: seeds,
    target: 24,
    excludeSongs: excludeSongs,
  );
  if (tracks.isEmpty) {
    AppLogger.instance.warn('волна SoundCloud пуста — играет обычная');
    return base;
  }
  AppLogger.instance.info(
    'волна SoundCloud: ${tracks.length} треков от ${seeds.length} затравок '
    '(exclude=${excludeSongs.length})',
  );
  return tracks;
}

final class WaveTrack {
  const WaveTrack({
    required this.localTrackId,
    required this.source,
    this.allowCollection = false,
  });

  final String localTrackId;
  final SourceTrack source;
  final bool allowCollection;
}

class WaveStationIds {
  const WaveStationIds._();

  static const myVibe = 'user:onyourwave';

  /// Плейлист «Моднявая музыка», который владелец называет «Крутая музыка».
  static const coolMusicPlaylist = '1731735008:1002';
  static const coolMusic = 'playlist:$coolMusicPlaylist';
}
