import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/home/ui/home_screen.dart';
import 'package:phoneyandex/features/library/library_actions.dart';
import 'package:phoneyandex/features/library/ui/collection_detail.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/mini_player.dart';
import 'package:phoneyandex/features/player/ui/player_screen.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/yandex/yandex_api.dart';
import 'package:phoneyandex/sources/yandex/yandex_auth.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/sources/yandex/yandex_station.dart';
import 'package:phoneyandex/theme/app_motion.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/theme/surface.dart';
import 'package:phoneyandex/wave_providers.dart';
import 'package:phoneyandex/widgets/fab_menu.dart';
import 'package:phoneyandex/widgets/track_cover.dart';
import 'package:phoneyandex/widgets/track_tile.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => onFetch(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object data, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );

class _FakePlayback implements PlaybackController {
  _FakePlayback(this._snapshot);

  final _stream = StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snapshot;
  int dropCalls = 0;
  int stopCalls = 0;
  int playQueueCalls = 0;
  int skipNextCalls = 0;
  int skipPrevCalls = 0;
  Future<void>? playQueueGate;

  @override
  Stream<PlayerSnapshot> get snapshots => _stream.stream;

  @override
  PlayerSnapshot get snapshot => _snapshot;

  void emit(PlayerSnapshot next) {
    _snapshot = next;
    if (!_stream.isClosed) _stream.add(next);
  }

  Future<void> dispose() => _stream.close();

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async {
    playQueueCalls++;
    if (playQueueGate case final gate?) await gate;
  }

  @override
  Future<void> togglePlay() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> skipNext() async {
    skipNextCalls++;
  }

  @override
  Future<void> skipPrevious() async {
    skipPrevCalls++;
  }

  @override
  Future<void> skipToIndex(int displayIndex) async {}

  @override
  Future<void> setRepeat(PlaybackRepeat value) async {}

  @override
  Future<void> setShuffle(PlaybackShuffle value) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> sleepAfter(Duration? delay) async {}

  @override
  Future<void> enqueue(String localTrackId) async {}

  @override
  Future<void> playNext(String localTrackId) async {}

  @override
  Future<void> refreshLikedState() async {}

  @override
  Future<void> dropCurrent() async {
    dropCalls++;
  }

  @override
  Future<void> loadMoreRadio() async {}
}

class _FixedPrefs extends PrefsController {
  _FixedPrefs(this._initial);

  final Prefs _initial;

  @override
  Prefs build() => _initial;

  @override
  Future<void> setWaveSoundCloud(bool value) async {
    state = state.copyWith(waveSoundCloud: value);
  }
}

