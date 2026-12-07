import 'dart:async';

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
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/player_screen.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/lyrics/lrclib.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/widgets/track_cover.dart';

class _FakePlaybackController implements PlaybackController {
  _FakePlaybackController(this._snapshot);

  final _controller = StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snapshot;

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
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async {}

  @override
  Future<void> togglePlay() async =>
      emit(_snapshot.copyWith(playing: !_snapshot.playing));

  @override
  Future<void> seek(Duration position) async =>
      emit(_snapshot.copyWith(position: position));

  @override
  Future<void> skipNext() async {
    if (_snapshot.index + 1 < _snapshot.queue.length) {
      emit(_snapshot.copyWith(index: _snapshot.index + 1));
    }
  }

  @override
  Future<void> skipPrevious() async {
    if (_snapshot.index > 0) {
      emit(_snapshot.copyWith(index: _snapshot.index - 1));
    }
  }

  @override
  Future<void> skipToIndex(int displayIndex) async =>
      emit(_snapshot.copyWith(index: displayIndex));

  @override
  Future<void> setRepeat(PlaybackRepeat value) async =>
      emit(_snapshot.copyWith(repeat: value));

  @override
  Future<void> setShuffle(PlaybackShuffle value) async =>
      emit(_snapshot.copyWith(shuffle: value));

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

  int loadMoreCalls = 0;

  @override
  Future<void> dropCurrent() async {}

  @override
  Future<void> loadMoreRadio() async {
    loadMoreCalls++;
  }
}

