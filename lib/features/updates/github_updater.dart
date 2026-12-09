import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/platform/mimiko_platform.dart';

/// Что именно пошло не так при проверке или скачивании. UI переводит код
/// в понятную строку, чтобы сервис не зависел от локализации.
enum UpdateFailure {
  unauthorized,
  notFound,
  noAsset,
  noDigest,
  checksum,
  network,
  unknown,
}

class UpdateException implements Exception {
  const UpdateException(this.kind, [this.details]);

  final UpdateFailure kind;
  final String? details;

  @override
  String toString() =>
      'UpdateException($kind${details == null ? '' : ': $details'})';
}

/// Релиз приватного репозитория с готовым APK.
class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.tag,
    required this.assetId,
    required this.assetName,
    required this.assetApiUrl,
    required this.size,
    required this.digest,
    this.webUrl,
    this.notes,
  });

  final String version;
  final String tag;
  final int assetId;
  final String assetName;
  final String assetApiUrl;
  final int size;
  final String? digest;
  final String? webUrl;
  final String? notes;

  bool isNewerThan(String currentVersion) =>
      compareVersions(version, currentVersion) > 0;

  static UpdateRelease? fromReleaseJson(Map<String, Object?> json) {
    final tag = json['tag_name'];
    if (tag is! String || tag.trim().isEmpty) return null;
    final assets = json['assets'];
    if (assets is! List) return null;
    Map<Object?, Object?>? apk;
    for (final asset in assets) {
      if (asset is Map &&
          asset['name'] is String &&
          GithubUpdater.isSafeAssetName(asset['name']! as String)) {
        apk = asset;
        break;
      }
    }
    if (apk == null) return null;
    final url = apk['url'];
    final id = apk['id'];
    if (url is! String || !GithubUpdater.isAllowedAssetUrl(url) || id is! num) {
      return null;
    }
    final rawWebUrl = json['html_url'];
    final webUrl =
        rawWebUrl is String && GithubUpdater.isAllowedWebUrl(rawWebUrl)
        ? rawWebUrl
        : null;
    final notes = json['body'];
    return UpdateRelease(
      version: tag.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      tag: tag.trim(),
      assetId: id.toInt(),
      assetName: apk['name']! as String,
      assetApiUrl: url,
      size: (apk['size'] as num?)?.toInt() ?? 0,
      digest: apk['digest'] is String ? apk['digest']! as String : null,
      webUrl: webUrl,
      notes: notes is String && notes.trim().isNotEmpty ? notes.trim() : null,
    );
  }
}

/// Сравнение версий по числовым сегментам. `1.3.0+6` и `v1.3.0` равны;
/// `1.3.1-beta` считается старше `1.3.0`, но младше `1.3.1`.
int compareVersions(String a, String b) {
  String stripLeading(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
      .split('+')
      .first;

  List<int> numbers(String withoutBuild) {
    final core = withoutBuild.split('-').first;
    return [for (final part in core.split('.')) int.tryParse(part) ?? 0];
  }

  String? preRelease(String withoutBuild) {
    final idx = withoutBuild.indexOf('-');
    return idx < 0 ? null : withoutBuild.substring(idx + 1);
  }

  int comparePre(String left, String right) {
    final aParts = left.split('.');
    final bParts = right.split('.');
    final len = aParts.length > bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < len; i++) {
      if (i >= aParts.length) return -1;
      if (i >= bParts.length) return 1;
      final aInt = int.tryParse(aParts[i]);
      final bInt = int.tryParse(bParts[i]);
      if (aInt != null && bInt != null) {
        final cmp = aInt.compareTo(bInt);
        if (cmp != 0) return cmp;
      } else if (aInt != null || bInt != null) {
        return aInt != null ? -1 : 1;
      } else {
        final cmp = aParts[i].compareTo(bParts[i]);
        if (cmp != 0) return cmp;
      }
    }
    return 0;
  }

  final leftNorm = stripLeading(a);
  final rightNorm = stripLeading(b);
  final left = numbers(leftNorm);
  final right = numbers(rightNorm);
  final length = left.length > right.length ? left.length : right.length;
  for (var index = 0; index < length; index++) {
    final first = index < left.length ? left[index] : 0;
    final second = index < right.length ? right[index] : 0;
    if (first != second) return first.compareTo(second);
  }
  final leftPre = preRelease(leftNorm);
  final rightPre = preRelease(rightNorm);
  if (leftPre == null && rightPre == null) return 0;
  if (leftPre != null && rightPre == null) return -1;
  if (leftPre == null && rightPre != null) return 1;
  return comparePre(leftPre!, rightPre!);
}

