import '../../core/logging/app_logger.dart';
import '../../core/sources/source_dto.dart';
import 'yandex_api.dart';
import 'yandex_dto.dart';

/// «Моя волна» и отчёты о прослушивании (rotor).
class YandexStation {
  YandexStation(this._api);

  static const defaultStation = 'user:onyourwave';

  final YandexApi _api;
  final Map<String, String> _sessionIds = {};
  final Map<String, String> _batchIds = {};
  final Map<String, List<String>> _sessionHistory = {};
  final Map<String, ({String sessionId, String? batchId})> _trackSessions = {};

  void _clearSession(String station) {
    _sessionIds.remove(station);
    _sessionHistory.remove(station);
  }

  void _recordSessionHistory(
    String station,
    List<SourceTrack> tracks, {
    bool reset = false,
  }) {
    final list = reset
        ? (_sessionHistory[station] = <String>[])
        : _sessionHistory.putIfAbsent(station, () => <String>[]);
    final seen = list.toSet();
    for (final track in tracks) {
      final id = track.ref.remoteId;
      if (id.isNotEmpty && seen.add(id)) list.add(id);
    }
    if (list.length > 120) {
      list.removeRange(0, list.length - 120);
    }
  }

  void _rememberBatch(
    String station,
    String? batchId,
    List<SourceTrack> tracks, {
    String? sessionId,
  }) {
    if (batchId != null && batchId.isNotEmpty) {
      _batchIds[station] = batchId;
    }
    if (sessionId == null || sessionId.isEmpty) return;
    _sessionIds[station] = sessionId;
    for (final track in tracks) {
      _trackSessions['$station:${track.ref.remoteId}'] = (
        sessionId: sessionId,
        batchId: batchId,
      );
    }
    while (_trackSessions.length > 600) {
      _trackSessions.remove(_trackSessions.keys.first);
    }
  }

  /// Станции волн: `genre:pop`, `user:onyourwave` и т.д.
  Future<List<WaveStation>> stations({int limit = 40}) async {
    final result = await _api.get('/rotor/stations/list');
    if (!result.isOk) return const [];

    final found = <WaveStation>[];
    for (final item in result.asList) {
      final station = item['station'];
      if (station is! Map) continue;
      final id = station['id'];
      if (id is! Map) continue;
      final type = '${id['type'] ?? ''}';
      final tag = '${id['tag'] ?? ''}';
      if (type.isEmpty || tag.isEmpty) continue;

      final name = station['name']?.toString();
      final rawIcon = (station['icon'] as Map?)?['imageUrl']?.toString();
      found.add(
        WaveStation(
          id: '$type:$tag',
          title: (name == null || name.isEmpty) ? tag : name,
          iconUrl: normalizeStationIconUrl(rawIcon),
        ),
      );
      if (found.length >= limit) break;
    }
    return found;
  }

  WaveSettings? _cachedSettings;

  /// Последние известные настройки «Моей волны» (обновляются из `/info`,
  /// оптимистичного сброса и `saveSettings`), чтобы `startWave` и волна читали
  /// `diversity` синхронно без лишнего сетевого запроса.
  WaveSettings? get cachedSettings => _cachedSettings;

  void setCachedSettings(WaveSettings? value) => _cachedSettings = value;

  /// Текущие настройки станции. Старый `/settings` отдаёт mood/energy,
  /// которыми новый клиент уже не пользуется — читаем `settings2` из info.
  Future<WaveSettings?> settings(String station) async {
    final result = await _api.get('/rotor/station/$station/info');
    if (!result.isOk) return null;
    final stations = result.asList;
    if (stations.isEmpty) return null;
    final parsed = parseSettings2(stations.first['settings2']);
    if (station == defaultStation && parsed != null) {
      _cachedSettings = parsed;
    }
    return parsed;
  }

  static WaveSettings? parseSettings2(Object? raw) {
    if (raw is! Map) return null;
    return WaveSettings(
      moodEnergy: '${raw['moodEnergy'] ?? 'all'}',
      diversity: '${raw['diversity'] ?? 'default'}',
      language: '${raw['language'] ?? 'any'}',
    );
  }

