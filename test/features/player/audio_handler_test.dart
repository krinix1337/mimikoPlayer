import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/queue_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/sources/music_source.dart';
import 'package:phoneyandex/core/sources/registry.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_errors.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/features/player/audio_handler.dart';

class _FakeAudioPlayer implements AudioPlayer {
  _FakeAudioPlayer();

  final _playerStateController = StreamController<PlayerState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _sequenceController = StreamController<SequenceState>.broadcast();
  final _errorController = StreamController<PlayerException>.broadcast();
  final _eventController = StreamController<PlaybackEvent>.broadcast();

  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(minutes: 3);
  double _volume = 1.0;

  int stopCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int seekCalls = 0;
  bool throwOnSetVolume = false;
  String? loadedSource;

  @override
  bool get playing => _playing;

  @override
  ProcessingState get processingState => _processingState;

  @override
  Duration get position => _position;

  @override
  Duration get bufferedPosition => _position + const Duration(seconds: 30);

  @override
  Duration? get duration => _duration;

  @override
  double get volume => _volume;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<SequenceState> get sequenceStateStream => _sequenceController.stream;

  @override
  Stream<PlayerException> get errorStream => _errorController.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _eventController.stream;

  void _emitState() {
    if (!_playerStateController.isClosed) {
      _playerStateController.add(PlayerState(_playing, _processingState));
    }
  }

  void emitPosition(Duration pos) {
    _position = pos;
    if (!_positionController.isClosed) _positionController.add(pos);
  }

