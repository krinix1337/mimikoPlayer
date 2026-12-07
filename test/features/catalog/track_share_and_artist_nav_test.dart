import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/features/catalog/track_share.dart';
import 'package:phoneyandex/features/catalog/ui/catalog_screens.dart';
import 'package:phoneyandex/features/catalog/ui/track_menu.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/player_screen.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/router/routes.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/widgets/track_cover.dart';

class _FixedPrefsController extends PrefsController {
  _FixedPrefsController(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

class _DelayedPlaybackController implements PlaybackController {
  _DelayedPlaybackController(this._snapshot, {this.skipDelay = Duration.zero});

  final _controller = StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snapshot;
  final Duration skipDelay;
  final List<int> skipToIndexCalls = [];

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;

  @override
  PlayerSnapshot get snapshot => _snapshot;

  void emit(PlayerSnapshot next) {
    _snapshot = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  Future<void> dispose() => _controller.close();

  @override
  Future<void> skipToIndex(int displayIndex) async {
    skipToIndexCalls.add(displayIndex);
    if (skipDelay > Duration.zero) {
      await Future<void>.delayed(skipDelay);
    }
    emit(_snapshot.copyWith(index: displayIndex));
  }

  @override
  Future<void> skipNext() async {}

  @override
  Future<void> skipPrevious() async {}

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async {}

  @override
  Future<void> togglePlay() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRepeat(PlaybackRepeat value) async {}

  @override
  Future<void> setShuffle(PlaybackShuffle value) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> sleepAfter(Duration? delay) async {}

  @override
  Future<void> enqueue(String localTrackId) async {}

  @override
  Future<void> playNext(String localTrackId) async {}

  @override
  Future<void> refreshLikedState() async {}

  @override
  Future<void> dropCurrent() async {}

  @override
  Future<void> loadMoreRadio() async {}
}

SourceTrack _yandexTrack(
  String id,
  String title, {
  List<String> artists = const ['Артист'],
  List<String> artistIds = const ['101'],
  String? albumId = '202',
}) => SourceTrack(
  ref: RemoteTrackRef(SourceId.yandex, id, albumId: albumId),
  title: title,
  artists: artists,
  artistIds: artistIds,
  album: 'Альбом $id',
  albumRemoteId: albumId,
  duration: const Duration(minutes: 3),
);

void main() {
  group('FEAT-06 buildTrackShareText', () {
    test('Яндекс с альбомом строит ссылку /album/.../track/...', () {
      expect(
        buildTrackShareText(
          title: 'Группа крови',
          artists: const ['Кино'],
          yandexTrackId: '12345',
          yandexAlbumId: '6789',
        ),
        'Кино — Группа крови\nhttps://music.yandex.ru/album/6789/track/12345',
      );
    });

    test('Яндекс без альбома строит ссылку /track/...', () {
      expect(
        buildTrackShareText(
          title: 'Трек',
          artists: const ['Первый', 'Второй'],
          yandexTrackId: '12345',
        ),
        'Первый, Второй — Трек\nhttps://music.yandex.ru/track/12345',
      );
    });

    test('SoundCloud использует permalink_url', () {
      expect(
        buildTrackShareText(
          title: 'Remix',
          artists: const ['DJ Test'],
          soundCloudPermalinkUrl: 'https://soundcloud.com/dj/remix',
        ),
        'DJ Test — Remix\nhttps://soundcloud.com/dj/remix',
      );
    });

    test('Локальный трек без ссылки делится текстом без URL', () {
      expect(
        buildTrackShareText(
          title: 'Demo',
          artists: const ['Author'],
        ),
        'Author — Demo',
      );
    });

    test('Пустое название возвращает null', () {
      expect(
        buildTrackShareText(title: '   ', artists: const ['Someone']),
        isNull,
      );
    });
  });

  group('DAO shareDataOf, artistsOf, inCollectionAmong', () {
    test('artistsOf, shareDataOf и inCollectionAmong возвращают точные данные', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final y = await db.tracksDao.ingest(
        _yandexTrack(
          '555',
          'Ночь',
          artists: const ['Main Artist', 'Local Guest'],
          artistIds: const ['700', ''],
          albumId: '888',
        ),
      );
      final sc = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.soundcloud, '999'),
          title: 'SC Song',
          artists: ['SC User'],
          duration: Duration(minutes: 2),
          raw: {'permalink_url': 'https://soundcloud.com/u/sc-song'},
        ),
      );
      final plOnly = await db.tracksDao.ingest(
        _yandexTrack('777', 'В плейлисте'),
      );
      final fresh = await db.tracksDao.ingest(
        _yandexTrack('9991', 'Совсем новый'),
      );

      final artists = await db.tracksDao.artistsOf(y.localTrackId);
      expect(artists.map((a) => a.name).toList(), ['Main Artist', 'Local Guest']);
      expect(isYandexNumericId(artists[0].remoteId), isTrue);
      expect(isYandexNumericId(artists[1].remoteId), isFalse);

      final yShare = await db.tracksDao.shareDataOf(y.localTrackId);
      expect(yShare?.yandexTrackId, '555');
      expect(yShare?.yandexAlbumId, '888');

      final scShare = await db.tracksDao.shareDataOf(sc.localTrackId);
      expect(
        scShare?.soundCloudPermalinkUrl,
        'https://soundcloud.com/u/sc-song',
      );

      await db.libraryDao.setLike(y.localTrackId, 1);
      await db.libraryDao.setLike(fresh.localTrackId, -1);
      final plId = await db.libraryDao.createLocalPlaylist('Микс');
      await db.libraryDao.appendPlaylistTrack(
        playlistId: plId,
        localTrackId: plOnly.localTrackId,
        sourceId: SourceId.yandex.wire,
        remoteId: '777',
      );

      final inCollection = await db.libraryDao.inCollectionAmong([
        y.localTrackId,
        sc.localTrackId,
        plOnly.localTrackId,
        fresh.localTrackId,
      ]);
      expect(inCollection, {y.localTrackId, plOnly.localTrackId});
    });
  });

  testWidgets(
    'FEAT-03: ArtistScreen показывает PlayShuffleRow и корректно влезает на 360dp',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _DelayedPlaybackController(const PlayerSnapshot());
      addTearDown(playback.dispose);

      final snapshot = ArtistBrief(
        remoteId: '42',
        name: 'Тестовый артист',
        trackCount: 12,
        listeners: 54000,
        popular: [_yandexTrack('1', 'Хит')],
        albums: const [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
            artistBriefProvider('42').overrideWith((ref) async => snapshot),
          ],
          child: const MaterialApp(
            locale: Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ArtistScreen(artistId: '42'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'FEAT-03: AlbumScreen открывает страницу артиста при тапе по числовому id',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _DelayedPlaybackController(const PlayerSnapshot());
      addTearDown(playback.dispose);

      final album = AlbumSnapshot(
        remoteId: 'alb-1',
        title: 'Альбом',
        artists: const ['Кино', 'Неизвестный SC'],
        artistIds: const ['77', 'sc:guest'],
        tracks: [_yandexTrack('1', 'Песня')],
      );

      String? navigatedTo;
      final router = GoRouter(
        initialLocation: Routes.albumFor('alb-1'),
        routes: [
          GoRoute(
            path: Routes.album,
            builder: (context, state) => AlbumScreen(
              albumId: state.uri.queryParameters['id'] ?? '',
            ),
          ),
          GoRoute(
            path: Routes.artist,
            builder: (context, state) {
              navigatedTo = state.uri.toString();
              return const Scaffold(body: Text('ARTIST_OK'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
            albumProvider('alb-1').overrideWith((ref) async => album),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Неизвестный SC'));
      await tester.pumpAndSettle();
      expect(navigatedTo, isNull);

      await tester.tap(find.text('Кино'));
      await tester.pumpAndSettle();
      expect(navigatedTo, '/artist?id=77');
      expect(find.text('ARTIST_OK'), findsOneWidget);
    },
  );

  testWidgets(
    'FEAT-06 и FEAT-03: track_menu делится ссылкой Яндекса и скрывает артиста для SoundCloud',
    (tester) async {
      String? sharedText;
      const platformChannel = MethodChannel('net.nekto.mimiko/platform');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        platformChannel,
        (call) async {
          if (call.method == 'shareText') {
            sharedText = call.arguments as String?;
            return true;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          platformChannel,
          null,
        ),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _DelayedPlaybackController(const PlayerSnapshot());
      addTearDown(playback.dispose);

      final y = await db.tracksDao.ingest(
        _yandexTrack(
          '20',
          'Звезда',
          artists: const ['Кино'],
          artistIds: const ['77'],
          albumId: '10',
        ),
      );
      final sc = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.soundcloud, '5555'),
          title: 'SC Track',
          artists: ['Producer'],
          duration: Duration(minutes: 2),
          raw: {'permalink_url': 'https://soundcloud.com/p/t'},
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () =>
                          showTrackMenu(context, ref, y.localTrackId),
                      child: const Text('menu-y'),
                    ),
                    TextButton(
                      onPressed: () =>
                          showTrackMenu(context, ref, sc.localTrackId),
                      child: const Text('menu-sc'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('menu-y'));
      await tester.pumpAndSettle();
      expect(find.text('К исполнителю'), findsOneWidget);
      await tester.tap(find.text('Поделиться'));
      await tester.pumpAndSettle();
      expect(
        sharedText,
        'Кино — Звезда\nhttps://music.yandex.ru/album/10/track/20',
      );

      await tester.tap(find.text('menu-sc'));
      await tester.pumpAndSettle();
      expect(find.text('К исполнителю'), findsNothing);
    },
  );

  testWidgets(
    'PlayerScreen: раздельный тап по названию (альбом) / артисту, кнопка Поделиться и цепочка быстрых свайпов без отката',
    (tester) async {
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? sharedText;
      const platformChannel = MethodChannel('net.nekto.mimiko/platform');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        platformChannel,
        (call) async {
          if (call.method == 'shareText') {
            sharedText = call.arguments as String?;
            return true;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          platformChannel,
          null,
        ),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      final t0 = await db.tracksDao.ingest(
        _yandexTrack(
          '100',
          'Первый хит',
          artists: const ['Первый артист'],
          artistIds: const ['321'],
          albumId: '654',
        ),
      );
      final t1 = await db.tracksDao.ingest(_yandexTrack('101', 'Второй хит'));
      final t2 = await db.tracksDao.ingest(_yandexTrack('102', 'Третий хит'));

      final playback = _DelayedPlaybackController(
        PlayerSnapshot(
          current: NowPlaying(
            localTrackId: t0.localTrackId,
            title: 'Первый хит',
            artist: 'Первый артист',
          ),
          queue: [t0.localTrackId, t1.localTrackId, t2.localTrackId],
          index: 0,
          playing: false,
          usedSource: SourceId.yandex,
          quality: Quality.high,
        ),
        skipDelay: const Duration(milliseconds: 220),
      );
      addTearDown(playback.dispose);

      String lastRoute = '/';
      final router = GoRouter(
        initialLocation: Routes.player,
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => const Scaffold(body: Text('ROOT')),
          ),
          GoRoute(
            path: Routes.player,
            builder: (context, _) => const Scaffold(body: PlayerScreen()),
          ),
          GoRoute(
            path: Routes.artist,
            builder: (context, state) {
              lastRoute = state.uri.toString();
              return const Scaffold(body: Text('ARTIST'));
            },
          ),
          GoRoute(
            path: Routes.album,
            builder: (context, state) {
              lastRoute = state.uri.toString();
              return const Scaffold(body: Text('ALBUM'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.build(Brightness.dark, const Prefs()),
          ),
        ),
      );
      playback.emit(playback.snapshot);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Кнопка Поделиться прямо на экране плеера.
      await tester.tap(find.byIcon(Icons.share_rounded).first);
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        sharedText,
        'Первый артист — Первый хит\nhttps://music.yandex.ru/album/654/track/100',
      );

      // Быстрая серия из двух свайпов влево подряд при задержке аудиохендлера:
      // индекс не откатывается, а уходит последовательно в 1 и 2.
      final deck = find.text('Первый хит').first;
      await tester.fling(deck, const Offset(-260, 0), 1200);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.fling(find.byType(PlayerScreen), const Offset(-260, 0), 1200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(playback.skipToIndexCalls, [1, 2]);
      expect(find.text('Третий хит'), findsOneWidget);

      // Тап по имени артиста ведёт на страницу артиста.
      await tester.tap(find.text('Артист').first);
      await tester.pumpAndSettle();
      expect(lastRoute, '/artist?id=101');
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('Bug D: ColorBlobs плавно проходит 26-секундный цикл без скачка', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 400,
            child: ColorBlobs(colors: [Colors.red, Colors.blue], speed: 1),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 25950));
    final beforeWrap = tester.widgetList<Transform>(find.byType(Transform)).map((w) => w.transform.getTranslation()).toList();
    await tester.pump(const Duration(milliseconds: 80));
    final afterWrap = tester.widgetList<Transform>(find.byType(Transform)).map((w) => w.transform.getTranslation()).toList();
    for (var i = 0; i < beforeWrap.length; i++) {
      final jump = (afterWrap[i] - beforeWrap[i]).length;
      expect(jump, lessThan(8.0));
    }
  });
}