class _FixedPrefsController extends PrefsController {
  _FixedPrefsController(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

void main() {
  testWidgets(
    'PlayerScreen одновременно создаёт тикеры свайпа и закрытия без FlutterError (BUG-02)',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      final one = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.local, '/music/one.mp3'),
          title: 'Первый трек',
          artists: ['Тестовый артист'],
          album: 'Альбом',
          duration: Duration(minutes: 3),
        ),
      );
      final two = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.local, '/music/two.mp3'),
          title: 'Второй трек',
          artists: ['Тестовый артист'],
          album: 'Альбом',
          duration: Duration(minutes: 4),
        ),
      );

      final playback = _FakePlaybackController(
        PlayerSnapshot(
          current: NowPlaying(
            localTrackId: one.localTrackId,
            title: 'Первый трек',
            artist: 'Тестовый артист',
          ),
          queue: [one.localTrackId, two.localTrackId],
          index: 0,
          playing: true,
          duration: const Duration(minutes: 3),
          position: const Duration(seconds: 30),
          usedSource: SourceId.local,
          quality: Quality.high,
        ),
      );
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.build(Brightness.dark, const Prefs()),
            home: const Scaffold(body: PlayerScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Сначала вертикально потянем и отпустим экран (_dismissController.reverse),
      // затем горизонтально свайпнем обложку (_settleController.forward) —
      // оба AnimationController в _PlayerScreenState работают без конфликта.
      final screenFinder = find.byType(PlayerScreen);
      await tester.drag(screenFinder, const Offset(0, 60));
      await tester.pump(const Duration(milliseconds: 30));
      await tester.drag(screenFinder, const Offset(-80, 0));
      await tester.pumpAndSettle();

      expect(
        errors.where(
          (e) =>
              e.exceptionAsString().contains('SingleTickerProviderStateMixin'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Очередь волны подгружает следующую пачку при прокрутке вниз, а лист плейлистов тянется вверх и показывает обложки',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      // Засеем 20 треков в очередь волны + 1 плейлист с обложкой.
      final queueIds = <String>[];
      for (var i = 0; i < 20; i++) {
        final t = await db.tracksDao.ingest(
          SourceTrack(
            ref: RemoteTrackRef(SourceId.yandex, 'wave_$i'),
            title: 'Волна $i',
            artists: const ['Исполнитель'],
            coverUrl: 'https://example.com/c$i.jpg',
            duration: const Duration(minutes: 3),
          ),
        );
        queueIds.add(t.localTrackId);
      }

      final plId = await db.libraryDao.createLocalPlaylist('Мой микс');
      await db.libraryDao.appendPlaylistTrack(
        playlistId: plId,
        localTrackId: queueIds.first,
        sourceId: SourceId.yandex.wire,
        remoteId: 'wave_0',
      );

      final playback = _FakePlaybackController(
        PlayerSnapshot(
          current: NowPlaying(
            localTrackId: queueIds.first,
            title: 'Волна 0',
            artist: 'Исполнитель',
          ),
          queue: queueIds,
          index: 0,
          playing: false,
          isRadio: true,
          usedSource: SourceId.yandex,
          quality: Quality.high,
        ),
      );
      addTearDown(playback.dispose);

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.build(Brightness.dark, const Prefs()),
            home: const Scaffold(body: PlayerScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Очередь: открывается по центру, при прокрутке к низу зовёт loadMoreRadio.
      await tester.tap(find.byIcon(Icons.queue_music_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      await tester.fling(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(ListView),
        ),
        const Offset(0, -1600),
        2000,
      );
      await tester.pumpAndSettle();
      expect(playback.loadMoreCalls, greaterThan(0));

      // Закрываем очередь (после fling на 0.96 верх листа у 32 px; y=10 — зона scrim).
      await tester.tapAt(const Offset(200, 10));
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsNothing);

      // 2. Добавить в плейлист: такой же DraggableScrollableSheet, тянется вверх + обложка у «Мой микс».
      await tester.tap(find.byIcon(Icons.playlist_add_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      final sheetBefore = tester.getSize(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(Column),
        ).first,
      );
      expect(sheetBefore.height, lessThan(600));
      await tester.drag(find.text('Добавить в плейлист'), const Offset(0, -300));
      await tester.pumpAndSettle();
      final sheetAfter = tester.getSize(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(Column),
        ).first,
      );
      expect(sheetAfter.height, greaterThan(sheetBefore.height));

      expect(find.text('Мой микс'), findsOneWidget);
      final tile = find.ancestor(
        of: find.text('Мой микс'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: tile, matching: find.byType(TrackCover)),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'PlayerScreen: переключение текста поверх обложки и разворачивание на весь экран',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      final track = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.local, '/music/lyrics_song.mp3'),
          title: 'Трек с текстом',
          artists: ['Артист'],
          duration: Duration(minutes: 3),
        ),
      );
      final initial = PlayerSnapshot(
        current: NowPlaying(
          localTrackId: track.localTrackId,
          title: 'Трек с текстом',
          artist: 'Артист',
        ),
        queue: [track.localTrackId],
        index: 0,
        playing: false,
        duration: const Duration(minutes: 3),
        position: const Duration(seconds: 5),
        usedSource: SourceId.local,
        quality: Quality.high,
      );
      final playback = _FakePlaybackController(initial);
      addTearDown(playback.dispose);

      final lyrics = LrcLib.parse({
        'syncedLyrics': '[00:00.00]Первая строка\n[00:15.00]Вторая строка',
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            playbackControllerProvider.overrideWithValue(playback),
            playerSnapshotProviderValue.overrideWithValue(initial),
            prefsProvider.overrideWith(() => _FixedPrefsController(const Prefs())),
            trackLyricsProvider.overrideWith((ref, id) async => lyrics),
          ],
          child: MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.build(Brightness.dark, const Prefs()),
            home: const PlayerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // До нажатия кнопки текста обложка на месте, а кнопка «на весь экран» скрыта.
      expect(find.byIcon(Icons.open_in_full_rounded), findsNothing);

      // 1. Включаем текст — он появляется в области обложки с кнопкой fullscreen.
      await tester.tap(find.byIcon(Icons.lyrics_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);
      expect(find.text('Первая строка'), findsWidgets);

      // 2. Открываем на весь экран — пропадают кнопки управления плеером.
      await tester.tap(find.byIcon(Icons.open_in_full_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close_fullscreen_rounded), findsOneWidget);
      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded).hitTestable(), findsNothing);

      // 3. Возвращаемся из полного экрана и закрываем текст обратно к обложке.
      await tester.tap(find.byIcon(Icons.close_fullscreen_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.lyrics_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.open_in_full_rounded), findsNothing);
    },
  );
}
