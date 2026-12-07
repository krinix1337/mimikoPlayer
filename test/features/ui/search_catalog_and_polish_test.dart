import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/catalog/ui/catalog_screens.dart';
import 'package:phoneyandex/features/karaoke/ui/karaoke_screen.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/search/ui/search_screen.dart';
import 'package:phoneyandex/features/settings/ui/settings_screen.dart';
import 'package:phoneyandex/features/settings/ui/stats_page.dart';
import 'package:phoneyandex/features/updates/github_updater.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/router/routes.dart';
import 'package:phoneyandex/sources/lyrics/lrclib.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/theme/app_motion.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/theme/blur_settings.dart';
import 'package:phoneyandex/widgets/expressive_cards.dart';
import 'package:phoneyandex/widgets/expressive_loader.dart';
import 'package:phoneyandex/widgets/expressive_shapes.dart';
import 'package:phoneyandex/widgets/expressive_skeleton.dart';

class _TestPrefs extends PrefsController {
  _TestPrefs(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;

  @override
  Future<void> rememberSearch(String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return;
    state = state.copyWith(searchHistory: [normalized, ...state.searchHistory]);
  }

  @override
  Future<void> clearSearchHistory() async {
    state = state.copyWith(searchHistory: const []);
  }
}

class _TestPlayback implements PlaybackController {
  final _snapshots = StreamController<PlayerSnapshot>.broadcast();
  Map<String, Object?>? lastSourceHint;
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
    lastSourceHint = sourceHint;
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
  Brightness brightness = Brightness.dark,
  double textScale = 1.35,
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
      brightness,
      const Prefs(animations: AnimationsSpeed.off),
    ),
    home: MotionScope(
      motion: const Motion(prefs: Prefs(animations: AnimationsSpeed.off)),
      child: home,
    ),
  ),
);

Widget _wrapRouter({required Widget home, double textScale = 1.35}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(path: Routes.player, builder: (_, _) => const SizedBox.shrink()),
      GoRoute(path: Routes.artist, builder: (_, _) => const SizedBox.shrink()),
      GoRoute(path: Routes.album, builder: (_, _) => const SizedBox.shrink()),
    ],
  );
  addTearDown(router.dispose);
  return MediaQuery(
    data: MediaQueryData(
      size: const Size(360, 640),
      textScaler: TextScaler.linear(textScale),
    ),
    child: MotionScope(
      motion: const Motion(prefs: Prefs(animations: AnimationsSpeed.off)),
      child: MaterialApp.router(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.build(
          Brightness.dark,
          const Prefs(animations: AnimationsSpeed.off),
        ),
        routerConfig: router,
      ),
    ),
  );
}

