import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/logging/app_logger.dart';
import 'lrclib.dart';

/// Musixmatch через API десктоп-клиента: бесплатный токен, самая большая база
/// синхронных текстов. Неофициально — при любой ошибке молча отдаём «нет
/// текста», каскад пойдёт дальше.
class MusixmatchLyrics {
  MusixmatchLyrics({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://apic-desktop.musixmatch.com/ws/1.1',
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              responseType: ResponseType.plain,
              headers: const {
                'Cookie': 'AWSELBCORS=0; AWSELB=0',
                'User-Agent': 'Mozilla/5.0',
              },
            ),
          );

  final Dio _dio;

  static final MusixmatchLyrics shared = MusixmatchLyrics();

  static const _appId = 'web-desktop-app-v1.0';
  static const _empty = Lyrics(lines: [], synced: false);

  String? _token;
  DateTime? _blockedUntil;
  Future<String?>? _tokenInFlight;

  Future<Lyrics> fetch({
    required String title,
    required String artist,
    String? album,
    required Duration duration,
  }) async {
    // После отказа (капча, лимит) не долбим сервис — пауза на 10 минут.
    final blocked = _blockedUntil;
    if (blocked != null && DateTime.now().isBefore(blocked)) return _empty;
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final token = _token ?? await _obtainToken();
        if (token == null) {
          AppLogger.instance.warn('Musixmatch: токен не выдан');
          return _empty;
        }
        final cleanTrack = title
            .replaceAll(RegExp(r'\s*[\(\[](?:feat\.?|ft\.?|explicit|remaster(?:ed)?|live)[^\)\]]*[\)\]]', caseSensitive: false), ' ')
            .replaceAll(RegExp(r'\s+(?:feat\.?|ft\.?)\s+.*$', caseSensitive: false), '')
            .trim();
        final cleanArtist = artist
            .replaceAll(RegExp(r'\s+(?:feat\.?|ft\.?)\s+.*$', caseSensitive: false), '')
            .trim();
        final response = await _dio.get<String>(
          '/macro.subtitles.get',
          queryParameters: {
            'format': 'json',
            'namespace': 'lyrics_richsynched',
            'subtitle_format': 'mxm',
            'app_id': _appId,
            'usertoken': token,
            'q_artist': cleanArtist.isEmpty ? artist : cleanArtist,
            'q_track': cleanTrack.isEmpty ? title : cleanTrack,
            if (album != null && album.isNotEmpty) 'q_album': album,
            'q_duration': duration.inSeconds,
            'f_subtitle_length': duration.inSeconds,
          },
        );
        final rawBody = response.data ?? '';
        final Object? data;
        try {
          data = jsonDecode(rawBody);
        } on FormatException {
          return _empty;
        }
        final status = _status(data);
        if (status != 200) AppLogger.instance.warn('Musixmatch: статус $status');
        if (status == 401) {
          _token = null;
          if (attempt == 0) continue;
          _blockedUntil = DateTime.now().add(const Duration(minutes: 10));
          return _empty;
        }
        final matchedLen = _trackLengthSeconds(data);
        if (duration.inSeconds > 0 &&
            matchedLen != null &&
            matchedLen > 0 &&
            (matchedLen - duration.inSeconds).abs() > 6) {
          AppLogger.instance.info(
            'Musixmatch: пропуск несовпадающей длительности ($matchedLen vs ${duration.inSeconds}s)',
          );
          return _empty;
        }
        final parsed = parseMacro(data);
        if (!parsed.synced) {
          AppLogger.instance.info('Musixmatch: нет синхронного текста');
        }
        return parsed;
      }
      return _empty;
    } on Object catch (error) {
      AppLogger.instance.warn('Musixmatch: $error');
      return _empty;
    }
  }

  Future<String?> _obtainToken() {
    if (_token != null) return Future.value(_token);
    final existing = _tokenInFlight;
    if (existing != null) return existing;
    late final Future<String?> run;
    run = _fetchToken().whenComplete(() {
      if (identical(_tokenInFlight, run)) {
        _tokenInFlight = null;
      }
    });
    _tokenInFlight = run;
    return run;
  }

  Future<String?> _fetchToken() async {
    final response = await _dio.get<String>(
      '/token.get',
      queryParameters: {'app_id': _appId, 'user_language': 'en'},
    );
    final Object? data;
    try {
      data = jsonDecode(response.data ?? '');
    } on FormatException {
      return null;
    }
    final token =
        (((data as Map?)?['message'] as Map?)?['body'] as Map?)?['user_token'];
    if (token is! String || token.isEmpty || token.contains('UpgradeOnly')) {
      _blockedUntil = DateTime.now().add(const Duration(minutes: 10));
      return null;
    }
    _token = token;
    return token;
  }

  static int? _status(Object? data) {
    final header = ((data as Map?)?['message'] as Map?)?['header'];
    final code = (header as Map?)?['status_code'];
    return code is int ? code : null;
  }

  static int? _trackLengthSeconds(Object? data) {
    final calls =
        (((data as Map?)?['message'] as Map?)?['body'] as Map?)?['macro_calls'];
    if (calls is! Map) return null;
    final matcher =
        ((calls['matcher.track.get'] as Map?)?['message'] as Map?)?['body'];
    final track = matcher is Map ? matcher['track'] : null;
    final len = track is Map ? track['track_length'] : null;
    return len is num ? len.round() : int.tryParse('$len');
  }

  /// Разбор ответа macro.subtitles.get: subtitle_body — JSON-строка со
  /// списком `{text, time: {total}}`.
  static Lyrics parseMacro(Object? data) {
    final calls =
        (((data as Map?)?['message'] as Map?)?['body'] as Map?)?['macro_calls'];
    if (calls is! Map) return _empty;
    final subtitles =
        ((calls['track.subtitles.get'] as Map?)?['message'] as Map?)?['body'];
    final list = (subtitles is Map) ? subtitles['subtitle_list'] : null;
    if (list is! List || list.isEmpty) return _empty;
    final body = ((list.first as Map?)?['subtitle'] as Map?)?['subtitle_body'];
    if (body is! String || body.isEmpty) return _empty;
    final Object? items;
    try {
      items = jsonDecode(body);
    } on FormatException {
      return _empty;
    }
    if (items is! List) return _empty;

    final raw = <({Duration start, String text})>[];
    for (final item in items) {
      if (item is! Map) continue;
      final total = (item['time'] as Map?)?['total'];
      final text = '${item['text'] ?? ''}'.trim();
      if (total is! num || !total.isFinite || total < 0 || text.isEmpty) {
        continue;
      }
      raw.add((
        start: Duration(milliseconds: (total * 1000).round()),
        text: text,
      ));
    }
    if (raw.isEmpty) return _empty;
    raw.sort((a, b) => a.start.compareTo(b.start));
    final lines = <LyricLine>[];
    for (var i = 0; i < raw.length; i++) {
      final start = raw[i].start;
      Duration? nextDifferent;
      for (var j = i + 1; j < raw.length; j++) {
        if (raw[j].start > start) {
          nextDifferent = raw[j].start;
          break;
        }
      }
      lines.add(
        LyricLine(
          start: start,
          end: nextDifferent ?? start + const Duration(seconds: 6),
          text: raw[i].text,
        ),
      );
    }
    return Lyrics(
      lines: lines,
      synced: true,
      plain: raw.map((line) => line.text).join('\n'),
    );
  }
}