Widget _app(Widget child) => MotionScope(
  motion: const Motion(prefs: Prefs()),
  child: MaterialApp(
    locale: const Locale('ru'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: AppTheme.build(Brightness.dark, const Prefs()),
    home: Scaffold(body: child),
  ),
);

void main() {
  test('BUG-32: NowPlaying.matchesRemote распознаёт все варианты трека', () {
    const now = NowPlaying(
      localTrackId: 't_1',
      title: 'Песня',
      artist: 'Артист',
      variants: [
        RemoteTrackRef(SourceId.yandex, '111'),
        RemoteTrackRef(SourceId.soundcloud, 'sc_222'),
      ],
    );
    expect(now.matchesRemote(const RemoteTrackRef(SourceId.yandex, '111')), isTrue);
    expect(now.matchesRemote(const RemoteTrackRef(SourceId.soundcloud, 'sc_222')), isTrue);
    expect(now.matchesRemote(const RemoteTrackRef(SourceId.yandex, '999')), isFalse);
  });

  testWidgets('BUG-26: MiniPlayer скрывается и появляется без ошибок вёрстки', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final services = AppServices.forTesting(db: db);
    addTearDown(services.dispose);
    final playback = _FakePlayback(
      const PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't_1',
          title: 'Трек 1',
          artist: 'Исполнитель',
        ),
        queue: ['t_1'],
        index: 0,
      ),
    );
    addTearDown(playback.dispose);

    Widget wrap(bool hidden) => ProviderScope(
      overrides: [
        appServicesProvider.overrideWithValue(services),
        prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
        playbackControllerProvider.overrideWithValue(playback),
        playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
      ],
      child: _app(MiniPlayer(hidden: hidden)),
    );

    await tester.pumpWidget(wrap(false));
    await tester.pump();
    expect(find.text('Трек 1'), findsOneWidget);

    await tester.pumpWidget(wrap(true));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Трек 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BUG-27: дизлайк срабатывает мгновенно в БД до ответа Яндекса', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final stalledNetwork = Completer<ResponseBody>();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.music.yandex.net'))
      ..httpClientAdapter = _StubAdapter((opts) {
        if (opts.path.contains('/dislikes/')) return stalledNetwork.future;
        return Future.value(_jsonBody({'result': 'ok'}));
      });
    final api = YandexApi(token: 'tok', dio: dio);
    await db.authDao.save(
      provider: YandexAuth.provider,
      accessToken: 'tok',
      refreshToken: 'ref',
      expiresAtEpochMs: DateTime.now()
          .add(const Duration(hours: 2))
          .millisecondsSinceEpoch,
      uid: '42',
      login: 'user',
    );
    final auth = YandexAuth(db.authDao, api);
    final yandex = YandexSource(api: api)..attachAuth(auth);
    final services = AppServices.forTesting(
      db: db,
      yandexApi: api,
      yandexAuth: auth,
      yandex: yandex,
    );
    addTearDown(() async {
      if (!stalledNetwork.isCompleted) {
        stalledNetwork.complete(_jsonBody({'result': 'ok'}));
      }
      await yandex.dispose();
      await auth.dispose();
      await services.dispose();
    });

    final one = await db.tracksDao.ingest(
      const SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '777'),
        title: 'Сразу дизлайк',
        artists: ['Артист'],
        duration: Duration(minutes: 3),
      ),
    );
    final actions = LibraryActions(services);
    final prev = await actions.setFeedbackLocal(one.localTrackId, 1);
    expect(prev, 0);
    expect(await db.libraryDao.likeState(one.localTrackId), 1);

    final playback = _FakePlayback(
      PlayerSnapshot(
        current: NowPlaying(
          localTrackId: one.localTrackId,
          title: 'Сразу дизлайк',
          artist: 'Артист',
        ),
        queue: [one.localTrackId],
        index: 0,
        duration: const Duration(minutes: 3),
      ),
    );
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
        ],
        child: _app(const PlayerScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.byIcon(Icons.thumb_down_alt_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    // Пока сеть «висит», БД уже обновлена, dropCurrent вызван, SnackBar показан.
    expect(await db.libraryDao.likeState(one.localTrackId), -1);
    expect(playback.dropCalls, 1);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('BUG-30: меню FAB на экране плейлистов содержит импорт Яндекса и по ссылке', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final services = AppServices.forTesting(db: db);
    addTearDown(services.dispose);
    final playback = _FakePlayback(const PlayerSnapshot());
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
          yandexAuthStateProvider.overrideWithValue(
            AsyncData(
              AuthReady(
                uid: '1',
                login: 'u',
                hasPlus: true,
                accessTokenExpiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            ),
          ),
          playlistsProvider.overrideWith((ref) async => const []),
        ],
        child: _app(const PlaylistsScreen()),
      ),
    );
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byType(FabMenu),
        matching: find.byIcon(Icons.add_rounded),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Импортировать плейлисты из Яндекса'), findsOneWidget);
    expect(find.text('Импорт по ссылке'), findsOneWidget);
  });

  testWidgets('BUG-31: крестик на пилюле волны сбрасывает режим за 0 мс до ответа сервера', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final settingsCompleter = Completer<ResponseBody>();
    final dio = Dio(BaseOptions(baseUrl: 'https://api.music.yandex.net'))
      ..httpClientAdapter = _StubAdapter((opts) {
        if (opts.path.contains('/settings3')) return settingsCompleter.future;
        return Future.value(_jsonBody({'result': 'ok'}));
      });
    final api = YandexApi(token: 'tok', dio: dio);
    final auth = YandexAuth(db.authDao, api);
    final yandex = YandexSource(api: api)..attachAuth(auth);
    final services = AppServices.forTesting(
      db: db,
      yandexApi: api,
      yandexAuth: auth,
      yandex: yandex,
    );
    addTearDown(() async {
      if (!settingsCompleter.isCompleted) {
        settingsCompleter.complete(_jsonBody({'result': 'ok'}));
      }
      await yandex.dispose();
      await auth.dispose();
      await services.dispose();
    });
    final playback = _FakePlayback(const PlayerSnapshot());
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          yandexSourceProvider.overrideWithValue(yandex),
          yandexReadyProvider.overrideWithValue(true),
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          prefsProvider.overrideWith(
            () => _FixedPrefs(const Prefs(waveSoundCloud: false)),
          ),
          waveTracksProvider.overrideWith((ref) async => const []),
          waveSettingsProvider.overrideWith(
            () => _FixedWaveSettings(const WaveSettings(diversity: 'popular')),
          ),
        ],
        child: _app(const HomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Популярное'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();

    // Пилюля «Популярное» исчезает синхронно без ожидания settings3.
    expect(find.text('Популярное'), findsNothing);
    expect(find.text('Моя волна'), findsOneWidget);

    settingsCompleter.complete(_jsonBody({'result': 'ok'}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('BUG-32: PlayingCoverBadge рисует PlayingDot только у активного трека', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Column(
          children: [
            PlayingCoverBadge(playing: true, child: SizedBox(width: 48, height: 48)),
            PlayingCoverBadge(playing: false, child: SizedBox(width: 48, height: 48)),
          ],
        ),
      ),
    );
    expect(find.byType(PlayingDot), findsOneWidget);
  });

  testWidgets('startWave возвращает true сразу, не дожидаясь буфера playQueue', (
    tester,
  ) async {
    final stalledAudio = Completer<void>();
    final playback = _FakePlayback(const PlayerSnapshot())
      ..playQueueGate = stalledAudio.future;
    addTearDown(() {
      if (!stalledAudio.isCompleted) stalledAudio.complete();
      return playback.dispose();
    });

    WidgetRef? capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
          waveTracksProvider.overrideWith(
            (ref) async => [
              const WaveTrack(
                localTrackId: 't_1',
                source: SourceTrack(
                  ref: RemoteTrackRef(SourceId.yandex, '1'),
                  title: 'Track 1',
                  artists: ['Artist'],
                  duration: Duration(minutes: 3),
                ),
              ),
            ],
          ),
        ],
        child: _app(
          Consumer(
            builder: (context, ref, _) {
              capturedRef = ref;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final ok = await startWave(capturedRef!);
    expect(ok, isTrue);
    expect(playback.playQueueCalls, 1);
    stalledAudio.complete();
    await tester.pump();
  });

  testWidgets('MiniPlayer рисует лайк, Play/Pause, встроенный прогресс и листает свайпом', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final services = AppServices.forTesting(db: db);
    addTearDown(services.dispose);
    final playback = _FakePlayback(
      const PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't_mini',
          title: 'Тестовый трек',
          artist: 'Артист',
        ),
        queue: ['t_mini'],
        index: 0,
        playing: true,
        liked: false,
        position: Duration(seconds: 45),
        duration: Duration(seconds: 90),
      ),
    );
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
        ],
        child: _app(const MiniPlayer()),
      ),
    );
    await tester.pump();

    expect(find.text('Тестовый трек'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    // Свайп влево переключает следующий трек, вправо — предыдущий.
    await tester.fling(
      find.byKey(const ValueKey('pill')),
      const Offset(-180, 0),
      900,
    );
    await tester.pump();
    expect(playback.skipNextCalls, 1);

    await tester.fling(
      find.byKey(const ValueKey('pill')),
      const Offset(180, 0),
      900,
    );
    await tester.pump();
    expect(playback.skipPrevCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MiniPlayer: интерактивный свайп сдвигает соседний трек и доводит переключение', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final services = AppServices.forTesting(db: db);
    addTearDown(services.dispose);
    final playback = _FakePlayback(
      const PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't_2',
          title: 'Текущий трек',
          artist: 'Исполнитель 2',
        ),
        queue: ['t_1', 't_2', 't_3'],
        index: 1,
      ),
    );
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appServicesProvider.overrideWithValue(services),
          prefsProvider.overrideWith(() => _FixedPrefs(const Prefs())),
          playbackControllerProvider.overrideWithValue(playback),
          playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          trackPreviewProvider('t_1').overrideWith(
            (ref) async => const NowPlaying(
              localTrackId: 't_1',
              title: 'Предыдущий трек',
              artist: 'Исполнитель 1',
            ),
          ),
          trackPreviewProvider('t_3').overrideWith(
            (ref) async => const NowPlaying(
              localTrackId: 't_3',
              title: 'Следующий трек',
              artist: 'Исполнитель 3',
            ),
          ),
        ],
        child: _app(const MiniPlayer()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Текущий трек'), findsOneWidget);
    final initialX = tester.getTopLeft(find.text('Текущий трек')).dx;

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('pill'))),
    );
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-90, 0));
    await tester.pump();

    // В середине свайпа оба трека видны рядом: текущий уехал влево, следующий въезжает справа.
    expect(find.text('Текущий трек'), findsOneWidget);
    expect(find.text('Следующий трек'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Текущий трек')).dx,
      lessThan(initialX - 80),
    );
    expect(
      tester.getTopLeft(find.text('Следующий трек')).dx,
      greaterThan(tester.getTopLeft(find.text('Текущий трек')).dx),
    );

    // Отпускаем дальше порога — доводчик плавно фиксирует следующий трек и вызывает skipNext.
    await gesture.moveBy(const Offset(-50, 0), timeStamp: const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();

    expect(playback.skipNextCalls, 1);
    expect(find.text('Следующий трек'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MiniPlayer следует настройке скругления углов', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final services = AppServices.forTesting(db: db);
    addTearDown(services.dispose);
    final playback = _FakePlayback(
      const PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't_1',
          title: 'Трек',
          artist: 'Артист',
        ),
        queue: ['t_1'],
        index: 0,
      ),
    );
    addTearDown(playback.dispose);

    Future<void> pumpCorner(CornerRadius corner) async {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(corner),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _FixedPrefs(Prefs(corner: corner)),
            ),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
          ],
          child: _app(const MiniPlayer()),
        ),
      );
      await tester.pump();
    }

    await pumpCorner(CornerRadius.soft);
    expect(tester.widget<AppSurface>(find.byType(AppSurface)).radius, 12.0);
    expect(tester.widget<TrackCover>(find.byType(TrackCover)).radius, 6.0);

    await pumpCorner(CornerRadius.round);
    expect(tester.widget<AppSurface>(find.byType(AppSurface)).radius, 20.0);
    expect(tester.widget<TrackCover>(find.byType(TrackCover)).radius, 11.0);

    await pumpCorner(CornerRadius.pill);
    expect(tester.widget<AppSurface>(find.byType(AppSurface)).radius, 28.0);
    expect(tester.widget<TrackCover>(find.byType(TrackCover)).radius, 16.0);
  });
}

class _FixedWaveSettings extends WaveSettingsController {
  _FixedWaveSettings(this._initial);

  final WaveSettings _initial;

  @override
  Future<WaveSettings?> build() async => _initial;
}