void main() {
  testWidgets(
    'SearchScreen: 4 категории (Все/Треки/Артисты/Альбомы), sourceHint и отступы без overflow',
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

      const sampleHits = [
        SourceSearchHit(
          SourceId.yandex,
          SourceTrack(
            ref: RemoteTrackRef(SourceId.yandex, '201'),
            title: 'Очень длинное название найденного трека',
            artists: ['Тестовый Артист'],
            duration: Duration(minutes: 3, seconds: 12),
          ),
        ),
      ];
      const sampleSections = SearchSections(
        artists: [
          SearchArtistHit(
            remoteId: 'yandex:10',
            name: 'Тестовый Артист',
            trackCount: 42,
          ),
        ],
        albums: [
          AlbumBrief(
            remoteId: 'yandex:20',
            title: 'Тестовый Альбом 2026',
            artists: ['Тестовый Артист'],
            year: 2026,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            yandexReadyProvider.overrideWithValue(true),
            combinedSearchProvider.overrideWith(
              (_, query) => query.isEmpty
                  ? Stream.value(const [])
                  : Stream.value(sampleHits),
            ),
            yandexSearchSectionsProvider.overrideWith(
              (_, query) async =>
                  query.isEmpty ? const SearchSections() : sampleSections,
            ),
          ],
          child: _wrapRouter(home: const SearchScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // До ввода текста категории скрыты, чтобы не вводить в заблуждение.
      expect(find.text('Все'), findsNothing);
      expect(find.text('Треки'), findsNothing);
      expect(find.text('Артисты'), findsNothing);
      expect(find.text('Альбомы'), findsNothing);

      await tester.enterText(find.byType(TextField), 'моя волна');
      await tester.pumpAndSettle();

      expect(find.text('Все'), findsWidgets);
      expect(find.text('Треки'), findsWidgets);
      expect(find.text('Артисты'), findsWidgets);
      expect(find.text('Альбомы'), findsWidgets);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Вкладка «Все» показывает артистов и альбомы сверху и треки при прокрутке.
      expect(find.text('Тестовый Артист'), findsWidgets);
      expect(find.text('Тестовый Альбом 2026'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -360));
      await tester.pumpAndSettle();
      expect(
        find.text('Очень длинное название найденного трека'),
        findsOneWidget,
      );

      // Переключаемся на «Артисты».
      await tester.tap(find.text('Артисты').first);
      await tester.pumpAndSettle();
      expect(find.byType(ExpressiveArtistCard), findsOneWidget);

      // Переключаемся на «Альбомы».
      final albumsTab = find.text('Альбомы').first;
      await tester.ensureVisible(albumsTab);
      await tester.tap(albumsTab);
      await tester.pumpAndSettle();
      expect(find.byType(ExpressiveAlbumCard), findsOneWidget);

      // Переключаемся на «Треки» и запускаем трек: query должен быть исходным.
      final tracksTab = find.text('Треки').first;
      await tester.ensureVisible(tracksTab);
      await tester.tap(tracksTab);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Очень длинное название найденного трека'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(playback.lastSourceHint?['query'], 'моя волна');
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'ChartScreen (M3 Expressive): рендерит шапку, топ-1 и сгруппированный список без overflow на 360x640',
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
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            chartProvider.overrideWith(
              (_) async => const [
                ChartEntry(
                  position: 1,
                  track: SourceTrack(
                    ref: RemoteTrackRef(SourceId.yandex, '1'),
                    title: 'Лидер чарта с длинным названием',
                    artists: ['Первый'],
                    duration: Duration(minutes: 3),
                  ),
                ),
                ChartEntry(
                  position: 2,
                  track: SourceTrack(
                    ref: RemoteTrackRef(SourceId.yandex, '2'),
                    title: 'Вторая строка чарта',
                    artists: ['Второй'],
                    duration: Duration(minutes: 2, seconds: 50),
                  ),
                ),
              ],
            ),
          ],
          child: _wrapScreen(home: const ChartScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Чарт'), findsAtLeastNWidgets(1));
      expect(find.text('Лидер чарта с длинным названием'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
      await tester.pumpAndSettle();
      expect(find.text('Вторая строка чарта'), findsOneWidget);
      expect(find.byType(ExpressiveShapeBadge), findsWidgets);
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'ArtistScreen и AlbumScreen при ошибке показывают кнопку назад и повтор',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          retry: (_, _) => null,
          overrides: [
            artistBriefProvider.overrideWith((_, _) => Future.error('net')),
          ],
          child: _wrapScreen(home: const ArtistScreen(artistId: '1')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.text('Повторить'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          retry: (_, _) => null,
          overrides: [
            albumProvider.overrideWith((_, _) => Future.error('net')),
          ],
          child: _wrapScreen(home: const AlbumScreen(albumId: '1')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.text('Повторить'), findsOneWidget);
    },
  );

  testWidgets(
    'KaraokeScreen в светлой теме использует светлую подложку и заголовок трека, а StatsPage показывает лоадер',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);
      final playback = _TestPlayback();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(
              const PlayerSnapshot(
                current: NowPlaying(
                  localTrackId: 't1',
                  title: 'Лунная соната',
                  artist: 'Людвиг',
                ),
              ),
            ),
            trackLyricsProvider.overrideWith(
              (_, _) async => Lyrics.fromPlain('Первая строчка текста'),
            ),
          ],
          child: _wrapScreen(
            brightness: Brightness.light,
            home: const KaraokeScreen(trackId: 't1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Лунная соната'), findsOneWidget);
      expect(find.text('Людвиг'), findsOneWidget);
      expect(find.text('Первая строчка текста'), findsOneWidget);

      // StatsPage пока _data грузится — на первом кадре виден ExpressiveLoader.
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
          ],
          child: _wrapScreen(home: const StatsPage()),
        ),
      );
      expect(find.byType(ExpressiveLoader), findsOneWidget);
    },
  );

  testWidgets(
    'Внутренние экраны настроек (Оформление, Звук, Караоке, Хранилище) открываются и рендерятся без overflow на 360x640',
    (tester) async {
      final errors = _captureErrors(tester);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(
                const Prefs(
                  animations: AnimationsSpeed.off,
                  spinCookies: false,
                ),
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

      Future<void> checkSubpage(String title, String innerText) async {
        final item = find.text(title);
        await tester.scrollUntilVisible(
          item,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(item.first);
        await tester.pumpAndSettle();
        final inner = find.textContaining(innerText);
        for (var i = 0; i < 12 && inner.evaluate().isEmpty; i++) {
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -350),
          );
          await tester.pumpAndSettle();
        }
        expect(inner, findsWidgets);
        final back = find.byIcon(Icons.arrow_back_rounded);
        if (back.evaluate().isEmpty) {
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, 200),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(back.first);
        await tester.pumpAndSettle();
      }

      await checkSubpage('Оформление и язык', 'Лёгкая графика');
      await checkSubpage('Звук и воспроизведение', 'Эквалайзер');
      await checkSubpage('Караоке', 'Выравнивание текста');
      await checkSubpage('Хранилище и данные', 'Кэш');
      await checkSubpage('Импорт', 'Импорт из списка');
      await checkSubpage('Обновления', 'Проверить');
      await checkSubpage('О приложении', 'Репозиторий');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'Prefs/Karaoke/SpinCookies: сериализация новых настроек, reducedEffects и живое превью караоке',
    (tester) async {
      final errors = _captureErrors(tester);

      const original = Prefs(
        reducedEffects: true,
        miniPlayerProgress: false,
        lyricsAlign: LyricsAlign.center,
        lyricsFillStyle: LyricsFillStyle.glow,
        lyricsSpacing: LyricsSpacing.relaxed,
        lyricsBlurBackground: false,
      );
      final restored = Prefs.fromJson(original.toJson());
      expect(restored.reducedEffects, isTrue);
      expect(restored.miniPlayerProgress, isFalse);
      expect(restored.lyricsAlign, LyricsAlign.center);
      expect(restored.lyricsFillStyle, LyricsFillStyle.glow);
      expect(restored.lyricsSpacing, LyricsSpacing.relaxed);
      expect(restored.lyricsBlurBackground, isFalse);

      final liteBlur = BlurSettings.fromPrefs(original);
      expect(liteBlur.bottom, 0);
      expect(liteBlur.top, 0);
      expect(liteBlur.cover, 12);

      // Проверяем живой виджет караоке и вращение CookieSpinScope.
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.build(Brightness.dark, original),
          home: const MotionScope(
            motion: Motion(prefs: Prefs(spinCookies: true)),
            child: CookieSpinScope(
              enabled: true,
              speed: AnimationsSpeed.normal,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      KaraokeLivePreview(prefs: original),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(KaraokeLivePreview), findsOneWidget);
      expect(find.byType(Transform), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'SkeletonPulseScope останавливается при AnimationsSpeed.off и не роняет pumpAndSettle',
    (tester) async {
      const offPrefs = Prefs(animations: AnimationsSpeed.off);
      await tester.pumpWidget(
        MotionScope(
          motion: Motion(prefs: offPrefs),
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark, offPrefs),
            home: const Scaffold(
              body: SkeletonPulseScope(
                child: Column(
                  children: [
                    SkeletonBox(width: 120, height: 120),
                    SizedBox(height: 12),
                    SkeletonTrackList(count: 3, numbered: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SkeletonBox), findsWidgets);

      const livePrefs = Prefs(animations: AnimationsSpeed.normal);
      await tester.pumpWidget(
        MotionScope(
          motion: Motion(prefs: livePrefs),
          child: MaterialApp(
            theme: AppTheme.build(Brightness.dark, livePrefs),
            home: const Scaffold(
              body: SkeletonPulseScope(
                child: SkeletonCircle(size: 64, tint: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(SkeletonCircle), findsOneWidget);
    },
  );
}