  static Map<String, Object?> settingsBody(WaveSettings settings) => {
    'moodEnergy': settings.moodEnergy,
    'diversity': settings.diversity,
    'language': settings.language,
    'type': 'rotor',
  };

  /// Меняет настройки «Моей волны». У жанровых станций эндпоинт отвечает
  /// «ok», но значения не сохраняет, поэтому UI показывает их только для
  /// личной волны.
  Future<bool> saveSettings(String station, WaveSettings settings) async {
    if (station == defaultStation) _cachedSettings = settings;
    return (await _api.post(
      '/rotor/station/$station/settings3',
      body: settingsBody(settings),
    )).isOk;
  }

  static List<SourceTrack> _parseSequence(Object? sequence) {
    if (sequence is! List) return const [];
    return [
      for (final item in sequence)
        if (item is Map && item['track'] is Map)
          YandexDto.track(Map<String, dynamic>.from(item['track'] as Map)),
    ];
  }

  static List<String> _tailIds(List<String> ids, [int limit = 50]) {
    final deduped = <String>[];
    final seen = <String>{};
    for (var i = ids.length - 1; i >= 0 && deduped.length < limit; i--) {
      final id = ids[i];
      if (id.isNotEmpty && seen.add(id)) deduped.add(id);
    }
    return deduped.reversed.toList();
  }

  Future<List<SourceTrack>?> _startSession(String station) async {
    final result = await _api.post(
      '/rotor/session/new',
      body: {
        'seeds': [station],
        'includeTracksInResponse': true,
      },
    );
    if (!result.isOk) {
      AppLogger.instance.warn(
        'rotor session new $station failed: '
        'status=${result.failure?.httpStatus} ${result.failure?.message ?? ''}',
      );
      return null;
    }
    final map = result.asMap;
    final sessionId = map?['radioSessionId']?.toString();
    final tracks = _parseSequence(map?['sequence']);
    if (sessionId == null || sessionId.isEmpty || tracks.isEmpty) {
      return null;
    }
    final batchId = map?['batchId']?.toString();
    _rememberBatch(station, batchId, tracks, sessionId: sessionId);
    _recordSessionHistory(station, tracks, reset: true);
    AppLogger.instance.info(
      'rotor session new: station=$station session=$sessionId '
      'tracks=${tracks.length} batchId=$batchId',
    );
    return tracks;
  }

  Future<List<SourceTrack>?> _sessionTracks(
    String station,
    String sessionId,
    List<String> queue,
  ) async {
    final payloadQueue = _tailIds(queue);
    final result = await _api.post(
      '/rotor/session/$sessionId/tracks',
      body: {'queue': payloadQueue},
    );
    if (!result.isOk) {
      final status = result.failure?.httpStatus;
      AppLogger.instance.warn(
        'rotor session tracks $station ($sessionId) failed: '
        'status=$status ${result.failure?.message ?? ''}',
      );
      if (status == 400 || status == 404 || status == 410 || status == 422) {
        _clearSession(station);
      }
      return null;
    }
    final map = result.asMap;
    final tracks = _parseSequence(map?['sequence']);
    if (tracks.isEmpty) return const [];
    final batchId = map?['batchId']?.toString();
    _rememberBatch(station, batchId, tracks, sessionId: sessionId);
    _recordSessionHistory(station, tracks);
    AppLogger.instance.info(
      'rotor session tracks: station=$station session=$sessionId '
      'queue=${payloadQueue.length} tracks=${tracks.length} batchId=$batchId',
    );
    return tracks;
  }

  /// [queue] — id последнего трека в очереди: ротор отдаёт продолжение
  /// после него, а не стартовую пачку заново.
  Future<List<SourceTrack>> wave({
    String station = defaultStation,
    String? queue,
  }) async {
    final result = await _api.get('/rotor/station/$station/tracks', {
      'queue': queue ?? '1',
    });
    if (!result.isOk) return const [];

    final batchId = result.asMap?['batchId']?.toString();
    final tracks = _parseSequence(result.asMap?['sequence']);
    _rememberBatch(station, batchId, tracks);
    if (tracks.isEmpty && result.asMap?['sequence'] is! List) return const [];
    AppLogger.instance.info(
      'rotor wave: station=$station queue=${queue ?? "1"} '
      'tracks=${tracks.length} batchId=$batchId',
    );
    return tracks;
  }