/// Проверка обновлений в приватных релизах GitHub.
///
/// Репозиторий открыт: релизы читаются без авторизации.
class GithubUpdater {
  GithubUpdater({Dio? dio})
    : _ownsDio = dio == null,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 10),
              headers: {
                'Accept': 'application/vnd.github+json',
                'X-GitHub-Api-Version': '2022-11-28',
              },
            ),
          );

  static const repository = 'krinix1337/mimikoPlayer';
  static const _allowedAssetHosts = {
    'api.github.com',
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  final bool _ownsDio;
  final Dio _dio;

  /// Разрешены только односегментные имена APK без разделителей пути и `..`.
  static bool isSafeAssetName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed != name) return false;
    if (!trimmed.toLowerCase().endsWith('.apk')) return false;
    if (trimmed.contains('/') ||
        trimmed.contains(r'\') ||
        trimmed.contains('..')) {
      return false;
    }
    return p.basename(trimmed) == trimmed;
  }

  static bool isAllowedAssetUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    return _allowedAssetHosts.contains(uri.host.toLowerCase());
  }

  static bool isAllowedWebUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https') return false;
    return uri.host.toLowerCase() == 'github.com';
  }

  void dispose() {
    if (_ownsDio) _dio.close(force: true);
  }

  /// Последний опубликованный релиз независимо от того, новее он или нет.
  /// Сравнение с установленной версией делает UI: так можно показать
  /// описание последнего релиза, даже когда обновляться не нужно.
  Future<UpdateRelease?> latest() async {
    final data = await _latestRelease();
    final release = UpdateRelease.fromReleaseJson(data);
    if (release == null) throw const UpdateException(UpdateFailure.noAsset);
    return release;
  }

  /// Возвращает уже скачанный и проверенный по SHA-256 APK для [release],
  /// если пользователь закрыл экран «Обновления» и вернулся позже.
  static Future<File?> findDownloaded(
    UpdateRelease release, {
    Directory? rootDir,
  }) async {
    final digest = release.digest;
    if (digest == null || digest.trim().isEmpty) return null;
    if (!isSafeAssetName(release.assetName)) return null;
    final root = rootDir ?? await getTemporaryDirectory();
    final file = File(p.join(root.path, 'updates', release.assetName));
    if (!await file.exists()) return null;
    if (await file.length() == 0) return null;
    if (!await verifyDigest(file, digest)) return null;
    return file;
  }

  Future<File> download({
    required UpdateRelease release,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
    bool reuseCached = true,
  }) async {
    final digest = release.digest;
    if (digest == null || digest.trim().isEmpty) {
      throw const UpdateException(UpdateFailure.noDigest);
    }
    if (!isSafeAssetName(release.assetName) ||
        !isAllowedAssetUrl(release.assetApiUrl)) {
      throw const UpdateException(UpdateFailure.unknown, 'invalid release');
    }
    final root = await getTemporaryDirectory();
    if (reuseCached) {
      final cached = await findDownloaded(release, rootDir: root);
      if (cached != null) {
        final size = await cached.length();
        onProgress(size, size);
        return cached;
      }
    }
    final dir = Directory(p.join(root.path, 'updates'));
    await dir.create(recursive: true);
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
        await entity.delete();
      }
    }
    final file = File(p.join(dir.path, release.assetName));
    Future<void> cleanupPartial() async {
      if (await file.exists()) await file.delete();
    }

    try {
      await _dio.download(
        release.assetApiUrl,
        file.path,
        cancelToken: cancelToken,
        options: Options(headers: {'Accept': 'application/octet-stream'}),
        onReceiveProgress: onProgress,
      );
    } on DioException catch (error) {
      await cleanupPartial();
      if (CancelToken.isCancel(error)) rethrow;
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) {
        throw const UpdateException(UpdateFailure.unauthorized);
      }
      if (status == 404) {
        throw const UpdateException(UpdateFailure.notFound);
      }
      throw UpdateException(UpdateFailure.network, error.message);
    } on Object {
      await cleanupPartial();
      rethrow;
    }
    if (!await verifyDigest(file, digest)) {
      await cleanupPartial();
      throw const UpdateException(UpdateFailure.checksum);
    }
    return file;
  }

  Future<Map<String, Object?>> _latestRelease() async {
    try {
      final response = await _dio.get<Object?>(
        'https://api.github.com/repos/$repository/releases/latest',
      );
      final data = response.data;
      if (data is Map<String, Object?>) return data;
      if (data is Map) {
        return {
          for (final entry in data.entries) entry.key.toString(): entry.value,
        };
      }
      throw const UpdateException(UpdateFailure.unknown);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) {
        throw const UpdateException(UpdateFailure.unauthorized);
      }
      if (status == 404) {
        throw const UpdateException(UpdateFailure.notFound);
      }
      throw UpdateException(UpdateFailure.network, error.message);
    }
  }

  /// SHA-256 из поля digest GitHub API. Читает файл потоком, не поднимая
  /// 70-мегабайтный APK в память целиком.
  static Future<bool> verifyDigest(File file, String expected) async {
    final normalized = expected.trim().toLowerCase().replaceFirst(
      'sha256:',
      '',
    );
    if (normalized.isEmpty) return false;
    final actual = (await sha256.bind(file.openRead()).first).toString();
    return actual == normalized;
  }

  static String formatMb(int bytes) =>
      (bytes / (1024 * 1024)).toStringAsFixed(1);
}

/// Номер новой версии, если на GitHub есть релиз новее установленного.
/// Проверяется раз за запуск, когда открывают настройки; любая ошибка —
/// просто «нет обновления», значок тогда не показывается.
final updateAvailableProvider = FutureProvider<String?>((ref) async {
  final updater = GithubUpdater();
  try {
    final installed = await MimikoPlatform.appVersion();
    if (installed.isEmpty) return null;
    final latest = await updater.latest();
    return latest != null && latest.isNewerThan(installed)
        ? latest.version
        : null;
  } on Object {
    return null;
  } finally {
    updater.dispose();
  }
});
