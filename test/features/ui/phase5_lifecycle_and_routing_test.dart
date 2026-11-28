import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/mini_player.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/features/settings/ui/settings_widgets.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/router/app_router.dart';
import 'package:phoneyandex/router/routes.dart';
import 'package:phoneyandex/theme/scroll_activity.dart';
import 'package:phoneyandex/theme/surface.dart';
import 'package:phoneyandex/widgets/remote_track_actions.dart';
import 'package:phoneyandex/widgets/track_cover.dart';
import 'package:phoneyandex/widgets/wavy_slider.dart';

class _FakePlaybackController implements PlaybackController {
  @override
  Stream<PlayerSnapshot> get snapshots => const Stream.empty();
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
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
}

class _FixedPrefsController extends PrefsController {
  @override
  Prefs build() => const Prefs();
}

Widget _wrapApp(Widget child) => MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  test(
    'подмаршруты /library лежат внутри ShellRoute без захвата _rootKey (BUG-21)',
    () {
      final topRoutes = appRouterProvider.configuration.routes;
      final shell = topRoutes.whereType<ShellRoute>().single;
      final libraryRoute = shell.routes
          .whereType<GoRoute>()
          .singleWhere((r) => r.path == Routes.library);

      expect(libraryRoute.parentNavigatorKey, isNull);

      final collectedPaths = <String>[];
      void checkNested(List<RouteBase> routes) {
        for (final route in routes) {
          if (route is GoRoute) {
            collectedPaths.add(route.path);
            expect(
              route.parentNavigatorKey,
              isNull,
              reason: '${route.path} должен оставаться в навигаторе оболочки',
            );
            checkNested(route.routes);
          }
        }
      }

      checkNested(libraryRoute.routes);
      expect(
        collectedPaths,
        containsAll(['liked', 'disliked', 'files', 'recent', 'downloaded', 'playlists', ':id']),
      );

      final artistRoute = shell.routes
          .whereType<GoRoute>()
          .singleWhere((r) => r.path == Routes.artist);
      expect(artistRoute.parentNavigatorKey, isNull);
    },
  );

  testWidgets(
    'GoRouter: открытие /artist поверх /library/liked сохраняет стек возврата (BUG-21)',
    (tester) async {
      final router = GoRouter(
        initialLocation: Routes.collectionLiked,
        routes: [
          ShellRoute(
            builder: (context, state, child) => Scaffold(body: child),
            routes: [
              GoRoute(
                path: Routes.library,
                builder: (context, state) => const Text('library-root'),
                routes: [
                  GoRoute(
                    path: 'liked',
                    builder: (context, state) => ElevatedButton(
                      onPressed: () =>
                          context.push(Routes.artistFor('yandex:42')),
                      child: const Text('liked-page'),
                    ),
                  ),
                ],
              ),
              GoRoute(
                path: Routes.artist,
                builder: (context, state) => ElevatedButton(
                  onPressed: () => context.pop(),
                  child: Text('artist-${state.uri.queryParameters['id']}'),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('liked-page'), findsOneWidget);

      await tester.tap(find.text('liked-page'));
      await tester.pumpAndSettle();
      expect(find.text('artist-yandex:42'), findsOneWidget);

      await tester.tap(find.text('artist-yandex:42'));
      await tester.pumpAndSettle();
      expect(find.text('liked-page'), findsOneWidget);
    },
  );

  testWidgets(
    'WavySlider при отмене тапа вызывает onChangeCancel и не ломает перетаскивание после удержания (BUG-22)',
    (tester) async {
      var changedCalls = 0;
      var endCalls = 0;
      var cancelCalls = 0;

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 300,
            child: WavySlider(
              value: 0.25,
              playing: false,
              onChanged: (_) => changedCalls++,
              onChangeEnd: (_) => endCalls++,
              onChangeCancel: () => cancelCalls++,
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(WavySlider));
      // Тап, прерванный жестом/системой после tapDown, вызывает onChangeCancel.
      final cancelledTap = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 120));
      await cancelledTap.cancel();
      await tester.pump();

      expect(changedCalls, greaterThan(0));
      expect(cancelCalls, 1);
      expect(endCalls, 0);

      // Удержание (>= tapDown) с последующим перетаскиванием завершается seek'ом,
      // а не ложной отменой из-за onTapCancel.
      final slowDrag = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 120));
      await slowDrag.moveBy(const Offset(45, 0));
      await tester.pump();
      await slowDrag.up();
      await tester.pump();

      expect(cancelCalls, 1);
      expect(endCalls, 1);
    },
  );

  testWidgets(
    'RemoteTrackActions сбрасывает и заново ищет localId при смене трека в didUpdateWidget (BUG-22)',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      const trackA = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, 'track-a'),
        title: 'Первый трек',
        artists: ['Артист'],
        album: 'Альбом',
        duration: Duration(minutes: 3),
      );
      const trackB = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, 'track-b'),
        title: 'Новый трек',
        artists: ['Артист'],
        album: 'Альбом',
        duration: Duration(minutes: 3),
      );
      const trackC = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, 'track-c'),
        title: 'Скачанный трек',
        artists: ['Артист'],
        album: 'Альбом',
        duration: Duration(minutes: 3),
      );

      final ingestedA = await db.tracksDao.ingest(trackA);
      final ingestedC = await db.tracksDao.ingest(trackC);

      Widget buildWidget(SourceTrack track) => ProviderScope(
            overrides: [
              appServicesProvider.overrideWithValue(services),
              downloadStatusProvider.overrideWith((ref, id) => null),
              isDownloadedProvider.overrideWith(
                (ref, id) =>
                    id == ingestedA.localTrackId ||
                    id == ingestedC.localTrackId,
              ),
            ],
            child: _wrapApp(RemoteTrackActions(track: track)),
          );

      await tester.pumpWidget(buildWidget(trackA));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);

      await tester.pumpWidget(buildWidget(trackB));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.offline_pin_rounded), findsNothing);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);

      await tester.pumpWidget(buildWidget(trackC));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);
    },
  );

  testWidgets(
    'ScrollActivityTracker не бросает исключение при размонтировании во время прокрутки (BUG-22)',
    (tester) async {
      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
        prevOnError?.call(details);
      };
      addTearDown(() {
        FlutterError.onError = prevOnError;
        appScrollActive.value = false;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: appScrollActive,
                  builder: (context, active, _) => Text('scroll:$active'),
                ),
                Expanded(
                  child: ScrollActivityTracker(
                    child: ListView.builder(
                      itemCount: 30,
                      itemBuilder: (context, i) =>
                          SizedBox(height: 60, child: Text('row-$i')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(appScrollActive.value, isTrue);

      // Размонтируем трекер до ScrollEndNotification: раньше dispose делал
      // синхронный запись в ValueNotifier во время build/teardown и падал.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump(Duration.zero);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(errors, isEmpty);
      expect(appScrollActive.value, isFalse);
    },
  );

  testWidgets(
    'AppSurface сохраняет размытие и цвет при активной прокрутке без моргания',
    (tester) async {
      addTearDown(() => appScrollActive.value = false);
      const tint = Color(0xB32B2321);
      await tester.pumpWidget(
        _wrapApp(
          BackdropGroup(
            child: AppSurface(
              radius: 24,
              blurSigma: 16,
              color: tint,
              child: const SizedBox(width: 200, height: 64),
            ),
          ),
        ),
      );

      final blurIdle = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      final matIdle = tester.widget<Material>(
        find.descendant(
          of: find.byType(AppSurface),
          matching: find.byType(Material),
        ),
      );
      expect(blurIdle.enabled, isTrue);
      expect(matIdle.color, tint);

      appScrollActive.value = true;
      await tester.pump();

      final blurScrolling = tester.widget<BackdropFilter>(
        find.byType(BackdropFilter),
      );
      final matScrolling = tester.widget<Material>(
        find.descendant(
          of: find.byType(AppSurface),
          matching: find.byType(Material),
        ),
      );
      expect(blurScrolling.enabled, isTrue);
      expect(matScrolling.color, tint);
    },
  );

  testWidgets(
    'TrackCover и BlurredCover игнорируют битый data URI без FormatException (BUG-22)',
    (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          const Column(
            children: [
              TrackCover(
                url: 'data:image/png;base64,not-valid-base64!!!',
                size: 56,
              ),
              Expanded(
                child: BlurredCover(
                  url: 'data:image/png;base64,not-valid-base64!!!',
                  blur: false,
                  opacity: 0.5,
                ),
              ),
              Expanded(
                child: BlurredCover(
                  url: 'data:image/png;base64,not-valid-base64!!!',
                  blur: true,
                  opacity: 0.5,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    },
  );

  testWidgets(
    'CacheTile корректно считает размер кэша и переносит размонтирование во время измерения (BUG-22)',
    (tester) async {
      final tempRoot = Directory.systemTemp.createTempSync('mimiko_cache_');
      final cacheDir = Directory(p.join(tempRoot.path, 'libCachedImageData'))
        ..createSync(recursive: true);
      File(p.join(cacheDir.path, 'cover.bin'))
          .writeAsBytesSync(List<int>.filled(2048, 7));

      addTearDown(() async {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appServicesProvider.overrideWithValue(services)],
          child: _wrapApp(CacheTile(tempDirectory: () async => tempRoot)),
        ),
      );
      for (var i = 0; i < 20 && find.text('—').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }

      expect(find.text('2 КБ'), findsOneWidget);

      // Размонтируем прямо во время жизни state — никаких ошибок после await.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MiniPlayerHost внутри ShellMiniPlayerScope не рисует второй MiniPlayer (BUG-21)',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      const snap = PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't_1',
          title: 'Трек',
          artist: 'Артист',
        ),
        queue: ['t_1'],
        index: 0,
      );

      Widget harness({required bool insideShell}) => ProviderScope(
            overrides: [
              appServicesProvider.overrideWithValue(services),
              prefsProvider.overrideWith(_FixedPrefsController.new),
              playbackControllerProvider.overrideWithValue(
                _FakePlaybackController(),
              ),
              playerSnapshotProviderValue.overrideWithValue(snap),
            ],
            child: _wrapApp(
              insideShell
                  ? const ShellMiniPlayerScope(
                      child: MiniPlayerHost(child: Text('body')),
                    )
                  : const MiniPlayerHost(child: Text('body')),
            ),
          );

      await tester.pumpWidget(harness(insideShell: false));
      await tester.pump();
      expect(find.byType(MiniPlayer), findsOneWidget);

      await tester.pumpWidget(harness(insideShell: true));
      await tester.pump();
      expect(find.byType(MiniPlayer), findsNothing);
    },
  );
}
