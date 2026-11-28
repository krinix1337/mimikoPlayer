import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phoneyandex/core/platform/mimiko_platform.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/sources/local/local_source.dart';

void main() {
  test('BUG-18: _stableKey всегда укладывается в NAME_MAX (<= 64 символов)', () {
    final longCyrillicPath =
        '/storage/emulated/0/Music/${'ОченьДлинноеНазваниеКириллицейИПапки/' * 12}Трек.mp3';
    final key = LocalSource.stableKeyForTesting(longCyrillicPath);
    expect(key.length, lessThanOrEqualTo(64));
    expect(LocalSource.stableKeyForTesting(longCyrillicPath), key);
  });

  test(
    'BUG-18: LocalSource выгружает обложку на диск, не кэширует сбои тегов и переживает FileSystemException',
    () async {
      LocalSource.clearCacheForTesting();
      final musicDir = await Directory.systemTemp.createTemp('mimiko_local_');
      final artRoot = await Directory.systemTemp.createTemp('mimiko_art_');
      addTearDown(() async {
        LocalSource.clearCacheForTesting();
        await musicDir.delete(recursive: true);
        await artRoot.delete(recursive: true);
      });

      final audio = File(p.join(musicDir.path, 'song.mp3'));
      await audio.writeAsBytes(List.filled(1024, 7));

      var calls = 0;
      final source = LocalSource(
        directoryProvider: () async => musicDir,
        artRootProvider: () async => artRoot,
        mediaInfoReader: (_) async {
          calls++;
          if (calls == 1) return const LocalMediaInfo(failed: true);
          return LocalMediaInfo(
            title: 'Tag Title',
            artist: 'Tag Artist',
            durationMs: 120000,
            art: Uint8List.fromList([1, 2, 3, 4]),
          );
        },
      );

      // Первый сбой не кэшируется — второй скан перечитывает теги.
      final first = await source.search('');
      expect(first.tracks.single.title, 'song');
      final second = await source.search('');
      expect(second.tracks.single.title, 'Tag Title');
      expect(second.tracks.single.coverUrl, startsWith('file://'));

      // Третий скан берёт метаданные и путь к обложке из кэша без нового чтения тегов.
      final third = await source.search('');
      expect(third.tracks.single.title, 'Tag Title');
      expect(calls, 2);

      // Отсутствующий/нечитаемый каталог с FileSystemException возвращает пустой список без падения.
      final broken = LocalSource(
        directoryProvider: () async =>
            throw const FileSystemException('denied', '/no/access'),
      );
      final empty = await broken.getTracksByIds([
        RemoteTrackRef(SourceId.local, audio.path),
      ]);
      expect(empty, isEmpty);
    },
  );
}
