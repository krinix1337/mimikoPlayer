import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/library_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/discover/ui/discover_screen.dart';
import 'package:phoneyandex/features/library/ui/collection_screen.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/sources/yandex/yandex_station.dart';
import 'package:phoneyandex/theme/app_motion.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/wave_providers.dart';

class _TestPrefs extends PrefsController {
  _TestPrefs(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

class _NoopPlaylistSync extends PlaylistSyncController {
  @override
  DateTime? build() => null;

  @override
  Future<bool> refresh({bool force = false}) async => false;
}

class _TestPlayback implements PlaybackController {
  final _snapshots = StreamController<PlayerSnapshot>.broadcast();
  final List<List<String>> playQueueCalls = [];
  final List<int> playQueueStartIndices = [];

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
    playQueueStartIndices.add(startIndex);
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
  required Locale locale,
  required double textScale,
}) => MediaQuery(
  data: MediaQueryData(
    size: const Size(360, 640),
    textScaler: TextScaler.linear(textScale),
  ),
  child: MaterialApp(
    locale: locale,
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
  testWidgets(
    'DiscoverScreen (M3 Expressive): рендерит секции без переполнения на 360x640 при 1.35x шрифте',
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
                    ref: RemoteTrackRef(SourceId.yandex, '101'),
                    title: 'Очень длинный заголовок первого места в чарте',
                    artists: ['Артист Первый'],
                    duration: Duration(minutes: 3),
                  ),
                ),
                ChartEntry(
                  position: 2,
                  track: SourceTrack(
                    ref: RemoteTrackRef(SourceId.yandex, '102'),
                    title: 'Второй трек',
                    artists: ['Артист Второй'],
                    duration: Duration(minutes: 2, seconds: 45),
                  ),
                ),
              ],
            ),
            newReleasesProvider.overrideWith(
              (_) async => const [
                AlbumBrief(
                  remoteId: 'yandex:al_1',
                  title: 'Длинное название нового альбома 2026',
                  year: 2026,
                  artists: ['Исполнитель релиза'],
                ),
              ],
            ),
            waveStationsProvider.overrideWith(
              (_) async => const [
                WaveStation(id: 'mood:chill', title: 'Спокойная электроника'),
                WaveStation(id: 'genre:rock', title: 'Русский рок'),
                WaveStation(id: WaveStationIds.coolMusic, title: 'Крутая музыка'),
              ],
            ),
            topArtistsProvider.overrideWith(
              (_) async => const [
                ArtistPlaycount(
                  artistId: 1,
                  name: 'Артист Обзора',
                  plays: 14,
                  listenedMs: 1800000,
                  remoteId: 'yandex:42',
                ),
              ],
            ),
          ],
          child: _wrapScreen(
            home: const DiscoverScreen(),
            locale: const Locale('ru'),
            textScale: 1.35,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Что послушать'), findsOneWidget);
      expect(find.text('Очень длинный заголовок первого места в чарте'), findsOneWidget);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -420));
      await tester.pumpAndSettle();

      expect(find.text('Длинное название нового альбома 2026'), findsOneWidget);
      expect(find.text('Спокойная электроника'), findsOneWidget);
      expect(find.text('Русский рок'), findsOneWidget);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -350));
      await tester.pumpAndSettle();

      expect(find.text('Артист Обзора'), findsOneWidget);
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'DiscoverScreen: при ошибке сети показывает карточку повтора вместо пустого экрана',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      var shouldFail = true;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            chartProvider.overrideWith((_) async {
              if (shouldFail) throw Exception('offline');
              return const [
                ChartEntry(
                  position: 1,
                  track: SourceTrack(
                    ref: RemoteTrackRef(SourceId.yandex, '201'),
                    title: 'Вернувшийся хит',
                    artists: ['Исполнитель'],
                    duration: Duration(minutes: 3),
                  ),
                ),
              ];
            }),
            newReleasesProvider.overrideWith((_) async => const []),
            waveStationsProvider.overrideWith((_) async => const []),
            topArtistsProvider.overrideWith((_) async => const []),
          ],
          child: _wrapScreen(
            home: const DiscoverScreen(),
            locale: const Locale('ru'),
            textScale: 1.0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Повторить'), findsOneWidget);
      shouldFail = false;
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();

      expect(find.text('Вернувшийся хит'), findsOneWidget);
    },
  );

  testWidgets(
    'CollectionScreen (M3 Expressive): рендерит героя, артистов и bento-сетку без переполнения и запускает очередь',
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
            playlistSyncProvider.overrideWith(_NoopPlaylistSync.new),
            yandexAuthStateProvider.overrideWith(
              (_) => Stream.value(const AuthUnknown()),
            ),
            collectionProvider.overrideWith((_, kind) async {
              return switch (kind) {
                CollectionKind.liked => const [
                  CollectionRow(
                    localTrackId: 't_1',
                    title: 'Любимый трек',
                    artist: 'Исполнитель 1',
                    durationSec: 180,
                    source: SourceId.yandex,
                  ),
                ],
                CollectionKind.files => const [
                  CollectionRow(
                    localTrackId: 't_f',
                    title: 'Файл',
                    artist: 'Артист',
                    durationSec: 120,
                    source: SourceId.local,
                  ),
                ],
                CollectionKind.recent => const [],
                CollectionKind.disliked => const [],
                CollectionKind.downloaded => const [],
              };
            }),
            playlistsProvider.overrideWith(
              (_) async => const [
                PlaylistOverview(
                  id: 'p_1',
                  title: 'Мой плейлист',
                  kind: 'local',
                  source: 'local',
                  trackCount: 4,
                ),
              ],
            ),
            likedAlbumsProvider.overrideWith(
              (_) async => const [
                LikedAlbumOverview(
                  id: 'a_1',
                  source: SourceId.yandex,
                  remoteAlbumId: 'yandex:10',
                  title: 'Альбом',
                  artistName: 'Артист',
                ),
              ],
            ),
            topArtistsProvider.overrideWith(
              (_) async => const [
                ArtistPlaycount(
                  artistId: 7,
                  name: 'Топ артист',
                  plays: 9,
                  listenedMs: 2400000,
                  remoteId: '777',
                ),
              ],
            ),
          ],
          child: _wrapScreen(
            home: const CollectionScreen(),
            locale: const Locale('ru'),
            textScale: 1.35,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Коллекция'), findsOneWidget);
      expect(find.text('Любимое'), findsOneWidget);
      expect(find.text('Любимый трек'), findsOneWidget);

      await tester.tap(find.byTooltip('Играть'));
      await tester.pump();
      expect(playback.playQueueCalls, [
        ['t_1'],
      ]);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -360));
      await tester.pumpAndSettle();

      expect(find.text('Плейлисты'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Недавние'), findsOneWidget);
      expect(find.text('Скачанное'), findsOneWidget);
      expect(find.text('Файлы'), findsOneWidget);
      expect(find.text('Нелюбимое'), findsOneWidget);
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'тап по карточке в ленте «Любимого» передаёт в очередь все любимые треки, а не только 12 показанных',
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

      final liked25 = [
        for (var i = 0; i < 25; i++)
          CollectionRow(
            localTrackId: 'liked_$i',
            title: 'Трек $i',
            artist: 'Артист $i',
            durationSec: 180,
            source: SourceId.yandex,
          ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(
              () => _TestPrefs(const Prefs(animations: AnimationsSpeed.off)),
            ),
            playbackControllerProvider.overrideWithValue(playback),
            playlistSyncProvider.overrideWith(_NoopPlaylistSync.new),
            yandexAuthStateProvider.overrideWith(
              (_) => Stream.value(const AuthUnknown()),
            ),
            collectionProvider.overrideWith((_, kind) async {
              return kind == CollectionKind.liked ? liked25 : const [];
            }),
            playlistsProvider.overrideWith((_) async => const []),
            likedAlbumsProvider.overrideWith((_) async => const []),
            topArtistsProvider.overrideWith((_) async => const []),
          ],
          child: _wrapScreen(
            home: const CollectionScreen(),
            locale: const Locale('ru'),
            textScale: 1.0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Трек 1'));
      await tester.pump();

      expect(playback.playQueueCalls, hasLength(1));
      expect(playback.playQueueCalls.single, hasLength(25));
      expect(playback.playQueueCalls.single.first, 'liked_0');
      expect(playback.playQueueCalls.single.last, 'liked_24');
      expect(playback.playQueueStartIndices, [1]);
      expect(errors, isEmpty);
    },
  );
}