  void emitError(Object err) {
    if (!_errorController.isClosed) {
      _errorController.addError(err);
    }
  }

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    loadedSource = url;
    _processingState = ProcessingState.ready;
    _position = initialPosition ?? Duration.zero;
    _emitState();
    return _duration;
  }

  @override
  Future<Duration?> setFilePath(
    String filePath, {
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    loadedSource = filePath;
    _processingState = ProcessingState.ready;
    _position = initialPosition ?? Duration.zero;
    _emitState();
    return _duration;
  }

  @override
  Future<void> play() async {
    playCalls++;
    _playing = true;
    _emitState();
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _playing = false;
    _emitState();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playing = false;
    _processingState = ProcessingState.idle;
    loadedSource = null;
    _emitState();
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekCalls++;
    _position = position ?? Duration.zero;
    if (!_positionController.isClosed) _positionController.add(_position);
  }

  @override
  Future<void> setVolume(double volume) async {
    if (throwOnSetVolume) throw StateError('disposed player');
    _volume = volume;
  }

  @override
  Future<void> dispose() async {
    await _playerStateController.close();
    await _positionController.close();
    await _durationController.close();
    await _sequenceController.close();
    await _errorController.close();
    await _eventController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConfigurableSource implements MusicSource {
  _ConfigurableSource(this.handler);

  final Future<StreamResult> Function(SourceTrack track) handler;

  @override
  SourceId get id => SourceId.yandex;

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(canStream: true, canSearch: true);

  @override
  AuthState get auth => AuthReady(
    uid: '1',
    login: 'test',
    hasPlus: true,
    accessTokenExpiresAt: DateTime(2100),
  );

  @override
  Stream<AuthState> get authChanges => const Stream<AuthState>.empty();

  @override
  Future<void> warmUp() async {}

  @override
  Future<StreamResult> resolveStream(
    SourceTrack track, {
    Quality preferred = Quality.auto,
  }) => handler(track);

  @override
  Future<SearchResult> search(
    String query, {
    int page = 0,
    int pageSize = 50,
  }) async => const SearchResult(tracks: [], page: 0);

  @override
  Future<SourceTrack?> getTrack(RemoteTrackRef ref) async => null;

  @override
  Future<List<SourceTrack>> getTracksByIds(List<RemoteTrackRef> refs) async =>
      const [];

  @override
  Future<PlaylistSnapshot?> getPlaylist(String remotePlaylistId) async => null;

  @override
  Future<void> reportPlaybackEvent(
    SourceTrack track,
    PlaybackEventType type,
    Duration played, {
    String? station,
  }) async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late _FakeAudioPlayer fakePlayer;
  late Future<StreamResult> Function(SourceTrack) resolveHandler;
  late MusicBackgroundAudioHandler handler;

  Future<List<String>> seedTracks(int count) async {
    final ids = <String>[];
    for (var i = 1; i <= count; i++) {
      final res = await db.tracksDao.ingest(
        SourceTrack(
          ref: RemoteTrackRef(SourceId.yandex, '$i'),
          title: 'Трек $i',
          artists: ['Артист $i'],
          duration: const Duration(minutes: 3),
        ),
      );
      ids.add(res.localTrackId);
    }
    return ids;
  }

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    fakePlayer = _FakeAudioPlayer();
    resolveHandler = (track) async => StreamReady(
      target: StreamUrl(
        url: Uri.parse('https://example.com/${track.ref.remoteId}.mp3'),
        expiresAt: DateTime(2100),
      ),
      source: SourceId.yandex,
      quality: Quality.high,
    );
    final registry = SourceRegistry([
      _ConfigurableSource((track) => resolveHandler(track)),
    ]);
    final services = AppServices.forTesting(db: db, registry: registry)
      ..fadeEnabled = false
      ..crossfadeSeconds = 0;
    handler = MusicBackgroundAudioHandler(
      services,
      playerFactory: (_) => fakePlayer,
      restoreOnStart: false,
    );
  });

  tearDown(() async {
    await handler.dispose();
    await db.close();
  });

  test(
    'после maxConsecutivePlaybackFailures плеер сбрасывается в idle, и play() не запускает старый трек (BUG-09)',
    () async {
      final ids = await seedTracks(3);
      await handler.playQueue(ids, startIndex: 0);
      expect(fakePlayer.loadedSource, 'https://example.com/1.mp3');
      expect(fakePlayer.playCalls, 1);

      resolveHandler = (_) async => const StreamFailed(
        SourceFailure(
          source: SourceId.yandex,
          reason: SourceFailReason.network,
        ),
      );

      await handler.skipNext();
      expect(fakePlayer.stopCalls, 1);
      expect(fakePlayer.processingState, ProcessingState.idle);
      expect(fakePlayer.loadedSource, isNull);
      expect(handler.snapshot.playing, isFalse);
      expect(fakePlayer.playCalls, 1);

      // Сбрасываем негативный кэш отказа для трека 3 перед ручным повтором play().
      await db.delete(db.trackFailures).go();
      var resolves = 0;
      resolveHandler = (track) async {
        resolves++;
        return StreamReady(
          target: StreamUrl(
            url: Uri.parse('https://example.com/${track.ref.remoteId}.mp3'),
            expiresAt: DateTime(2100),
          ),
          source: SourceId.yandex,
          quality: Quality.high,
        );
      };

      await handler.play();
      expect(resolves, 1);
      expect(fakePlayer.loadedSource, 'https://example.com/3.mp3');
      expect(fakePlayer.playCalls, 2);
    },
  );

  test(
    'пауза во время резолва не даёт _playCurrent() запустить воспроизведение после await (BUG-10)',
    () async {
      final ids = await seedTracks(1);
      final gate = Completer<void>();
      resolveHandler = (track) async {
        await gate.future;
        return StreamReady(
          target: StreamUrl(
            url: Uri.parse('https://example.com/${track.ref.remoteId}.mp3'),
            expiresAt: DateTime(2100),
          ),
          source: SourceId.yandex,
          quality: Quality.high,
        );
      };

      final playFuture = handler.playQueue(ids);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await handler.pause();
      gate.complete();
      await playFuture;

      expect(fakePlayer.playCalls, 0);
      expect(handler.snapshot.playing, isFalse);
      expect(fakePlayer.playing, isFalse);
    },
  );

  test(
    'seek в idle обновляет позицию и _emitServiceState; очистка очереди сохраняется в БД (BUG-12)',
    () async {
      final ids = await seedTracks(1);
      await handler.playQueue(ids);
      await handler.pause();
      // Сброс в idle имитирует холодный старт / pause watchdog.
      await fakePlayer.stop();

      await handler.seek(const Duration(seconds: 42));
      expect(handler.snapshot.position, const Duration(seconds: 42));
      expect(
        handler.playbackState.value.updatePosition,
        const Duration(seconds: 42),
      );

      await handler.removeQueueItemAt(0);
      final saved = await db.queueDao.load(QueueDao.kindPlayer);
      expect(saved, isNotNull);
      expect(QueueDao.itemsOf(saved!), isEmpty);
    },
  );

  test(
    'успешная перевалидация сбрасывает баннер ошибки (clearIssue=true, BUG-10)',
    () async {
      final ids = await seedTracks(1);
      await handler.playQueue(ids);
      expect(handler.snapshot.issue, isNull);

      fakePlayer.emitError(StateError('403 expired'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handler.snapshot.issue, isNull);
      expect(fakePlayer.loadedSource, 'https://example.com/1.mp3');
    },
  );

  test(
    'кроссфейд устойчив к ошибке old.setVolume и доводит новый плеер до громкости 1.0 (BUG-11)',
    () async {
      await handler.dispose();
      final players = <_FakeAudioPlayer>[];
      final registry = SourceRegistry([
        _ConfigurableSource((track) => resolveHandler(track)),
      ]);
      final services = AppServices.forTesting(db: db, registry: registry)
        ..fadeEnabled = true
        ..crossfadeSeconds = 1;
      handler = MusicBackgroundAudioHandler(
        services,
        playerFactory: (_) {
          final p = _FakeAudioPlayer().._duration = const Duration(seconds: 10);
          players.add(p);
          return p;
        },
        restoreOnStart: false,
      );

      final ids = await seedTracks(2);
      await handler.playQueue(ids, startIndex: 0);
      players.first.throwOnSetVolume = true;
      // Триггерим _maybeCrossfade ближе к концу трека (duration=10s, crossfade=1s).
      players.first.emitPosition(const Duration(seconds: 9));
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(players.length, greaterThanOrEqualTo(2));
      expect(players[1].loadedSource, 'https://example.com/2.mp3');
      expect(players[1].volume, closeTo(1.0, 0.05));
    },
  );
}
