import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/core/content/censor_base.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_errors.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/sources/yandex/yandex_api.dart';
import 'package:phoneyandex/sources/yandex/yandex_auth.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';
import 'package:phoneyandex/sources/yandex/yandex_station.dart';
import 'package:phoneyandex/sources/yandex/yandex_stream.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

ResponseBody _json(Object? data, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody _plain(String text, {int status = 200}) =>
    ResponseBody.fromString(text, status);

void main() {
  CensorBase.instance.enabled = false;

  late _Adapter apiAdapter;
  late _Adapter oauthAdapter;
  late YandexApi api;

  setUp(() {
    apiAdapter = _Adapter((_) => _json({'result': {}}));
    oauthAdapter = _Adapter((_) => _json({}));
    final apiDio = Dio(
      BaseOptions(
        baseUrl: 'https://api.music.yandex.net',
        validateStatus: (s) => s != null && s < 600,
      ),
    )..httpClientAdapter = apiAdapter;
    api = YandexApi(dio: apiDio);
  });

  test('YandexApi сохраняет httpStatus на 5xx, читает JSON List и message getAbsolute', () async {
    apiAdapter.handler = (_) => _json({'error': 'server down'}, status: 503);
    final err = await api.get('/chart');
    expect(err.isOk, isFalse);
    expect(err.failure?.reason, SourceFailReason.remoteError);
    expect(err.failure?.httpStatus, 503);

    // Исключение badResponse из чужого Dio также сохраняет statusCode.
    final strictDio = Dio(BaseOptions(baseUrl: 'https://api.music.yandex.net'))
      ..httpClientAdapter = _Adapter(
        (_) => _json({'error': 'bad gateway'}, status: 502),
      );
    final strictErr = await YandexApi(dio: strictDio).get('/chart');
    expect(strictErr.failure?.reason, SourceFailReason.remoteError);
    expect(strictErr.failure?.httpStatus, 502);

    apiAdapter.handler = (_) => _json([
      {'id': 1},
      {'id': 2},
    ]);
    final listRes = await api.get('/raw-list');
    expect(listRes.isOk, isTrue);
    expect(listRes.asList, hasLength(2));

    apiAdapter.handler = (_) => _plain('not-allowed', status: 403);
    final abs = await api.getAbsolute('https://storage.yandex.net/file');
    expect(abs.isOk, isFalse);
    expect(abs.failure?.reason, SourceFailReason.geoBlocked);
    expect(abs.failure?.message, contains('not-allowed'));
  });

  test(
    'YandexStream не падает на пустом <path>, [null] urls и останавливается на 401 в get-file-info',
    () async {
      final stream = YandexStream(api);

      // Пустой <path></path> -> remoteError без RangeError.
      apiAdapter.handler = (opts) {
        if (opts.path.contains('/download-info')) {
          return _json({
            'result': [
              {
                'downloadInfoUrl': 'https://storage/xml',
                'codec': 'mp3',
                'bitrateInKbps': 192,
              },
            ],
          });
        }
        return _plain('<host>cdn</host><path></path><ts>1</ts><s>abc</s>');
      };
      final emptyPathRes = await stream.resolve('10', source: SourceId.yandex);
      expect(emptyPathRes, isA<StreamFailed>());
      expect(
        (emptyPathRes as StreamFailed).failure.reason,
        SourceFailReason.remoteError,
      );

      // get-file-info 401 не дергает второй ключ и не идёт в /download-info.
      var fileInfoHits = 0;
      var downloadInfoHits = 0;
      apiAdapter.handler = (opts) {
        if (opts.path.contains('/get-file-info')) {
          fileInfoHits++;
          return _json({'error': 'expired'}, status: 401);
        }
        if (opts.path.contains('/download-info')) downloadInfoHits++;
        return _json({'result': []});
      };
      final authFail = await stream.resolve(
        '10',
        source: SourceId.yandex,
        preferred: Quality.lossless,
      );
      expect(authFail, isA<StreamFailed>());
      expect(
        (authFail as StreamFailed).failure.reason,
        SourceFailReason.authExpired,
      );
      expect(fileInfoHits, 1);
      expect(downloadInfoHits, 0);

      // [null] в urls не превращается в Uri.parse('null').
      apiAdapter.handler = (opts) {
        if (opts.path.contains('/get-file-info')) {
          return _json({
            'result': {
              'downloadInfo': {
                'codec': 'flac',
                'bitrate': 1000,
                'urls': [null, ''],
              },
            },
          });
        }
        if (opts.path.contains('/download-info')) {
          return _json({
            'result': [
              {
                'downloadInfoUrl': 'https://storage/xml',
                'codec': 'mp3',
                'bitrateInKbps': 320,
              },
            ],
          });
        }
        return _plain('<host>cdn</host><path>/ok</path><ts>1</ts><s>abc</s>');
      };
      final fallback = await stream.resolve(
        '10',
        source: SourceId.yandex,
        preferred: Quality.lossless,
      );
      expect(fallback, isA<StreamReady>());

      // Quality.low выбирает 128 kbps, а не неизвестный битрейт 0.
      final picked = YandexStream.pickVariant([
        {'downloadInfoUrl': '', 'bitrateInKbps': 64, 'codec': 'mp3'},
        {'downloadInfoUrl': 'u0', 'codec': 'aac'},
        {'downloadInfoUrl': 'u128', 'bitrateInKbps': 128, 'codec': 'mp3'},
        {'downloadInfoUrl': 'u320', 'bitrateInKbps': 320, 'codec': 'mp3'},
      ], Quality.low);
      expect(picked?['downloadInfoUrl'], 'u128');
    },
  );

  test(
    'YandexSource прогревает auth, обновляет токен после 401, импортирует смешанные плейлисты и шлёт station',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'expired_tok',
        refreshToken: 'ref_1',
        expiresAtEpochMs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        uid: '77',
        login: 'u',
      );
      final oauthDio = Dio(
        BaseOptions(validateStatus: (s) => s != null && s < 600),
      )..httpClientAdapter = oauthAdapter;
      oauthAdapter.handler = (_) => _json({
        'access_token': 'refreshed_tok',
        'refresh_token': 'ref_2',
        'expires_in': 3600,
      });

      final trackBatches = <List<String>>[];
      String? recordedFeedbackPath;
      Map<String, dynamic>? recordedFeedbackQuery;
      Object? recordedFeedbackBody;
      var feedbackCalls = 0;
      final waveQueues = <String?>[];
      apiAdapter.handler = (opts) {
        if (opts.path.contains('/account/status')) {
          return _json({
            'result': {
              'account': {'uid': 77, 'login': 'u'},
              'plus': {'hasPlus': true},
            },
          });
        }
        if (opts.path.contains('/tracks/10/download-info')) {
          if (api.token == 'expired_tok') {
            return _json({'error': 'expired'}, status: 401);
          }
          return _json({
            'result': [
              {
                'downloadInfoUrl': 'https://storage/xml',
                'codec': 'mp3',
                'bitrateInKbps': 192,
              },
            ],
          });
        }
        if (opts.path.startsWith('https://storage/xml')) {
          return _plain('<host>cdn</host><path>/p</path><ts>1</ts><s>s</s>');
        }
        if (opts.path == '/tracks') {
          final ids = '${opts.queryParameters['track-ids']}'.split(',');
          trackBatches.add(ids);
          return _json({
            'result': [
              for (final id in ids)
                if (id != 'deleted_id') {'id': id, 'title': 'T$id'},
            ],
          });
        }
        if (opts.path == '/users/77/playlists') {
          return _json({
            'result': [
              {
                'kind': 3,
                'title': 'Mix',
                'tracks': [
                  {
                    'id': 1,
                    'track': {'id': '1', 'title': 'Nested', 'durationMs': 1000},
                  },
                  {'id': 'short_2'},
                  {'id': 'deleted_id'},
                ],
              },
            ],
          });
        }
        if (opts.path == '/users/77/likes/tracks') {
          return _json({'error': 'fail'}, status: 500);
        }
        if (opts.path.endsWith('/feedback')) {
          feedbackCalls++;
          recordedFeedbackPath = opts.path;
          recordedFeedbackQuery = Map<String, dynamic>.from(opts.queryParameters);
          recordedFeedbackBody = opts.data;
          return _json({'result': 'ok'});
        }
        if (opts.path.contains('/rotor/station/') &&
            opts.path.endsWith('/tracks')) {
          final q = opts.queryParameters['queue']?.toString();
          waveQueues.add(q);
          final n = waveQueues.length;
          return _json({
            'result': {
              'batchId': 'batch_$n',
              'sequence': [
                {
                  'track': {'id': '${n}0', 'title': 'W$n'},
                },
              ],
            },
          });
        }
        return _json({'result': {}});
      };

      final auth = YandexAuth(db.authDao, api, oauth: oauthDio);
      final source = YandexSource(api: api)..attachAuth(auth);

      // Холодный resolveStream вызывает warmUp(), затем при 401 обновляет токен и повторяет.
      const t10 = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '10'),
        title: 'Song',
        artists: ['A'],
        duration: Duration(minutes: 3),
      );
      final streamRes = await source.resolveStream(t10, preferred: Quality.normal);
      expect(streamRes, isA<StreamReady>());
      expect(api.token, 'refreshed_tok');

      // Смешанный плейлист с удалённым треком импортирует доступные треки.
      final snapshot = await source.getPlaylist('3');
      expect(snapshot?.tracks.map((t) => t.title), ['Nested', 'Tshort_2']);

      // getTracksByIds режет больше 50 id на батчи.
      trackBatches.clear();
      final refs120 = [
        for (var i = 0; i < 120; i++) RemoteTrackRef(SourceId.yandex, 'r$i'),
      ];
      final fetched = await source.getTracksByIds(refs120);
      expect(fetched, hasLength(120));
      expect(trackBatches.map((b) => b.length), [50, 50, 20]);

      // _libraryTracks сбрасывает lastLikesExpected на ошибке.
      source.lastLikesExpected = 99;
      await source.likedTracks();
      expect(source.lastLikesExpected, 0);

      // waveMany сдвигает queue-курсор по батчам и сохраняет batchId.
      final wave = await source.station.waveMany(
        station: 'genre:rock',
        batches: 3,
        target: 5,
        queue: 'init',
      );
      expect(wave.map((t) => t.ref.remoteId), ['10', '20', '30']);
      expect(waveQueues, ['init', '10', '20']);

      // Вне волны feedback не уходит в `user:onyourwave`.
      await source.reportPlaybackEvent(
        t10,
        PlaybackEventType.trackFinished,
        const Duration(minutes: 3),
        station: null,
      );
      expect(feedbackCalls, 0);

      // reportRadioStarted шлёт radioStarted с накопленным batch-id.
      await source.reportRadioStarted('genre:rock');
      expect(recordedFeedbackPath, '/rotor/station/genre:rock/feedback');
      expect(recordedFeedbackQuery?['batch-id'], 'batch_3');
      expect((recordedFeedbackBody as Map?)?['type'], 'radioStarted');

      // reportPlaybackEvent передаёт station и batch-id в URL ротора.
      await source.reportPlaybackEvent(
        t10,
        PlaybackEventType.trackFinished,
        const Duration(minutes: 3),
        station: 'genre:rock',
      );
      expect(recordedFeedbackPath, '/rotor/station/genre:rock/feedback');
      expect(recordedFeedbackQuery?['batch-id'], 'batch_3');
      expect((recordedFeedbackBody as Map?)?['type'], 'trackFinished');

      await source.dispose();
      await auth.dispose();
    },
  );

  test(
    'rotor session/new и session/tracks сохраняют batchId каждого трека и откатываются при 410',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'fresh_tok',
        refreshToken: 'ref_1',
        expiresAtEpochMs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        uid: '77',
        login: 'u',
      );

      final sessionCalls = <(String, Object?)>[];
      var expireNextSessionFeedback = false;

      final apiDio = Dio(
        BaseOptions(
          baseUrl: 'https://api.music.yandex.net',
          validateStatus: (s) => s != null && s < 600,
        ),
      );
      final oauthDio = Dio(
        BaseOptions(validateStatus: (s) => s != null && s < 600),
      )..httpClientAdapter = oauthAdapter;
      final api = YandexApi(token: 'fresh_tok', dio: apiDio);
      apiDio.httpClientAdapter = _Adapter((opts) {
        sessionCalls.add((opts.path, opts.data));
        if (opts.path.contains('/account/status')) {
          return _json({
            'result': {
              'account': {'uid': 77, 'login': 'u'},
              'plus': {'hasPlus': true},
            },
          });
        }
        if (opts.path == '/rotor/session/new') {
          return _json({
            'result': {
              'radioSessionId': 'sess_1',
              'batchId': 'batch_A',
              'sequence': [
                {
                  'track': {'id': '101', 'title': 'T101'},
                },
              ],
            },
          });
        }
        if (opts.path == '/rotor/session/sess_1/tracks') {
          return _json({
            'result': {
              'radioSessionId': 'sess_1',
              'batchId': 'batch_B',
              'sequence': [
                {
                  'track': {'id': '202', 'title': 'T202'},
                },
              ],
            },
          });
        }
        if (opts.path == '/rotor/session/sess_1/feedback') {
          if (expireNextSessionFeedback) {
            return _json({'error': 'gone'}, status: 410);
          }
          return _json({'result': 'ok'});
        }
        return _json({'result': 'ok'});
      });

      final auth = YandexAuth(db.authDao, api, oauth: oauthDio);
      final source = YandexSource(api: api)..attachAuth(auth);

      final wave = await source.station.waveMany(
        batches: 2,
        target: 2,
        freshSession: true,
      );
      expect(wave.map((t) => t.ref.remoteId), ['101', '202']);

      // Трек из 1-й пачки должен отправить batchId первой пачки, а не batch_B.
      await source.reportPlaybackEvent(
        wave.first,
        PlaybackEventType.trackFinished,
        const Duration(minutes: 2),
        station: YandexStation.defaultStation,
      );
      final fb1 =
          sessionCalls
                  .where((c) => c.$1 == '/rotor/session/sess_1/feedback')
                  .last
                  .$2
              as Map?;
      expect(fb1?['batchId'], 'batch_A');
      expect((fb1?['event'] as Map?)?['trackId'], '101');

      // Истечение сессии (410) автоматически откатывается к station feedback.
      expireNextSessionFeedback = true;
      await source.reportPlaybackEvent(
        wave.last,
        PlaybackEventType.skip,
        const Duration(seconds: 5),
        station: YandexStation.defaultStation,
      );
      expect(
        sessionCalls.any(
          (c) => c.$1 == '/rotor/station/user:onyourwave/feedback',
        ),
        isTrue,
      );

      await source.dispose();
      await auth.dispose();
    },
  );

  test(
    'waveMany пропускает excludeIds, переоткрывает зацикленную сессию и не дублирует хвост queue',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'fresh_tok',
        refreshToken: 'ref_1',
        expiresAtEpochMs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        uid: '77',
        login: 'u',
      );

      var newSessionCount = 0;
      List<Object?>? sentQueue;
      final apiDio = Dio(
        BaseOptions(
          baseUrl: 'https://api.music.yandex.net',
          validateStatus: (s) => s != null && s < 600,
        ),
      );
      final oauthDio = Dio(
        BaseOptions(validateStatus: (s) => s != null && s < 600),
      )..httpClientAdapter = oauthAdapter;
      final api = YandexApi(token: 'fresh_tok', dio: apiDio);
      apiDio.httpClientAdapter = _Adapter((opts) {
        if (opts.path == '/rotor/session/new') {
          newSessionCount++;
          return _json({
            'result': {
              'radioSessionId': 'sess_$newSessionCount',
              'batchId': 'b_$newSessionCount',
              'sequence': [
                {
                  'track': {
                    'id': newSessionCount == 1 ? '101' : '303',
                    'title': 'T',
                  },
                },
              ],
            },
          });
        }
        if (opts.path == '/rotor/session/sess_1/tracks') {
          sentQueue = (opts.data as Map?)?['queue'] as List?;
          // Первая сессия зациклилась на уже стоящем в очереди треке 101.
          return _json({
            'result': {
              'radioSessionId': 'sess_1',
              'batchId': 'b_dup',
              'sequence': [
                {
                  'track': {'id': '101', 'title': 'Dup'},
                },
              ],
            },
          });
        }
        if (opts.path == '/rotor/session/sess_2/tracks') {
          return _json({
            'result': {
              'radioSessionId': 'sess_2',
              'batchId': 'b_2_next',
              'sequence': [
                {
                  'track': {'id': '404', 'title': 'Fresh'},
                },
              ],
            },
          });
        }
        return _json({'result': 'ok'});
      });

      final auth = YandexAuth(db.authDao, api, oauth: oauthDio);
      final source = YandexSource(api: api)..attachAuth(auth);

      // Первый запуск открывает sess_1 с треком 101.
      final first = await source.station.waveMany(
        batches: 1,
        target: 1,
        freshSession: true,
      );
      expect(first.map((t) => t.ref.remoteId), ['101']);

      // Докачка с excludeIds={101} и одинаковым queue/queueSeed.last:
      // хвост не дублируется, sess_1 отдаёт только дубль -> переоткрывается sess_2.
      final refill = await source.station.waveMany(
        batches: 2,
        target: 2,
        queue: '101',
        queueSeed: const ['99', '101'],
        excludeIds: const {'101'},
      );
      expect(sentQueue, ['99', '101']);
      expect(newSessionCount, 2);
      expect(refill.map((t) => t.ref.remoteId), ['303', '404']);

      await source.dispose();
      await auth.dispose();
    },
  );
}
