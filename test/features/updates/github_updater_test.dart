import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/features/updates/github_updater.dart';

void main() {
  test('числовые версии сравниваются по сегментам', () {
    expect(compareVersions('1.3.1', '1.3.0'), 1);
    expect(compareVersions('v1.3.1', '1.3.0+6'), 1);
    expect(compareVersions('1.3.0', '1.3.0+6'), 0);
    expect(compareVersions('1.3.0-beta', '1.3.0'), -1);
    expect(compareVersions('1.3.0+fix-1', '1.3.0'), 0);
    expect(compareVersions('1.3.1-beta.2', '1.3.1-beta.1'), 1);
    expect(compareVersions('1.3.1-alpha', '1.3.1-beta'), -1);
    expect(compareVersions('1.4', '1.3.9'), 1);
    expect(compareVersions('1.10.0', '1.9.9'), 1);
  });

  test('из релиза выбирается APK и digest', () {
    final release = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.3.1',
      'html_url':
          'https://github.com/krinix1337/mimikoPlayer/releases/tag/v1.3.1',
      'body': 'Исправления',
      'assets': [
        {
          'id': 10,
          'name': 'checksums.txt',
          'size': 12,
          'url': 'https://api.github.com/assets/10',
        },
        {
          'id': 11,
          'name': 'mimikoPlayer-1.3.1.apk',
          'size': 76000000,
          'url': 'https://api.github.com/assets/11',
          'digest': 'sha256:abc',
        },
      ],
    });

    expect(release, isNotNull);
    expect(release!.version, '1.3.1');
    expect(release.assetId, 11);
    expect(release.assetName, 'mimikoPlayer-1.3.1.apk');
    expect(release.assetApiUrl, 'https://api.github.com/assets/11');
    expect(release.digest, 'sha256:abc');
    expect(release.webUrl, contains('/releases/tag/v1.3.1'));
    expect(release.notes, 'Исправления');
    expect(release.isNewerThan('1.3.0'), isTrue);
    expect(release.isNewerThan('1.3.1'), isFalse);
  });

  test('релиз без APK не принимается', () {
    final release = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.3.1',
      'assets': [
        {
          'id': 10,
          'name': 'notes.txt',
          'url': 'https://api.github.com/assets/10',
        },
      ],
    });
    expect(release, isNull);
  });

  test('digest скачанного файла сверяется с SHA-256', () async {
    final file = File(
      '${Directory.systemTemp.path}/mimiko_update_${DateTime.now().microsecondsSinceEpoch}.bin',
    );
    await file.writeAsBytes([1, 2, 3, 4]);
    final digest = sha256.convert([1, 2, 3, 4]).toString();

    expect(await GithubUpdater.verifyDigest(file, 'sha256:$digest'), isTrue);
    expect(
      await GithubUpdater.verifyDigest(file, digest.toUpperCase()),
      isTrue,
    );
    expect(await GithubUpdater.verifyDigest(file, 'sha256:deadbeef'), isFalse);
    await file.delete();
  });

  test('релиз 1.4.3 определяется как обновление поверх 1.4.2', () {
    expect(compareVersions('1.4.3', '1.4.2'), 1);
    expect(compareVersions('1.4.3+16', '1.4.2+15'), 1);
    final release = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.4.3',
      'assets': [
        {
          'id': 42,
          'name': 'mimikoPlayer-1.4.3.apk',
          'size': 71000000,
          'url': 'https://api.github.com/assets/42',
          'digest': 'sha256:00',
        },
      ],
    });
    expect(release, isNotNull);
    expect(release!.isNewerThan('1.4.2'), isTrue);
    expect(release.isNewerThan('1.4.3'), isFalse);
  });

  test('отклоняет небезопасные имена APK и сторонние URL', () {
    final traversal = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.5.1',
      'assets': [
        {
          'id': 1,
          'name': '../evil.apk',
          'url': 'https://api.github.com/assets/1',
        },
      ],
    });
    expect(traversal, isNull);

    final foreignAsset = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.5.1',
      'assets': [
        {
          'id': 2,
          'name': 'mimikoPlayer-1.5.1.apk',
          'url': 'https://evil.example/mimikoPlayer.apk',
        },
      ],
    });
    expect(foreignAsset, isNull);

    final badWebUrl = UpdateRelease.fromReleaseJson({
      'tag_name': 'v1.5.1',
      'html_url': 'javascript:alert(1)',
      'assets': [
        {
          'id': 3,
          'name': 'mimikoPlayer-1.5.1.apk',
          'url': 'https://api.github.com/assets/3',
        },
      ],
    });
    expect(badWebUrl, isNotNull);
    expect(badWebUrl!.webUrl, isNull);
  });

  test('findDownloaded находит уже скачанный APK с совпадающим SHA-256 и отсеивает битый', () async {
    final root = await Directory.systemTemp.createTemp('mimiko_upd_cache_');
    addTearDown(() => root.delete(recursive: true));
    final sep = Platform.pathSeparator;
    final updatesDir = Directory('${root.path}${sep}updates');
    await updatesDir.create(recursive: true);

    final bytes = [10, 20, 30, 40, 50];
    final digest = sha256.convert(bytes).toString();
    final apk = File('${updatesDir.path}${sep}mimikoPlayer-1.5.1.apk');
    await apk.writeAsBytes(bytes);

    final release = UpdateRelease(
      version: '1.5.1',
      tag: 'v1.5.1',
      assetId: 7,
      assetName: 'mimikoPlayer-1.5.1.apk',
      assetApiUrl: 'https://api.github.com/assets/7',
      size: bytes.length,
      digest: 'sha256:$digest',
    );

    final found = await GithubUpdater.findDownloaded(release, rootDir: root);
    expect(found?.path, apk.path);

    // Если файл повреждён — findDownloaded его не возвращает.
    await apk.writeAsBytes([1, 2, 3]);
    expect(
      await GithubUpdater.findDownloaded(release, rootDir: root),
      isNull,
    );
  });
}
