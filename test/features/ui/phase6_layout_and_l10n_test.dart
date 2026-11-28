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
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/features/library/ui/collection_facets.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/features/player/ui/player_screen.dart';
import 'package:phoneyandex/features/settings/ui/settings_screen.dart';
import 'package:phoneyandex/features/updates/github_updater.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/theme/app_theme.dart';
import 'package:phoneyandex/widgets/play_shuffle_row.dart';
import 'package:phoneyandex/widgets/source_label.dart';
import 'package:phoneyandex/widgets/track_badges.dart';
import 'package:phoneyandex/widgets/track_cover.dart';
import 'package:phoneyandex/widgets/two_line_title.dart';

class _TestPlaybackController implements PlaybackController {
  _TestPlaybackController(this._snapshot);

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
  _FixedPrefsController(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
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

void main() {
  testWidgets(
    'PlayerScreen без overflow на узком 360x640 и сохраняет M3-размеры Play на 412x915 (BUG-23)',
    (tester) async {
      final errors = _captureErrors(tester);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      final track = await db.tracksDao.ingest(
        const SourceTrack(
          ref: RemoteTrackRef(SourceId.yandex, 'overflow-check'),
          title: 'Очень длинное название композиции для проверки переноса в две строки',
          artists: ['Первый исполнитель, Второй исполнитель и Приглашённый гость'],
          album: 'Тестовый альбом',
          duration: Duration(minutes: 4, seconds: 12),
          explicitFlag: true,
        ),
      );

      final playback = _TestPlaybackController(
        PlayerSnapshot(
          current: NowPlaying(
            localTrackId: track.localTrackId,
            title:
                'Очень длинное название композиции для проверки переноса в две строки',
            artist:
                'Первый исполнитель, Второй исполнитель и Приглашённый гость',
            explicitFlag: true,
          ),
          queue: [track.localTrackId],
          index: 0,
          playing: false,
          duration: const Duration(minutes: 4, seconds: 12),
          position: const Duration(seconds: 40),
          usedSource: SourceId.yandex,
          quality: Quality.lossless,
        ),
      );
      addTearDown(playback.dispose);

      Widget appWithScaler(double scale) => ProviderScope(
            overrides: [
              appServicesProvider.overrideWithValue(services),
              playbackControllerProvider.overrideWithValue(playback),
              playerSnapshotProviderValue.overrideWithValue(playback.snapshot),
              prefsProvider.overrideWith(
                () => _FixedPrefsController(const Prefs()),
              ),
            ],
            child: MaterialApp(
              locale: const Locale('ru'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: AppTheme.build(Brightness.dark, const Prefs()),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: const Scaffold(body: PlayerScreen()),
            ),
          );

      // 1. Узкий и невысокий телефон 360x640 при масштабе 1.2x.
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(appWithScaler(1.2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(errors, isEmpty);
      final narrowPlaySize = tester.getSize(
        find.byIcon(Icons.play_arrow_rounded).first,
      );
      expect(narrowPlaySize.width, lessThan(40.0));

      // 2. Стандартный экран 412x915 — M3 Expressive габариты не меняются (width = 92 на паузе).
      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpWidget(appWithScaler(1.0));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(errors, isEmpty);
      final playIconBox = find.ancestor(
        of: find.byIcon(Icons.play_arrow_rounded),
        matching: find.byType(AnimatedContainer),
      );
      final stdSize = tester.getSize(playIconBox.first);
      expect(stdSize.width, 92.0);
      expect(stdSize.height, 78.0);
    },
  );

  testWidgets(
    'PlayShuffleRow, карусель поиска и TrackBadges не переполняют 360 dp при крупном шрифте (BUG-23)',
    (tester) async {
      final errors = _captureErrors(tester);

      Widget harness({required Locale locale, required Widget child}) =>
          MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, c) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.35),
              ),
              child: c!,
            ),
            home: Scaffold(body: SizedBox(width: 360, child: child)),
          );

      await tester.pumpWidget(
        harness(
          locale: const Locale('ru'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PlayShuffleRow(onPlay: () {}, onShuffle: () {}),
                const SizedBox(height: 12),
                // Карточка карусели альбомов с увеличенной формулой высоты:
                Builder(
                  builder: (context) => SizedBox(
                    height: (134 +
                            MediaQuery.textScalerOf(context).scale(58))
                        .ceilToDouble(),
                    child: SizedBox(
                      width: 128,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const TrackCover(url: null, size: 128),
                          const SizedBox(height: 6),
                          TwoLineTitle(
                            'Очень длинное название альбома',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Text(
                            'Исполнитель',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: 190,
                  child: Row(
                    children: [
                      const Flexible(
                        child: Text(
                          'Трек с длинным названием',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 132),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: TrackBadges(
                            explicit: true,
                            ai: true,
                            uncensored: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(errors, isEmpty);

      await tester.pumpWidget(
        harness(
          locale: const Locale('en'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PlayShuffleRow(onPlay: () {}, onShuffle: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(errors, isEmpty);
    },
  );

  testWidgets(
    'FacetBar и sourceLabel локализуются на ru и en без русских строк в en (BUG-24)',
    (tester) async {
      final rows = [
        const CollectionRow(
          localTrackId: '1',
          title: 'A',
          artist: 'Artist',
          durationSec: 120,
          source: SourceId.yandex,
        ),
        const CollectionRow(
          localTrackId: '2',
          title: 'B',
          artist: 'Artist',
          durationSec: 120,
          source: SourceId.soundcloud,
        ),
      ];
      const facets = {
        '1': TrackFacet(sources: {SourceId.yandex}),
        '2': TrackFacet(sources: {SourceId.soundcloud}),
      };

      Widget buildFacet(Locale locale) => MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: FacetBar(
                rows: rows,
                facets: facets,
                selected: null,
                onSelect: (_) {},
              ),
            ),
          );

      await tester.pumpWidget(buildFacet(const Locale('en')));
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Yandex Music'), findsOneWidget);
      expect(find.text('SoundCloud'), findsOneWidget);
      expect(find.text('Всё'), findsNothing);
      expect(find.text('Яндекс Музыка'), findsNothing);

      final ctxEn = tester.element(find.byType(FacetBar));
      final lEn = AppLocalizations.of(ctxEn);
      expect(sourceLabel(lEn, SourceId.yandex), 'Yandex Music');
      expect(sourceLabel(lEn, SourceId.local), 'File');
      expect(
        sourceLabel(lEn, SourceId.local, localAsCollection: true),
        'Files',
      );
      expect(sourceLabel(lEn, SourceId.youtube), 'Source removed');

      await tester.pumpWidget(buildFacet(const Locale('ru')));
      expect(find.text('Всё'), findsOneWidget);
      expect(find.text('Яндекс Музыка'), findsOneWidget);

      final ctxRu = tester.element(find.byType(FacetBar));
      final lRu = AppLocalizations.of(ctxRu);
      expect(sourceLabel(lRu, SourceId.yandex), 'Яндекс Музыка');
      expect(sourceLabel(lRu, SourceId.local), 'Файл');
      expect(
        sourceLabel(lRu, SourceId.local, localAsCollection: true),
        'Файлы',
      );
      expect(sourceLabel(lRu, SourceId.youtube), 'Источник удалён');
    },
  );

  testWidgets(
    'Аккаунт и сервисы: компактная кнопка (40 dp) в шапке не перетягивает заголовок (ru/en)',
    (tester) async {
      final errors = _captureErrors(tester);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      Widget buildApp({
        required Locale locale,
        required AuthState auth,
      }) =>
          ProviderScope(
            key: ValueKey('${locale.languageCode}-${auth.runtimeType}'),
            overrides: [
              appServicesProvider.overrideWithValue(services),
              prefsProvider.overrideWith(
                () => _FixedPrefsController(const Prefs(spinCookies: false)),
              ),
              updateAvailableProvider.overrideWith((_) async => null),
              yandexAuthStateProvider.overrideWith((_) => Stream.value(auth)),
              collectionProvider.overrideWith((_, _) async => const []),
              playlistsProvider.overrideWith((_) async => const []),
            ],
            child: MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: AppTheme.build(
                Brightness.dark,
                const Prefs(spinCookies: false),
              ),
              home: const SettingsScreen(),
            ),
          );

      Future<void> openAccount(String title) async {
        final target = find.text(title);
        await tester.scrollUntilVisible(target, 200);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // 1. Не вошёл в аккаунт (ru, ширина телефона 395x800).
      tester.view.physicalSize = const Size(395, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        buildApp(locale: const Locale('ru'), auth: const AuthUnknown()),
      );
      await tester.pump();
      await openAccount('Аккаунт и сервисы');

      final signInBtn = find.ancestor(
        of: find.text('Войти'),
        matching: find.byType(FilledButton),
      );
      expect(signInBtn, findsOneWidget);
      expect(tester.getSize(signInBtn).height, 40.0);
      expect(find.text('Войти в Яндекс'), findsNothing);
      expect(find.text('Яндекс Музыка'), findsWidgets);

      // 2. Вошёл в аккаунт (ru, узкий экран 360x640).
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpWidget(
        buildApp(
          locale: const Locale('ru'),
          auth: AuthReady(
            uid: '1',
            login: 'tester',
            hasPlus: true,
            accessTokenExpiresAt: DateTime(2030),
          ),
        ),
      );
      await tester.pump();
      await openAccount('Аккаунт и сервисы');

      final signOutBtn = find.ancestor(
        of: find.text('Выйти'),
        matching: find.byType(OutlinedButton),
      );
      expect(signOutBtn, findsOneWidget);
      expect(tester.getSize(signOutBtn).height, 40.0);

      // 3. Английская локаль (en, 395x800).
      tester.view.physicalSize = const Size(395, 800);
      await tester.pumpWidget(
        buildApp(locale: const Locale('en'), auth: const AuthUnknown()),
      );
      await tester.pump();
      await openAccount('Account & services');

      final signInEnBtn = find.ancestor(
        of: find.text('Sign in'),
        matching: find.byType(FilledButton),
      );
      expect(signInEnBtn, findsOneWidget);
      expect(tester.getSize(signInEnBtn).height, 40.0);
      expect(errors, isEmpty);
    },
  );
}
