import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../logging/app_logger.dart';
import 'atomic_cache.dart';

/// Незацензуренные версии треков из открытой базы FckCensorData.
///
/// База не входит в APK: список и аудио загружаются с GitHub по требованию.
/// Для каждого трека ссылка проверяется запросом Range и кэшируется на
/// сессию; если GitHub недоступен, играет обычная версия Яндекса.
class CensorBase {
  CensorBase._();

  static final CensorBase instance = CensorBase._();

  static const _listSources = [
    'https://raw.githubusercontent.com/Hazzz895/FckCensorData/main/list.json',
    'https://cdn.jsdelivr.net/gh/Hazzz895/FckCensorData@main/list.json',
  ];
  static const _rawPrefix =
      'https://raw.githubusercontent.com/Hazzz895/FckCensorData/refs/heads/main/';
  static const _cdnPrefix =
      'https://cdn.jsdelivr.net/gh/Hazzz895/FckCensorData@main/';
  static const _cacheName = 'fckcensor_list.json';
  static const _cacheTtl = Duration(hours: 24);

  bool enabled = true;

  Map<String, String> _map = const {};
  final Map<String, String> _verified = {};
  final Set<String> _bad = {};
  bool _attempted = false;
  DateTime? _retryAt;
  Future<void>? _loading;
  int _loadEpoch = 0;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 20),
      responseType: ResponseType.plain,
      followRedirects: true,
      validateStatus: (status) => status == 200 || status == 206,
      headers: const {
        'User-Agent': 'mimikoPlayer/1.2.2 (+github.com/krinix1337)',
      },
    ),
  );

  int get tracksCount => _map.length;

  /// Есть ли в базе незацензуренная версия этого трека. Синхронно, для UI.
  bool hasReplacement(String yandexTrackId) =>
      enabled && _map.containsKey(yandexTrackId);

  Future<void> ensureLoaded({bool force = false}) {
    if (force) {
      _loadEpoch++;
      _attempted = false;
      _retryAt = null;
      _loading = null;
      _verified.clear();
      _bad.clear();
    }
    if (_attempted) return Future.value();
    final now = DateTime.now();
    final retryAt = _retryAt;
    if (retryAt != null && now.isBefore(retryAt)) {
      return Future.value();
    }
    if (_loading case final loading?) return loading;
    final epoch = _loadEpoch;
    late final Future<void> future;
    future = _load(epoch).whenComplete(() {
      if (epoch != _loadEpoch) return;
      // Пустая карта означает сетевую ошибку или битый кэш. Повторим позже,
      // а не будем ждать перезапуска приложения.
      _attempted = _map.isNotEmpty;
      _retryAt = _map.isEmpty
          ? DateTime.now().add(const Duration(minutes: 2))
          : null;
      if (identical(_loading, future)) _loading = null;
    });
    _loading = future;
    return future;
  }

  Future<void> _load(int epoch) async {
    final file = await _cacheFile();
    if (file != null && await file.exists()) {
      var fresh = false;
      try {
        final stat = await file.stat();
        fresh = DateTime.now().difference(stat.modified) < _cacheTtl;
        await _read(file, epoch);
        if (epoch != _loadEpoch) return;
        if (fresh && _map.isNotEmpty) {
          _markLoaded();
          return;
        }
      } on Object catch (error) {
        AppLogger.instance.warn('база цензуры из кэша: $error');
      }
      // Кэш устарел, пуст или битый — пробуем обновить. Если сеть недоступна,
      // останется то, что удалось прочитать из старого файла.
      if (!fresh || _map.isEmpty) {
        await _refresh(file, epoch);
      }
    } else if (file != null) {
      await _refresh(file, epoch);
    }
    if (epoch == _loadEpoch) _markLoaded();
  }

  void _markLoaded() {
    AppLogger.instance.info('база цензуры: ${_map.length} треков');
  }

  Future<void> _refresh(File cache, int epoch) async {
    for (final url in _listSources) {
      try {
        final response = await _dio.get<String>(url);
        final raw = response.data;
        if (raw == null || raw.isEmpty) continue;
        final parsed = await Isolate.run(() => parseList(raw));
        if (epoch != _loadEpoch) return;
        if (parsed.isEmpty) continue;
        _map = parsed;
        _verified.clear();
        _bad.clear();
        await writeAtomicCacheFile(cache, raw);
        return;
      } on Object catch (error) {
        AppLogger.instance.warn('база цензуры $url: $error');
      }
    }
  }

  Future<void> _read(File file, int epoch) async {
    final raw = await file.readAsString();
    final parsed = await Isolate.run(() => parseList(raw));
    if (epoch != _loadEpoch) return;
    _map = parsed;
  }

  /// Формат FckCensorData: `{"tracks": {"<yandex id>": "<url>", ...}}`.
  static Map<String, String> parseList(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const {};
    }
    if (decoded is! Map) return const {};
    final tracks = decoded['tracks'];
    if (tracks is! Map) return const {};
    final result = <String, String>{};
    for (final entry in tracks.entries) {
      final value = entry.value;
      if (value is! String || value.isEmpty) continue;
      final uri = Uri.tryParse(value);
      // В базу не должны попадать file:, javascript: и прочие схемы.
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) continue;
      result['${entry.key}'] = value;
    }
    return result;
  }

  /// Проверенная ссылка на незацензуренную версию или null.
  Future<String?> replacementFor(String yandexTrackId) async {
    if (!enabled) return null;
    if (_verified[yandexTrackId] case final url?) return url;
    if (_bad.contains(yandexTrackId)) return null;

    if (!_attempted) {
      // Не задерживаем первый трек на холодном старте: список догрузится
      // в фоне, а пока играет обычная версия Яндекса.
      try {
        await ensureLoaded().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
      } on Object {
        return null;
      }
    }
    final stored = _map[yandexTrackId];
    if (stored == null) return null;

    final candidates = <String>[
      stored,
      if (stored.startsWith(_rawPrefix))
        stored.replaceFirst(_rawPrefix, _cdnPrefix),
    ];
    for (final candidate in candidates.toSet()) {
      if (await _probe(candidate)) {
        _verified[yandexTrackId] = candidate;
        AppLogger.instance.info('цензура: версия без цензуры $yandexTrackId');
        return candidate;
      }
    }
    _bad.add(yandexTrackId);
    AppLogger.instance.warn('цензура: файл $yandexTrackId недоступен');
    return null;
  }

  Future<bool> _probe(String url, {Dio? dio}) async {
    try {
      final response = await (dio ?? _dio).get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          headers: const {'Range': 'bytes=0-2047'},
          validateStatus: (status) => status == 200 || status == 206,
        ),
      );
      final contentType =
          response.headers.value('content-type')?.toLowerCase() ?? '';
      // HTML, JSON и XML с кодом 200 — не аудио, даже если больше 128 байт.
      if (contentType.startsWith('text/') ||
          contentType.contains('html') ||
          contentType.contains('json') ||
          contentType.contains('xml')) {
        await response.data?.stream.listen((_) {}).cancel();
        return false;
      }
      final body = response.data;
      if (body == null) return false;
      final head = <int>[];
      late final StreamSubscription<List<int>> sub;
      final done = Completer<void>();
      sub = body.stream.listen(
        (chunk) {
          for (final b in chunk) {
            head.add(b);
            if (head.length >= 2048) break;
          }
          if (head.length >= 2048) {
            sub.cancel().whenComplete(() {
              if (!done.isCompleted) done.complete();
            });
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
      return isValidAudioProbe(head, contentType: contentType);
    } on Object catch (error) {
      AppLogger.instance.warn('цензура: probe $url: $error');
      return false;
    }
  }

  @visibleForTesting
  Future<bool> probeForTesting(String url, {Dio? dio}) =>
      _probe(url, dio: dio);

  /// Проверяет заголовки и первые байты ответа: отбрасывает JSON/XML/HTML-заглушки.
  @visibleForTesting
  static bool isValidAudioProbe(List<int> bytes, {String contentType = ''}) {
    final ct = contentType.toLowerCase();
    if (ct.startsWith('text/') ||
        ct.contains('html') ||
        ct.contains('json') ||
        ct.contains('xml')) {
      return false;
    }
    if (bytes.length < 128) return false;
    final prefix = String.fromCharCodes(bytes.take(64)).trimLeft();
    if (prefix.startsWith('<') || prefix.startsWith('{')) return false;
    return true;
  }

  Future<File?> _cacheFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, _cacheName));
    } on Object {
      return null;
    }
  }
}
