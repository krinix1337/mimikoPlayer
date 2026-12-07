import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/library_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/catalog/track_share.dart';
import 'package:phoneyandex/features/catalog/ui/catalog_screens.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';
import 'package:phoneyandex/features/library/ui/collection_detail.dart';
import 'package:phoneyandex/features/library/ui/collection_facets.dart';
import 'package:phoneyandex/features/library/ui/collection_screen.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/router/routes.dart';
import 'package:phoneyandex/sources/yandex/yandex_api.dart';
import 'package:phoneyandex/sources/yandex/yandex_auth.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/theme/app_motion.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/widgets/feedback_icon.dart';
import 'package:phoneyandex/widgets/hero_actions.dart';
import 'package:phoneyandex/widgets/track_cover.dart';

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

class _FixedPrefsController extends PrefsController {
  _FixedPrefsController(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

class _NoopPlayback implements PlaybackController {
  final _controller = StreamController<PlayerSnapshot>.broadcast();
  final PlayerSnapshot _snapshot = const PlayerSnapshot();

  @override
  Stream<PlayerSnapshot> get snapshots => _controller.stream;

  @override
  PlayerSnapshot get snapshot => _snapshot;

  Future<void> dispose() => _controller.close();

  @override
  Future<void> dropCurrent() async {}

  @override
  Future<void> enqueue(String localTrackId) async {}

  @override
  Future<void> loadMoreRadio() async {}

  @override
  Future<void> playNext(String localTrackId) async {}

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async {}

  @override
  Future<void> refreshLikedState() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRepeat(PlaybackRepeat value) async {}

  @override
  Future<void> setShuffle(PlaybackShuffle value) async {}

  @override
  Future<void> skipNext() async {}

  @override
  Future<void> skipPrevious() async {}

  @override
  Future<void> skipToIndex(int displayIndex) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> togglePlay() async {}

  @override
  Future<void> sleepAfter(Duration? delay) async {}
}

SourceTrack _yandexTrack(String id, String title) => SourceTrack(
  ref: RemoteTrackRef(SourceId.yandex, id, albumId: '500'),
  title: title,
  artists: const ['Исполнитель'],
  artistIds: const ['77'],
  album: 'Альбом',
  albumRemoteId: '500',
  duration: const Duration(minutes: 2, seconds: 30),
);

Future<(YandexSource, YandexAuth, List<(String, Object?)>)> _readyYandex(
  AppDatabase db, {
  Future<ResponseBody> Function(RequestOptions options)? handler,
}) async {
  final calls = <(String, Object?)>[];
  await db.authDao.save(
    provider: 'yandex',
    accessToken: 'tok',
    uid: '100',
    login: 'user',
    expiresAtEpochMs: DateTime.now()
        .add(const Duration(hours: 2))
        .millisecondsSinceEpoch,
  );
  final dio = Dio(BaseOptions(baseUrl: 'https://api.music.yandex.net'))
    ..httpClientAdapter = _StubAdapter((opts) async {
      calls.add((opts.path, opts.data));
      if (opts.path.contains('/account/status')) {
        return _jsonBody({
          'result': {
            'account': {'uid': 100, 'login': 'user'},
            'plus': {'hasPlus': true},
          },
        });
      }
      if (handler != null) return handler(opts);
      return _jsonBody({'result': 'ok'});
    });
  final api = YandexApi(token: 'tok', dio: dio);
  final auth = YandexAuth(db.authDao, api);
  await auth.restore();
  final source = YandexSource(api: api)..attachAuth(auth);
  return (source, auth, calls);
}

Widget _wrapApp(Widget home, {Prefs prefs = const Prefs()}) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: AppTheme.build(Brightness.dark, prefs),
  home: MotionScope(motion: Motion(prefs: prefs), child: home),
);

void main() {
  group('FEAT-07 · Шаринг и лайк альбома', () {
    test('buildAlbumShareText и buildArtistShareText строят ссылки Яндекса', () {
      expect(
        buildAlbumShareText(
          albumId: '3210',
          title: 'MILITANTUM',
          artists: const ['тёмный принц'],
        ),
        'тёмный принц — MILITANTUM\nhttps://music.yandex.ru/album/3210',
      );
      expect(
        buildArtistShareText(artistId: '9876', name: 'KSB muzic'),
        'KSB muzic\nhttps://music.yandex.ru/artist/9876',
      );
      expect(
        buildAlbumShareText(albumId: 'sc:abc', title: 'Локальный'),
        'Локальный',
      );
    });

    test('LibraryDao сохраняет офлайн-лайки альбома и не даёт синхронизации их затереть', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = db.libraryDao;

      // Удалённо альбом 1 и 2 лайкнуты.
      await dao.syncRemoteLikedAlbums(SourceId.yandex, const [
        AlbumBrief(remoteId: '1', title: 'Первый', artists: ['А']),
        AlbumBrief(remoteId: '2', title: 'Второй', artists: ['Б']),
      ]);
      expect(await dao.isAlbumLiked(SourceId.yandex, '1'), isTrue);
      expect(await dao.isAlbumLiked(SourceId.yandex, '2'), isTrue);

      // Пользователь офлайн снял лайк с альбома 1 и лайкнул альбом 3.
      await dao.setAlbumLikedLocal(
        source: SourceId.yandex,
        remoteAlbumId: '1',
        title: 'Первый',
        liked: false,
      );
      await dao.setAlbumLikedLocal(
        source: SourceId.yandex,
        remoteAlbumId: '3',
        title: 'Третий',
        artistName: 'В',
        year: 2026,
        liked: true,
      );

      expect(await dao.isAlbumLiked(SourceId.yandex, '1'), isFalse);
      expect(await dao.isAlbumLiked(SourceId.yandex, '3'), isTrue);

      // Повторный импорт с сервера не должен вернуть 1 и не должен стереть 3.
      await dao.syncRemoteLikedAlbums(SourceId.yandex, const [
        AlbumBrief(remoteId: '1', title: 'Первый', artists: ['А']),
        AlbumBrief(remoteId: '2', title: 'Второй', artists: ['Б']),
      ]);

      final list = await dao.likedAlbumsOverview();
      expect(list.map((e) => e.remoteAlbumId).toList(), ['3', '2']);
    });

    test('YandexSource.likedAlbums читает как вложенный album, так и лёгкий id через /albums', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final (source, auth, calls) = await _readyYandex(
        db,
        handler: (opts) async {
          if (opts.path.endsWith('/likes/albums')) {
            return _jsonBody({
              'result': [
                {
                  'album': {
                    'id': 11,
                    'title': 'Полный',
                    'artists': [
                      {'id': 1, 'name': 'Art1'},
                    ],
                    'year': 2025,
                    'trackCount': 8,
                  },
                },
                {'id': 22},
              ],
            });
          }
          if (opts.path == '/albums') {
            return _jsonBody({
              'result': [
                {
                  'id': 22,
                  'title': 'Докачанный',
                  'artists': [
                    {'id': 2, 'name': 'Art2'},
                  ],
                  'year': 2026,
                  'trackCount': 12,
                },
              ],
            });
          }
          if (opts.path.contains('/likes/albums/add-multiple')) {
            return _jsonBody({'result': 'ok'});
          }
          return _jsonBody({'result': {}});
        },
      );
      addTearDown(() async {
        await source.dispose();
        await auth.dispose();
      });

      final albums = await source.likedAlbums();
      expect(albums, isNotNull);
      expect(albums!.map((a) => '${a.remoteId}:${a.title}').toList(), [
        '11:Полный',
        '22:Докачанный',
      ]);
      expect(source.lastAlbumsOk, isTrue);

      final likedOk = await source.setAlbumLiked('22', true);
      expect(likedOk, isTrue);
      expect(
        calls.any((c) => c.$1 == '/users/100/likes/albums/add-multiple'),
        isTrue,
      );
    });
  });

  group('FEAT-08 · Классификация и разделы коллекции', () {
    test('PlaylistOverview.effectiveKind корректно делит свои, лайкнутые и старые imported', () {
      const own = PlaylistOverview(
        id: 'yandex:3',
        title: 'Мой',
        kind: 'user',
        source: 'yandex',
      );
      const liked = PlaylistOverview(
        id: 'yandex:555:1002',
        title: 'Чужой',
        kind: 'liked',
        source: 'yandex',
      );
      const legacyOwn = PlaylistOverview(
        id: 'yandex:4',
        title: 'Старый свой',
        kind: 'imported',
        source: 'yandex',
      );
      const legacyLiked = PlaylistOverview(
        id: 'yandex:999:12',
        title: 'Старый лайк',
        kind: 'imported',
        source: 'yandex',
      );

      expect(own.effectiveKind, 'user');
      expect(liked.effectiveKind, 'liked');
      expect(legacyOwn.effectiveKind, 'user');
      expect(legacyLiked.effectiveKind, 'liked');
    });

    test('YandexSource.getPlaylist сохраняет kind=liked для чужих owner:kind плейлистов', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final (source, auth, _) = await _readyYandex(
        db,
        handler: (opts) async => _jsonBody({
          'result': [
            {
              'kind': 77,
              'title': 'Понравившийся',
              'trackCount': 1,
              'tracks': [
                {
                  'id': 9,
                  'track': {
                    'id': 9,
                    'title': 'Song',
                    'artists': [
                      {'id': 1, 'name': 'Author'},
                    ],
                    'albums': [
                      {'id': 5, 'title': 'Alb'},
                    ],
                    'durationMs': 120000,
                    'available': true,
                  },
                },
              ],
            },
          ],
        }),
      );
      addTearDown(() async {
        await source.dispose();
        await auth.dispose();
      });

      final own = await source.getPlaylist('77');
      final foreign = await source.getPlaylist('999:77');
      expect(own?.kind, 'user');
      expect(foreign?.kind, 'liked');
    });
  });

  group('UI · Экран альбома, разделение плейлистов и анимация лайка/дизлайка', () {
    testWidgets('FeedbackIcon анимирует лайк при активации и дизлайк по pulseToken', (
      tester,
    ) async {
      var active = false;
      var pulse = 0;
      var itemKey = 't_1';

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _wrapApp(
            Scaffold(
              body: Column(
                children: [
                  FeedbackIcon(
                    icon: active
                        ? Icons.favorite_rounded
                        : Icons.favorite_outline_rounded,
                    kind: FeedbackAnimKind.like,
                    active: active,
                    itemKey: itemKey,
                    pulseToken: pulse,
                  ),
                  TextButton(
                    onPressed: () => setState(() => active = !active),
                    child: const Text('TOGGLE'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => pulse++),
                    child: const Text('PULSE'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('TOGGLE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(find.byType(CustomPaint), findsWidgets);
      await tester.pumpAndSettle();

      await tester.tap(find.text('PULSE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });

    testWidgets('AlbumScreen на 360dp имеет кнопки Скачать/Лайк/Поделиться/Играть и обложки треков', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      late final YandexSource source;
      late final YandexAuth auth;
      late final List<(String, Object?)> calls;
      await tester.runAsync(() async {
        final ready = await _readyYandex(db);
        source = ready.$1;
        auth = ready.$2;
        calls = ready.$3;
      });
      final realServices = AppServices.forTesting(
        db: db,
        yandexAuth: auth,
        yandex: source,
      );
      addTearDown(() async {
        await source.dispose();
        await auth.dispose();
        await realServices.dispose();
      });
      final playback = _NoopPlayback();
      addTearDown(playback.dispose);

      final snapshot = AlbumSnapshot(
        remoteId: '500',
        title: 'Тестовый альбом',
        year: 2026,
        artists: const ['Кино'],
        artistIds: const ['77'],
        tracks: [_yandexTrack('1', 'Песня один'), _yandexTrack('2', 'Песня два')],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(realServices),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
            albumLikedProvider('500').overrideWith((ref) async => false),
            albumProvider('500').overrideWith((ref) async => snapshot),
          ],
          child: _wrapApp(const AlbumScreen(albumId: '500')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Скачать'), findsOneWidget);
      expect(find.text('Нравится'), findsOneWidget);
      expect(find.text('Поделиться'), findsOneWidget);
      expect(find.text('Играть'), findsOneWidget);
      // У треков внутри альбома должны отображаться обложки (hero + 2 трека).
      expect(find.byType(TrackCover), findsAtLeastNWidgets(3));

      await tester.tap(find.byIcon(Icons.favorite_outline_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 300));

      final liked = await tester.runAsync(
        () => db.libraryDao.isAlbumLiked(SourceId.yandex, '500'),
      );
      expect(liked, isTrue);
      expect(
        calls.any((c) => c.$1 == '/users/100/likes/albums/add-multiple'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('PlaylistsScreen делит свои плейлисты, понравившиеся и альбомы по вкладкам на 360dp', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _NoopPlayback();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            yandexAuthStateProvider.overrideWithValue(const AsyncData(AuthNeedsDeviceLogin())),
            playlistsProvider.overrideWith(
              (ref) async => const [
                PlaylistOverview(
                  id: 'yandex:1',
                  title: 'Мой микс',
                  kind: 'user',
                  source: 'yandex',
                  trackCount: 12,
                ),
                PlaylistOverview(
                  id: 'yandex:99:2',
                  title: 'Чужой лайк',
                  kind: 'liked',
                  source: 'yandex',
                  trackCount: 30,
                ),
              ],
            ),
            likedAlbumsProvider.overrideWith(
              (ref) async => const [
                LikedAlbumOverview(
                  id: 'yandex:500',
                  source: SourceId.yandex,
                  remoteAlbumId: '500',
                  title: 'Лайкнутый альбом',
                  artistName: 'Группа',
                  year: 2026,
                  trackCount: 9,
                ),
              ],
            ),
          ],
          child: _wrapApp(const PlaylistsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Вкладка «Все» отображает все три группы сразу.
      expect(find.text('Мой микс'), findsOneWidget);
      expect(find.text('Чужой лайк'), findsOneWidget);
      expect(find.text('Лайкнутый альбом'), findsOneWidget);

      // Фильтр «Мои плейлисты · 1» скрывает понравившиеся и альбомы.
      await tester.tap(find.text('Мои плейлисты · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Мой микс'), findsOneWidget);
      expect(find.text('Чужой лайк'), findsNothing);
      expect(find.text('Лайкнутый альбом'), findsNothing);

      // Фильтр «Альбомы · 1» оставляет только альбомы.
      await tester.ensureVisible(find.text('Альбомы · 1'));
      await tester.tap(find.text('Альбомы · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Лайкнутый альбом'), findsOneWidget);
      expect(find.text('Мой микс'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CollectionScreen не дублирует плитку «Альбомы» рядом с «Плейлистами»', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _NoopPlayback();
      addTearDown(playback.dispose);

      final router = GoRouter(
        initialLocation: Routes.library,
        routes: [
          GoRoute(
            path: Routes.library,
            builder: (_, _) => const CollectionScreen(),
          ),
          GoRoute(
            path: Routes.collectionPlaylists,
            builder: (_, _) => const PlaylistsScreen(),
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
            yandexAuthStateProvider.overrideWithValue(const AsyncData(AuthNeedsDeviceLogin())),
            collectionProvider.overrideWith((ref, kind) async => const []),
            playlistsProvider.overrideWith((ref) async => const []),
            likedAlbumsProvider.overrideWith((ref) async => const []),
            topArtistsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp.router(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Плейлисты'), findsOneWidget);
      expect(find.text('Альбомы'), findsNothing);
    });

    testWidgets('CollectionKindScreen(liked) использует общий Hero-дизайн с CoverHeroBackdrop и HeroActionRow', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _NoopPlayback();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            collectionProvider(CollectionKind.liked).overrideWith(
              (ref) async => const [
                CollectionRow(
                  localTrackId: 't_1',
                  title: 'Любимый трек',
                  artist: 'Исполнитель',
                  durationSec: 185,
                  source: SourceId.yandex,
                ),
              ],
            ),
            trackFacetsProvider(CollectionKind.liked).overrideWith(
              (ref) async => const {},
            ),
          ],
          child: _wrapApp(const CollectionKindScreen(kind: CollectionKind.liked)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CoverHeroBackdrop), findsOneWidget);
      expect(find.byType(HeroActionRow), findsOneWidget);
      expect(find.text('Скачать'), findsOneWidget);
      expect(find.text('Перемешать'), findsOneWidget);
      expect(find.text('Играть'), findsOneWidget);
      expect(find.byIcon(Icons.swap_vert_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('inCollectionAmong находит другую версию того же трека по названию и артисту', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      const single = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '10'),
        title: 'Любимая песня',
        artists: ['Исполнитель'],
        artistIds: ['77'],
        duration: Duration(minutes: 2, seconds: 30),
      );
      const albumCut = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '20', albumId: '500'),
        title: 'Любимая песня',
        artists: ['Исполнитель'],
        artistIds: ['77'],
        duration: Duration(minutes: 3, seconds: 45),
      );
      const other = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '30'),
        title: 'Другая песня',
        artists: ['Исполнитель'],
        artistIds: ['77'],
        duration: Duration(minutes: 3),
      );

      final ids = await db.tracksDao.ingestAll([single, albumCut, other]);
      expect(ids[0] != ids[1], isTrue);
      await db.libraryDao.setLike(ids[0], 1);

      final matched = await db.libraryDao.inCollectionAmong([ids[1], ids[2]]);
      expect(matched, {ids[1]});
    });
  });
}
