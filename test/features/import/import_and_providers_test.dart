import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/core/content/artist_blocklist.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/import/playlist_link_fetcher.dart';
import 'package:phoneyandex/features/import/track_list_importer.dart';
import 'package:phoneyandex/sources/lyrics/musixmatch.dart';
import 'package:phoneyandex/sources/soundcloud/soundcloud_api.dart';
import 'package:phoneyandex/sources/soundcloud/soundcloud_source.dart';
import 'package:phoneyandex/sources/yandex/yandex_api.dart';
import 'package:phoneyandex/sources/yandex/yandex_auth.dart';
import 'package:phoneyandex/sources/yandex/yandex_source.dart';

class _FnAdapter implements HttpClientAdapter {
  _FnAdapter(this.handler);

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

ResponseBody _jsonBody(Object? data, {int status = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  test(
    'BUG-20: PlaylistLinkFetcher режет хвостовую пунктуацию, отсеивает чужие домены и сохраняет запятые в артистах',
    () async {
      final dio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _FnAdapter((opts) {
          expect('${opts.uri}', 'https://open.spotify.com/embed/playlist/abc');
          return ResponseBody.fromString(
            '<script id="__NEXT_DATA__" type="application/json">'
            '${jsonEncode({
              'props': {
                'pageProps': {
                  'state': {
                    'data': {
                      'entity': {
                        'name': 'My Mix',
                        'trackList': [
                          {'title': 'See You Again', 'subtitle': 'Tyler, The Creator'},
                        ],
                      },
                    },
                  },
                },
              },
            })}</script>',
            200,
          );
        });

      final fetcher = PlaylistLinkFetcher(soundCloud: null, dio: dio);
      addTearDown(fetcher.dispose);

      expect(
        await fetcher.fetch('https://evil-spotify.com/playlist/abc'),
        isNull,
      );

      final parsed = await fetcher.fetch(
        'Смотри (https://open.spotify.com/playlist/abc).',
      );
      expect(parsed, isA<PlaylistLinkRows>());
      final rows = (parsed as PlaylistLinkRows).rows;
      expect(rows, ['Tyler, The Creator - See You Again']);
    },
  );

  test(
    'BUG-20: TrackListImporter не создаёт пустой плейлист при нуле совпадений или отмене',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final apiDio = Dio(
        BaseOptions(
          baseUrl: 'https://api.music.yandex.net',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _FnAdapter((_) => _jsonBody({'result': {}}));
      final yandex = YandexSource(api: YandexApi(dio: apiDio));
      addTearDown(yandex.dispose);

      final importer = TrackListImporter(yandex: yandex, db: db);
      final noMatch = await importer.import(
        title: 'Пусто',
        text: 'Artist - Missing Song',
      );
      expect(noMatch.playlistId, isNull);
      expect(noMatch.matched, 0);
      expect(await db.libraryDao.playlistsOverview(), isEmpty);

      final cancelled = await importer.import(
        title: 'Отмена',
        text: 'Artist - Song',
        isCancelled: () => true,
      );
      expect(cancelled.playlistId, isNull);
      expect(await db.libraryDao.playlistsOverview(), isEmpty);
    },
  );

  test('BUG-20: ArtistBlocklist игнорирует пунктуацию под ключом ""', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await ArtistBlocklist.instance.block(db, '!!! ...');
    expect(ArtistBlocklist.instance.isBlockedName('!!!'), isFalse);
    expect(ArtistBlocklist.instance.isBlocked(['Normal Artist']), isFalse);
  });

  test(
    'BUG-20: importYandexLikes не затирает несинхронизированный локальный дизлайк и removePlaylistsExcept удаляет последний плейлист',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      const track = SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '555'),
        title: 'Track 555',
        artists: ['Band'],
        duration: Duration(minutes: 3),
      );
      final localId = (await db.tracksDao.ingest(track)).localTrackId;
      // Локальный дизлайк без синка (remoteSource: null => syncedToRemote = false).
      await db.libraryDao.setLike(localId, -1);

      final apiDio = Dio(
        BaseOptions(
          baseUrl: 'https://api.music.yandex.net',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _FnAdapter((opts) {
        if (opts.path == '/account/status') {
          return _jsonBody({
            'result': {
              'account': {'uid': 1, 'login': 'u'},
              'plus': {'hasPlus': true},
            },
          });
        }
        if (opts.path == '/users/1/likes/tracks') {
          return _jsonBody({
            'result': {
              'library': {
                'tracks': [
                  {'id': 555, 'albumId': 1},
                ],
              },
            },
          });
        }
        if (opts.path == '/tracks') {
          return _jsonBody({
            'result': [
              {'id': '555', 'title': 'Track 555', 'durationMs': 180000},
            ],
          });
        }
        return _jsonBody({'result': {}});
      });
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'tok',
        uid: '1',
        login: 'u',
      );
      final auth = YandexAuth(db.authDao, YandexApi(dio: apiDio));
      await auth.restore();
      final source = YandexSource(api: YandexApi(token: 'tok', dio: apiDio))
        ..attachAuth(auth);
      addTearDown(() async {
        await source.dispose();
        await auth.dispose();
      });

      await importYandexLikes(source: source, db: db);
      expect(await db.libraryDao.likeState(localId), -1);

      // removePlaylistsExcept с пустым keepIds сносит последний плейлист Яндекса.
      await db.libraryDao.importPlaylist(
        source: SourceId.yandex,
        snapshot: const PlaylistSnapshot(
          remotePlaylistId: '99',
          title: 'Last',
          tracks: [track],
        ),
      );
      expect(await db.libraryDao.removePlaylistsExcept({}), 1);
      expect(await db.libraryDao.playlistsOverview(), isEmpty);
    },
  );

  test(
    'BUG-18 & BUG-19 доп: SoundCloud _resolveClientId/playlistRows/seedFor и Musixmatch retry 401/single token',
    () async {
      // 1. SoundCloudApi не кэширует fallback при null (429/сеть).
      var step = 0;
      final scDio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _FnAdapter((opts) {
          step++;
          if (step == 1) return _jsonBody({}, status: 429);
          if (opts.uri.host == 'soundcloud.com') {
            return ResponseBody.fromString('no client', 500);
          }
          if (opts.queryParameters['client_id'] != null) {
            return _jsonBody({'collection': []}, status: 200);
          }
          return _jsonBody({}, status: 500);
        });
      final scApi = SoundCloudApi(dio: scDio);
      expect(await scApi.ensureClientId(), isNull);
      expect(await scApi.ensureClientId(), isNotNull);

      // 2. SoundCloudSource.playlistRows сохраняет автора при дефисе в названии.
      final scRowDio =
          Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
            ..httpClientAdapter = _FnAdapter((opts) {
              if ('${opts.uri}'.contains('/resolve')) {
                return _jsonBody({
                  'title': 'SC Set',
                  'tracks': [
                    {
                      'id': 1,
                      'title': 'Midnight - Radio Edit',
                      'publisher_metadata': {'artist': 'The Midnight'},
                    },
                  ],
                });
              }
              return _jsonBody({'collection': []});
            });
      final scRowSource = SoundCloudSource(api: SoundCloudApi(dio: scRowDio));
      final plRows = await scRowSource.playlistRows('https://soundcloud.com/x');
      expect(plRows?.rows, ['The Midnight - Midnight - Radio Edit']);

      // 3. SoundCloudSource.seedFor предпочитает того же артиста ниже порога, а не популярного чужого.
      final seedDio =
          Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
            ..httpClientAdapter = _FnAdapter((opts) {
              if ('${opts.uri}'.contains('/search/tracks') &&
                  opts.uri.queryParameters['q'] == 'Rare Artist') {
                return _jsonBody({
                  'collection': [
                    {
                      'kind': 'track',
                      'id': 1,
                      'title': 'Cover',
                      'duration': 180000,
                      'playback_count': 50000,
                      'streamable': true,
                      'policy': 'ALLOW',
                      'user': {'username': 'Other Guy'},
                    },
                    {
                      'kind': 'track',
                      'id': 2,
                      'title': 'Original',
                      'duration': 180000,
                      'playback_count': 10,
                      'streamable': true,
                      'policy': 'ALLOW',
                      'user': {'username': 'Rare Artist'},
                    },
                  ],
                });
              }
              return _jsonBody({'collection': []});
            });
      final seedSource = SoundCloudSource(api: SoundCloudApi(dio: seedDio));
      expect(await seedSource.seedFor('Rare Artist'), '2');

      // 4. Musixmatch: параллельные запросы делят один /token.get, а первый 401 обновляет токен без 10-мин блока.
      var tokenCalls = 0;
      var macroCalls = 0;
      final bodyJson = jsonEncode([
        {
          'text': 'Recovered line',
          'time': {'total': 1.0},
        },
      ]);
      final mxDio = Dio(BaseOptions(validateStatus: (s) => s != null && s < 600))
        ..httpClientAdapter = _FnAdapter((opts) {
          if (opts.path.contains('/token.get')) {
            tokenCalls++;
            return _jsonBody({
              'message': {
                'header': {'status_code': 200},
                'body': {'user_token': 'tok_$tokenCalls'},
              },
            });
          }
          macroCalls++;
          if (opts.queryParameters['usertoken'] == 'tok_1' && macroCalls == 1) {
            return _jsonBody({
              'message': {
                'header': {'status_code': 401},
                'body': {},
              },
            });
          }
          return _jsonBody({
            'message': {
              'header': {'status_code': 200},
              'body': {
                'macro_calls': {
                  'track.subtitles.get': {
                    'message': {
                      'body': {
                        'subtitle_list': [
                          {
                            'subtitle': {'subtitle_body': bodyJson},
                          },
                        ],
                      },
                    },
                  },
                },
              },
            },
          });
        });
      final mx = MusixmatchLyrics(dio: mxDio);
      final parallel = await Future.wait([
        mx.fetch(title: 'Song', artist: 'A', duration: const Duration(minutes: 3)),
        mx.fetch(title: 'Song', artist: 'A', duration: const Duration(minutes: 3)),
      ]);
      expect(parallel.every((l) => l.synced), isTrue);
      // Первый 401 вызвал обновление токена (всего <= 2 token.get), без 10-мин блокировки.
      expect(tokenCalls, lessThanOrEqualTo(2));
    },
  );

  test(
    'TrackListImporter переключается на SoundCloud при отсутствии треков в Яндексе (в т.ч. multi-artist Spotify)',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final yandexDio = Dio(
        BaseOptions(
          baseUrl: 'https://api.music.yandex.net',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _FnAdapter((_) => _jsonBody({'result': {}}));

      final yandex = YandexSource(api: YandexApi(dio: yandexDio));
      addTearDown(yandex.dispose);

      final scDio = Dio(
        BaseOptions(validateStatus: (s) => s != null && s < 600),
      )..httpClientAdapter = _FnAdapter((opts) {
          if ('${opts.uri}'.contains('/search/tracks')) {
            return _jsonBody({
              'collection': [
                {
                  'kind': 'track',
                  'id': 9001,
                  'title': 'Neon Vice (GTA 6 Radio)',
                  'duration': 195000,
                  'playback_count': 4200,
                  'streamable': true,
                  'policy': 'ALLOW',
                  'user': {'username': 'Tom Petty'},
                },
              ],
            });
          }
          return _jsonBody({'collection': []});
        });

      final sc = SoundCloudSource(api: SoundCloudApi(dio: scDio));
      addTearDown(sc.dispose);
      final importer = TrackListImporter(
        yandex: yandex,
        soundCloud: sc,
        db: db,
      );

      final result = await importer.import(
        title: 'GTA 6 Import',
        text: 'Tom Petty, Heartbreakers - Neon Vice (GTA 6 Radio)',
      );

      expect(result.matched, 1);
      expect(result.skipped, 0);
      expect(result.playlistId, isNotNull);
      final rows = await db.libraryDao.playlistRows(result.playlistId!);
      expect(rows, hasLength(1));
      expect(rows.single.title, contains('Neon Vice'));
    },
  );
}
