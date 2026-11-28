import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/library_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/catalog/ui/catalog_screens.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';
import 'package:phoneyandex/features/library/track_list_text.dart';
import 'package:phoneyandex/features/library/ui/collection_detail.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';

CollectionRow _row(String artist, String title) => CollectionRow(
  localTrackId: title,
  title: title,
  artist: artist,
  durationSec: 0,
  source: SourceId.yandex,
);

SourceTrack _remote(String id, List<String> artists, String title) => SourceTrack(
  ref: RemoteTrackRef(SourceId.yandex, id),
  title: title,
  artists: artists,
  duration: const Duration(minutes: 3),
);

class _FixedPrefsController extends PrefsController {
  @override
  Prefs build() => const Prefs();
}

void main() {
  test('по строке «исполнитель — трек» для коллекции и пустого списка', () {
    expect(
      trackListText([_row('Кино', 'Группа крови'), _row('', 'Без автора')]),
      'Кино — Группа крови\nБез автора',
    );
    expect(trackListText([_row('   Кино  ', 'Звезда')]), 'Кино — Звезда');
    expect(trackListText(const []), '');
  });

  test('remoteTrackListText форматирует SourceTrack для альбомов (FEAT-01)', () {
    expect(
      remoteTrackListText([
        _remote('1', ['Кино'], 'Группа крови'),
        _remote('2', ['Кино', 'Виктор Цой'], 'Перемен'),
        _remote('3', const [], 'Без автора'),
      ]),
      'Кино — Группа крови\nКино, Виктор Цой — Перемен\nБез автора',
    );
    expect(remoteTrackListText(const []), '');
  });

  testWidgets(
    'copyTrackList и copyRemoteTrackList копируют в буфер и показывают SnackBar на ru и en',
    (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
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

      final rows = [_row('Кино', 'Группа крови'), _row('', 'Без автора')];
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('ru'),
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => copyTrackList(context, rows),
                child: const Text('copy-ru'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('copy-ru'));
      await tester.pumpAndSettle();

      expect(copiedText, 'Кино — Группа крови\nБез автора');
      expect(find.text('Скопировано треков: 2'), findsOneWidget);

      final tracks = [_remote('10', ['Portishead'], 'Roads')];
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('en'),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => copyRemoteTrackList(context, tracks),
                child: const Text('copy-en'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('copy-en'));
      await tester.pumpAndSettle();

      expect(copiedText, 'Portishead — Roads');
      expect(find.text('Copied 1 tracks'), findsOneWidget);
    },
  );

  testWidgets(
    'AlbumScreen показывает кнопку копирования и копирует треки (FEAT-01)',
    (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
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

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      final album = AlbumSnapshot(
        remoteId: 'album-42',
        title: 'Группа крови',
        coverUrl: null,
        year: 1988,
        artists: const ['Кино'],
        tracks: [
          _remote('t1', ['Кино'], 'Группа крови'),
          _remote('t2', ['Кино', 'Цой'], 'Закрой за мной дверь'),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(_FixedPrefsController.new),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            downloadStatusProvider.overrideWith((ref, id) => null),
            isDownloadedProvider.overrideWith((ref, id) => false),
            albumProvider('album-42').overrideWith((ref) async => album),
          ],
          child: const MaterialApp(
            locale: Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AlbumScreen(albumId: 'album-42'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.content_copy_rounded));
      await tester.pumpAndSettle();

      expect(
        copiedText,
        'Кино — Группа крови\nКино, Цой — Закрой за мной дверь',
      );
      expect(find.text('Скопировано треков: 2'), findsOneWidget);
    },
  );

  testWidgets(
    'CollectionKindScreen показывает кнопку копирования и копирует видимые треки (FEAT-01)',
    (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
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

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final services = AppServices.forTesting(db: db);
      addTearDown(services.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appServicesProvider.overrideWithValue(services),
            prefsProvider.overrideWith(_FixedPrefsController.new),
            playerSnapshotProviderValue.overrideWithValue(const PlayerSnapshot()),
            collectionProvider(CollectionKind.recent).overrideWith(
              (ref) async => [_row('Земфира', 'Хочешь?')],
            ),
          ],
          child: const MaterialApp(
            locale: Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CollectionKindScreen(kind: CollectionKind.recent),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.content_copy_rounded));
      await tester.pumpAndSettle();

      expect(copiedText, 'Земфира — Хочешь?');
      expect(find.text('Скопировано треков: 1'), findsOneWidget);
    },
  );
}
