import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/library_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/logging/app_logger.dart';
import 'package:phoneyandex/core/logging/log_screen.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/catalog/track_share.dart';
import 'package:phoneyandex/features/catalog/ui/catalog_screens.dart';
import 'package:phoneyandex/features/catalog/ui/track_details_sheet.dart';
import 'package:phoneyandex/features/catalog/ui/track_menu.dart';
import 'package:phoneyandex/features/discover/ui/discover_screen.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';
import 'package:phoneyandex/features/karaoke/ui/karaoke_screen.dart';
import 'package:phoneyandex/features/library/playlist_create.dart';
import 'package:phoneyandex/features/library/ui/collection_detail.dart';
import 'package:phoneyandex/features/library/ui/collection_screen.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/player_screen.dart';
import 'package:phoneyandex/features/search/ui/search_screen.dart';
import 'package:phoneyandex/features/import/track_list_importer.dart';
import 'package:phoneyandex/features/settings/ui/settings_screen.dart';
import 'package:phoneyandex/features/settings/ui/stats_page.dart';
import 'package:phoneyandex/features/updates/github_updater.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/lyrics/lrclib.dart';
import 'package:phoneyandex/theme/app_motion.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/widgets/expressive_cards.dart';
import 'package:phoneyandex/widgets/expressive_skeleton.dart';
import 'package:phoneyandex/widgets/play_shuffle_row.dart';

class _TestPrefs extends PrefsController {
  _TestPrefs(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

class _TestPlayback implements PlaybackController {
  final _snapshots = StreamController<PlayerSnapshot>.broadcast();
  final List<List<String>> playQueueCalls = [];

  @override
  Stream<PlayerSnapshot> get snapshots => _snapshots.stream;

  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async {
    playQueueCalls.add(localTrackIds);
  }

  @override
  Future<void> togglePlay() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> skipNext() async {}

  @override
  Future<void> skipPrevious() async {}

  @override
  Future<void> skipToIndex(int displayIndex) async {}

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

  Future<void> dispose() => _snapshots.close();
}

List<FlutterErrorDetails> _captureErrors(WidgetTester tester) {
  final errors = <FlutterErrorDetails>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details);
    prev?.call(details);
  };
  addTearDown(() => FlutterError.onError = prev);
  return errors;
}