  /// Забирает несколько пачек волны. Для живых станций использует сессионный
  /// API (`/rotor/session/new` + `/tracks`), который не зацикливается на
  /// повторных треках при сдвиге `queue`; если сервер или тест отвечает только
  /// по старому `/rotor/station/.../tracks`, падает в него без потери выдачи.
  Future<List<SourceTrack>> waveMany({
    String station = defaultStation,
    int batches = 5,
    int target = 24,
    String? queue,
    bool freshSession = false,
    List<String> queueSeed = const [],
    Set<String> excludeIds = const {},
  }) async {
    final seen = <String>{...excludeIds};
    final tracks = <SourceTrack>[];

    if (freshSession) _clearSession(station);

    final trySession =
        !station.startsWith('playlist:') &&
        (freshSession || _sessionIds[station] != null || queue == null);

    int collect(List<SourceTrack> batch, List<String> history) {
      var added = 0;
      for (final track in batch) {
        final remoteId = track.ref.remoteId;
        if (history.isEmpty || history.last != remoteId) {
          history.add(remoteId);
        }
        if (!seen.add(remoteId)) continue;
        tracks.add(track);
        added++;
        if (tracks.length >= target) break;
      }
      return added;
    }

    if (trySession) {
      // Передаём не только хвост текущей очереди, но и всё, что ротор уже
      // выдал в этой сессии (включая треки, отсеянные фильтром коллекции),
      // иначе на следующей докачке сервер присылает те же отфильтрованные треки.
      final history = _tailIds([
        ...?_sessionHistory[station],
        ...queueSeed,
        if (queue != null && queue.isNotEmpty) queue,
      ]);
      var sessionId = _sessionIds[station];
      var remainingBatches = batches;
      var reopened = false;
      if (sessionId == null) {
        reopened = true;
        final first = await _startSession(station);
        sessionId = _sessionIds[station];
        if (first != null && first.isNotEmpty && sessionId != null) {
          remainingBatches--;
          collect(first, history);
          if (tracks.length >= target) return tracks;
        }
      }
      for (var i = 0; i < remainingBatches && tracks.length < target; i++) {
        final activeId = sessionId;
        if (activeId == null) break;
        var batch = await _sessionTracks(station, activeId, history);
        var added = batch == null || batch.isEmpty
            ? 0
            : collect(batch, history);
        if (added == 0 && tracks.isEmpty && !reopened) {
          // Сессия истекла, вернула ошибку или зациклилась на уже стоящих в
          // очереди треках: переоткрываем свежую сессию один раз.
          reopened = true;
          _clearSession(station);
          batch = await _startSession(station);
          sessionId = _sessionIds[station];
          if (batch != null && batch.isNotEmpty && sessionId != null) {
            added = collect(batch, history);
          }
        }
        if (tracks.length >= target) return tracks;
        if (batch == null || batch.isEmpty || sessionId == null || added == 0) {
          break;
        }
      }
      if (tracks.isNotEmpty) return tracks;
    }

    var cursor = queue;
    var retriedFreshLegacy = false;
    for (var i = 0; i < batches && tracks.length < target; i++) {
      final batch = await wave(station: station, queue: cursor);
      if (batch.isEmpty) break;
      var added = 0;
      for (final track in batch) {
        if (!seen.add(track.ref.remoteId)) continue;
        tracks.add(track);
        added++;
        if (tracks.length >= target) return tracks;
      }
      final nextCursor = batch.last.ref.remoteId;
      if (added == 0) {
        if (nextCursor != cursor) {
          cursor = nextCursor;
          continue;
        }
        if (tracks.isEmpty && cursor != null && !retriedFreshLegacy) {
          retriedFreshLegacy = true;
          cursor = null;
          continue;
        }
        break;
      }
      cursor = nextCursor;
    }
    return tracks;
  }

  /// Сообщает ротору о запуске волны, чтобы сервер открыл свежую сессию.
  Future<YandexResponse> radioStarted({String station = defaultStation}) =>
      feedback(
        trackId: '',
        type: PlaybackEventType.radioStarted,
        played: Duration.zero,
        station: station,
      );

  /// Типы и тело совпадают с официальным клиентом: без точного `batchId` /
  /// `radioSessionId` волна перестаёт подстраиваться под лайки и пропуски.
  Future<YandexResponse> feedback({
    required String trackId,
    required PlaybackEventType type,
    required Duration played,
    String station = defaultStation,
  }) async {
    final meta = type == PlaybackEventType.radioStarted
        ? null
        : _trackSessions['$station:$trackId'];
    final sessionId = meta?.sessionId ?? _sessionIds[station];
    final batchId = meta?.batchId ?? _batchIds[station];
    final timestamp = DateTime.now().toUtc().toIso8601String();

    if (sessionId != null && !station.startsWith('playlist:')) {
      final event = type == PlaybackEventType.radioStarted
          ? <String, Object?>{
              'type': type.wire,
              'from': 'mobile-home-rup_onyourwave-default',
              'timestamp': timestamp,
            }
          : <String, Object?>{
              'type': type.wire,
              'trackId': trackId,
              'totalPlayedSeconds': played.inSeconds,
              'timestamp': timestamp,
            };
      final sessionResult = await _api.post(
        '/rotor/session/$sessionId/feedback',
        body: <String, Object?>{
          if (batchId != null && batchId.isNotEmpty) 'batchId': batchId,
          'event': event,
        },
      );
      final status = sessionResult.failure?.httpStatus;
      if (sessionResult.isOk || (status != 404 && status != 410)) {
        return sessionResult;
      }
      _sessionIds.remove(station);
    }

    final body = type == PlaybackEventType.radioStarted
        ? <String, Object?>{
            'type': type.wire,
            'from': 'mobile-home-rup_onyourwave-default',
            'timestamp': timestamp,
          }
        : <String, Object?>{
            'type': type.wire,
            'entity': 'track',
            'trackId': trackId,
            'totalPlayedSeconds': played.inSeconds,
            'timestamp': timestamp,
          };
    return _api.post(
      '/rotor/station/$station/feedback',
      query: batchId == null ? null : {'batch-id': batchId},
      body: body,
    );
  }
}

/// Приводит ссылку иконки станции Яндекса к пригодному виду или отбрасывает SVG,
/// которые растровый декодер не рисует (тогда плитка покажет векторную иконку).
String? normalizeStationIconUrl(String? raw) {
  if (raw == null) return null;
  var value = raw.trim();
  if (value.isEmpty) return null;
  if (value.startsWith('//')) {
    value = 'https:$value';
  } else if (!value.startsWith('http://') && !value.startsWith('https://')) {
    value = 'https://$value';
  }
  final cleanPath = Uri.tryParse(value)?.path.toLowerCase() ?? value.toLowerCase();
  if (cleanPath.endsWith('.svg')) return null;
  if (value.endsWith('/%%')) {
    value = '${value.substring(0, value.length - 2)}200x200';
  } else if (value.contains('%%')) {
    value = value.replaceAll('%%', '200x200');
  }
  return value;
}

final class WaveStation {
  const WaveStation({required this.id, required this.title, this.iconUrl});

  final String id;
  final String title;
  final String? iconUrl;
}

final class WaveSettings {
  const WaveSettings({
    this.moodEnergy = 'all',
    this.diversity = 'default',
    this.language = 'any',
  });

  /// `active`, `fun`, `calm`, `sad`, `all`.
  final String moodEnergy;

  /// `favorite`, `discover`, `popular`, `default`.
  final String diversity;

  /// `russian`, `not-russian`, `without-words`, `any`.
  final String language;

  static const List<String> moodEnergyValues = [
    'active',
    'fun',
    'calm',
    'sad',
    'all',
  ];

  static const List<String> diversityValues = [
    'favorite',
    'discover',
    'popular',
    'default',
  ];

  static const List<String> languageValues = [
    'russian',
    'not-russian',
    'without-words',
    'any',
  ];

  WaveSettings copyWith({
    String? moodEnergy,
    String? diversity,
    String? language,
  }) => WaveSettings(
    moodEnergy: moodEnergy ?? this.moodEnergy,
    diversity: diversity ?? this.diversity,
    language: language ?? this.language,
  );
}