Widget _wrapScreen({
  required Widget home,
  double textScale = 1.0,
}) => MediaQuery(
  data: MediaQueryData(
    size: const Size(360, 640),
    textScaler: TextScaler.linear(textScale),
  ),
  child: MaterialApp(
    locale: const Locale('ru'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: AppTheme.build(
      Brightness.dark,
      const Prefs(animations: AnimationsSpeed.off),
    ),
    home: MotionScope(
      motion: const Motion(prefs: Prefs(animations: AnimationsSpeed.off)),
      child: home,
    ),
  ),
);

void main() {
  setUp(() => AppLogger.instance.clear());

  testWidgets(
    'CollectionScreen при загрузке показывает скелетоны и не мигает 0 треков',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _TestPlayback();
      addTearDown(playback.dispose);

      final likedCompleter = Completer<List<CollectionRow>>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            yandexAuthStateProvider.overrideWithValue(const AsyncData(AuthUnknown())),
            collectionProvider.overrideWith((ref, kind) {
              if (kind == CollectionKind.liked) return likedCompleter.future;
              return Future.value(const <CollectionRow>[]);
            }),
            playlistsProvider.overrideWith((_) async => const []),
            likedAlbumsProvider.overrideWith((_) async => const []),
            topArtistsProvider.overrideWith((_) async => const []),
          ],
          child: _wrapScreen(home: const CollectionScreen()),
        ),
      );
      await tester.pump();

      expect(find.byType(SkeletonPulseScope), findsWidgets);
      expect(find.text('0 треков'), findsNothing);

      likedCompleter.complete(const [
        CollectionRow(
          localTrackId: 't_1',
          title: 'Трек 1',
          artist: 'Артист',
          durationSec: 120,
          source: SourceId.yandex,
        ),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('1 трек'), findsOneWidget);
      expect(find.text('Трек 1'), findsOneWidget);
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'LogScreen поддерживает фильтры по уровню, копирование и тональную шапку',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      AppLogger.instance.info('обычное сообщение');
      AppLogger.instance.warn('сетевое предупреждение');
      AppLogger.instance.error('критическая ошибка');

      String? copiedClipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedClipboard =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(_wrapScreen(home: const LogScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(ExpressiveBackButton), findsOneWidget);
      final pillY = tester.getTopLeft(find.text('Все · 3')).dy;
      expect(tester.getTopLeft(find.text('Предупреждения · 1')).dy, pillY);
      expect(tester.getTopLeft(find.text('Ошибки · 1')).dy, pillY);
      expect(find.textContaining('обычное сообщение'), findsOneWidget);
      expect(find.textContaining('сетевое предупреждение'), findsOneWidget);
      expect(find.textContaining('критическая ошибка'), findsOneWidget);

      final errPill = find.text('Ошибки · 1');
      await tester.ensureVisible(errPill);
      await tester.pumpAndSettle();
      await tester.tap(errPill);
      await tester.pumpAndSettle();
      expect(find.textContaining('обычное сообщение'), findsNothing);
      expect(find.textContaining('сетевое предупреждение'), findsNothing);
      expect(find.textContaining('критическая ошибка'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.content_copy_rounded));
      await tester.pumpAndSettle();
      expect(copiedClipboard, contains('критическая ошибка'));

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      expect(find.text('Пока пусто'), findsOneWidget);
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'Модальные листы (Сортировка, Меню трека, Сведения, Создание плейлиста, Артисты, Сон) открываются без переполнений на 360dp',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _TestPlayback();
      addTearDown(playback.dispose);

      final ingested = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.yandex, '101'),
          title: 'Тестовый хит',
          artists: ['Первый', 'Второй'],
          artistIds: ['11', '22'],
          album: 'Альбом',
          duration: Duration(minutes: 3, seconds: 20),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
          ],
          child: _wrapScreen(
            textScale: 1.2,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Wrap(
                  spacing: 6,
                  children: [
                    TextButton(
                      onPressed: () => showSortSheet(context, ref),
                      child: const Text('sort'),
                    ),
                    TextButton(
                      onPressed: () =>
                          showTrackMenu(context, ref, ingested.localTrackId),
                      child: const Text('menu'),
                    ),
                    TextButton(
                      onPressed: () =>
                          showTrackDetails(context, ref, ingested.localTrackId),
                      child: const Text('details'),
                    ),
                    TextButton(
                      onPressed: () => showCreatePlaylistSheet(context, ref),
                      child: const Text('create'),
                    ),
                    TextButton(
                      onPressed: () => showArtistPickerSheet(context, const [
                        (name: 'Первый', remoteId: '11'),
                        (name: 'Второй', remoteId: '22'),
                      ]),
                      child: const Text('artists'),
                    ),
                    TextButton(
                      onPressed: () => showSleepSheet(context, ref),
                      child: const Text('sleep'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openAndClose(String button, List<String> expectedTexts) async {
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        for (final t in expectedTexts) {
          expect(find.text(t), findsWidgets);
        }
        Navigator.of(tester.element(find.byType(BottomSheet))).pop();
        await tester.pumpAndSettle();
      }

      await openAndClose('sort', ['Сортировка', 'По названию']);
      await openAndClose('menu', ['Караоке', 'Сведения о треке']);
      await openAndClose('details', ['Основное', 'Звук и файл', 'Идентификаторы']);
      await openAndClose('create', ['Новый плейлист']);
      await openAndClose('artists', ['Артисты', 'Первый', 'Второй']);
      await openAndClose('sleep', ['Таймер сна', '30 мин']);

      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'Вторичные экраны используют ExpressiveBackButton, а ArtistTracksScreen показывает PlayShuffleRow',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _TestPlayback();
      addTearDown(playback.dispose);

      Widget wrapRouter(Widget child) {
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(path: '/', builder: (_, _) => child),
            GoRoute(path: '/player', builder: (_, _) => const SizedBox.shrink()),
          ],
        );
        addTearDown(router.dispose);
        return MediaQuery(
          data: const MediaQueryData(size: Size(360, 640)),
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.build(
              Brightness.dark,
              const Prefs(animations: AnimationsSpeed.off),
            ),
            builder: (_, c) => MotionScope(
              motion: const Motion(
                prefs: Prefs(animations: AnimationsSpeed.off),
              ),
              child: c!,
            ),
          ),
        );
      }

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            artistTracksProvider('1').overrideWith(
              (_) async => const [
                SourceTrack(
                  ref: RemoteTrackRef(SourceId.yandex, '10'),
                  title: 'Популярный',
                  artists: ['Артист'],
                  duration: Duration(minutes: 2),
                ),
              ],
            ),
          ],
          child: wrapRouter(const ArtistTracksScreen(artistId: '1')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ExpressiveBackButton), findsOneWidget);
      expect(find.byType(PlayShuffleRow), findsOneWidget);

      final screens = [
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            artistAlbumsProvider('1').overrideWith((_) async => const []),
          ],
          child: wrapRouter(const ArtistAlbumsScreen(artistId: '1')),
        ),
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            newReleasesPageProvider.overrideWith((_) async => const []),
          ],
          child: wrapRouter(const NewReleasesScreen()),
        ),
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            likedAlbumsProvider.overrideWith((_) async => const []),
          ],
          child: wrapRouter(const AlbumsScreen()),
        ),
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            yandexAuthStateProvider.overrideWithValue(
              const AsyncData(AuthUnknown()),
            ),
          ],
          child: wrapRouter(const SearchScreen()),
        ),
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
          ],
          child: wrapRouter(const StatsPage()),
        ),
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            trackLyricsProvider('t1').overrideWith(
              (_) async => const Lyrics(lines: [], synced: false),
            ),
          ],
          child: wrapRouter(const KaraokeScreen(trackId: 't1')),
        ),
      ];

      for (final screen in screens) {
        await tester.pumpWidget(screen);
        await tester.pump();
        expect(find.byType(ExpressiveBackButton), findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'ImportPage: форма по ссылке работает встроенно без дублирующей шторки, список и Яндекс разведены',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      // Проверяем базовые исходы общего TrackListImporter.importLink.
      final importer = TrackListImporter(yandex: null, db: db);
      expect(
        await importer.importLink('https://music.yandex.ru/users/u1/playlists/42'),
        isA<LinkImportOpenYandex>().having((e) => e.playlistId, 'id', 'yandex:u1:42'),
      );
      expect(
        await importer.importLink('not a playlist link'),
        isA<LinkImportInvalid>(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(
                const Prefs(animations: AnimationsSpeed.off, spinCookies: false),
              ),
            ),
            updateAvailableProvider.overrideWith((_) async => null),
            yandexAuthStateProvider.overrideWith(
              (_) => Stream.value(const AuthUnknown()),
            ),
          ],
          child: _wrapScreen(home: const SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final importRow = find.text('Импорт');
      await tester.scrollUntilVisible(
        importRow,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(importRow.first);
      await tester.pumpAndSettle();
      await tester.tap(importRow.first);
      await tester.pumpAndSettle();

      // Должен быть ровно один «Импорт по ссылке» (заголовок карточки) и не должно
      // быть дублирующей секции «Другие площадки».
      expect(find.text('Импорт по ссылке'), findsOneWidget);
      expect(find.text('Другие площадки'), findsNothing);
      expect(find.text('Другие способы'), findsOneWidget);
      expect(find.text('Импорт из списка'), findsOneWidget);
      expect(find.text('Импортировать плейлисты из Яндекса'), findsOneWidget);

      // Нажатие «Перенести в плейлист» с пустым полем показывает встроенную ошибку,
      // а не открывает повторно модальную шторку «Импорт по ссылке».
      await tester.tap(find.text('Перенести в плейлист'));
      await tester.pumpAndSettle();
      expect(find.text('Вставьте ссылку на открытый плейлист'), findsOneWidget);
      expect(find.text('Импорт по ссылке'), findsOneWidget);

      // «Импорт из списка» открывает многострочный редактор списка треков.
      final listTile = find.text('Импорт из списка');
      await tester.ensureVisible(listTile);
      await tester.tap(listTile);
      await tester.pumpAndSettle();
      expect(find.text('Название плейлиста'), findsOneWidget);
      expect(find.text('Треки'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));

      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'PlaylistsScreen держит все пилюли-фильтры в одну горизонтальную строку без переноса',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _TestPlayback();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            yandexAuthStateProvider.overrideWithValue(const AsyncData(AuthUnknown())),
            playlistsProvider.overrideWith((_) async => const []),
            likedAlbumsProvider.overrideWith((_) async => const []),
          ],
          child: _wrapScreen(home: const PlaylistsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final rowY = tester.getTopLeft(find.text('Все · 0')).dy;
      expect(tester.getTopLeft(find.text('Мои плейлисты · 0')).dy, rowY);
      expect(tester.getTopLeft(find.text('Понравившиеся · 0')).dy, rowY);
      expect(tester.getTopLeft(find.text('Альбомы · 0')).dy, rowY);
      expect(errors, isEmpty);
    },
  );
}
