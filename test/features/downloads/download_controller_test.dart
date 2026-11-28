import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/app_services.dart';
import 'package:phoneyandex/core/db/daos/downloads_dao.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/prefs/prefs.dart';
import 'package:phoneyandex/core/sources/music_source.dart';
import 'package:phoneyandex/core/sources/registry.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/core/sources/stream_target.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';

class _TestPrefsController extends PrefsController {
  _TestPrefsController(this._value);

  final Prefs _value;

  @override
  Prefs build() => _value;
}

class _HttpFakeSource implements MusicSource {
  _HttpFakeSource(this.streamUrl);

  final Uri streamUrl;

  @override
  SourceId get id => SourceId.yandex;

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(canStream: true, canSearch: true);

  @override
  AuthState get auth => AuthReady(
    uid: '1',
    login: 'test',
    hasPlus: true,
    accessTokenExpiresAt: DateTime(2100),
  );

  @override
  Stream<AuthState> get authChanges => const Stream<AuthState>.empty();

  @override
  Future<void> warmUp() async {}

  @override
  Future<StreamResult> resolveStream(
    SourceTrack track, {
    Quality preferred = Quality.auto,
  }) async => StreamReady(
    target: StreamUrl(url: streamUrl, expiresAt: DateTime(2100)),
    source: SourceId.yandex,
    quality: Quality.high,
  );

  @override
  Future<SearchResult> search(
    String query, {
    int page = 0,
    int pageSize = 50,
  }) async => const SearchResult(tracks: [], page: 0);

  @override
  Future<SourceTrack?> getTrack(RemoteTrackRef ref) async => null;

  @override
  Future<List<SourceTrack>> getTracksByIds(List<RemoteTrackRef> refs) async =>
      const [];

  @override
  Future<PlaylistSnapshot?> getPlaylist(String remotePlaylistId) async => null;

  @override
  Future<void> reportPlaybackEvent(
    SourceTrack track,
    PlaybackEventType type,
    Duration played, {
    String? station,
  }) async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const platformChannel = MethodChannel('net.nekto.mimiko/platform');
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;
  late HttpServer server;
  late Uint8List payload;
  late List<String> platformCalls;
  late bool canAutoDownloadResult;
  late bool chunkedResponse;
  HttpOverrides? prevHttpOverrides;

  setUp(() async {
    prevHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('mimiko_dl_ctrl_');
    // fetchResumable отклоняет файлы меньше 64 КБ как «не аудио».
    payload = Uint8List.fromList(List.generate(96 * 1024, (i) => i % 251));
    payload[0] = 0x49;
    payload[1] = 0x44;
    payload[2] = 0x33;
    platformCalls = [];
    canAutoDownloadResult = false;
    chunkedResponse = false;

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType('audio', 'mpeg');
      response.contentLength = payload.length;
      if (!chunkedResponse) {
        response.add(payload);
        await response.close();
        return;
      }
      for (var i = 0; i < payload.length; i += 8192) {
        response.add(
          Uint8List.sublistView(
            payload,
            i,
            i + 8192 > payload.length ? payload.length : i + 8192,
          ),
        );
        await response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await response.close();
    });

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return tempDir.path;
      }
      return tempDir.path;
    });
    messenger.setMockMethodCallHandler(platformChannel, (call) async {
      platformCalls.add(call.method);
      return switch (call.method) {
        'networkStatus' => {
          'connected': canAutoDownloadResult,
          'wifi': canAutoDownloadResult,
          'unmetered': canAutoDownloadResult,
          'vpn': false,
        },
        'freeBytes' => 10 * 1024 * 1024 * 1024,
        _ => null,
      };
    });
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platformChannel, null);
    messenger.setMockMethodCallHandler(pathChannel, null);
    HttpOverrides.global = prevHttpOverrides;
    await server.close(force: true);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<(ProviderContainer, AppDatabase, String)> setupContainer({
    Prefs prefs = const Prefs(
      autoDownloadLikes: true,
      autoDownloadWifiOnly: true,
      autoDownloadQuality: 'high',
    ),
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final registry = SourceRegistry([
      _HttpFakeSource(Uri.parse('http://127.0.0.1:${server.port}/audio.mp3')),
    ]);
    final services = AppServices.forTesting(db: db, registry: registry);
    final container = ProviderContainer(
      overrides: [
        appServicesProvider.overrideWithValue(services),
        prefsProvider.overrideWith(() => _TestPrefsController(prefs)),
      ],
    );
    final ingested = await db.tracksDao.ingest(
      const SourceTrack(
        ref: RemoteTrackRef(SourceId.yandex, '9001'),
        title: 'Фоновый трек',
        artists: ['Артист'],
        duration: Duration(seconds: 60),
      ),
    );
    return (container, db, ingested.localTrackId);
  }

  test(
    'start с checkNetwork=false не дёргает MimikoPlatform.canAutoDownload и не ставит на паузу (BUG-04)',
    () async {
      final (container, db, trackId) = await setupContainer();
      addTearDown(() async {
        // Немедленный dispose() проверяет и BUG-05: фоновый хвост не падает на Ref.
        container.dispose();
        await db.close();
      });

      await container
          .read(downloadControllerProvider.notifier)
          .start(
            trackId,
            origin: DownloadOrigin.auto,
            quality: Quality.high,
            checkFreeSpace: false,
            checkNetwork: false,
          );

      expect(platformCalls.contains('networkStatus'), isFalse);
      expect(platformCalls.contains('freeBytes'), isFalse);
      expect(
        container.read(downloadControllerProvider)[trackId]?.phase,
        DownloadPhase.complete,
      );
      expect(await db.streamsDao.downloadedFilePath(trackId), isNotNull);
    },
  );

  test(
    'pumpAutoQueue(requireNetworkCheck: false) завершает автозагрузку даже при offline networkStatus (BUG-04)',
    () async {
      final (container, db, trackId) = await setupContainer();
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await db.downloadsDao.enqueue(
        trackId,
        origin: DownloadOrigin.auto,
        quality: Quality.high.wire,
      );

      await container
          .read(downloadControllerProvider.notifier)
          .pumpAutoQueue(requireNetworkCheck: false);

      expect(platformCalls.contains('networkStatus'), isFalse);
      expect(
        container.read(downloadControllerProvider)[trackId]?.phase,
        DownloadPhase.complete,
      );
      expect(await db.downloadsDao.byId(trackId), isNull);
    },
  );

  test(
    'pumpAutoQueue(requireNetworkCheck: true) при unmetered=false не начинает загрузку',
    () async {
      canAutoDownloadResult = false;
      final (container, db, trackId) = await setupContainer();
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await db.downloadsDao.enqueue(
        trackId,
        origin: DownloadOrigin.auto,
        quality: Quality.high.wire,
      );

      await container
          .read(downloadControllerProvider.notifier)
          .pumpAutoQueue(requireNetworkCheck: true);

      expect(platformCalls, contains('networkStatus'));
      expect(container.read(downloadControllerProvider)[trackId], isNull);
      expect(await db.streamsDao.downloadedFilePath(trackId), isNull);
    },
  );

  test(
    'ручное удаление авто-трека ставит excluded tombstone, а не даёт автозагрузке воскресить его (BUG-06)',
    () async {
      final (container, db, trackId) = await setupContainer();
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final controller = container.read(downloadControllerProvider.notifier);
      await controller.start(
        trackId,
        origin: DownloadOrigin.auto,
        quality: Quality.high,
        checkFreeSpace: false,
        checkNetwork: false,
      );
      await controller.remove(trackId);

      expect(
        await db.downloadsDao.enqueue(trackId, origin: DownloadOrigin.auto),
        DownloadEnqueueResult.excluded,
      );
      expect(await db.streamsDao.downloadedFilePath(trackId), isNull);
    },
  );

  test(
    'pauseAll и resumeAll сохраняют origin=auto и quality задачи без сброса в manual (BUG-06)',
    () async {
      canAutoDownloadResult = false;
      final (container, db, trackId) = await setupContainer(
        prefs: const Prefs(
          autoDownloadLikes: true,
          autoDownloadWifiOnly: true,
          autoDownloadQuality: 'high',
        ),
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await db.downloadsDao.enqueue(
        trackId,
        origin: DownloadOrigin.auto,
        quality: Quality.low.wire,
      );
      final controller = container.read(downloadControllerProvider.notifier);
      await controller.pauseAll();
      expect((await db.downloadsDao.byId(trackId))?.state, 'paused');

      // В offline при resumeAll auto-задача остаётся в auto + quality=low и не качается вручную.
      await controller.resumeAll();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final restored = await db.downloadsDao.byId(trackId);
      expect(restored?.origin, DownloadOrigin.auto.name);
      expect(restored?.quality, Quality.low.wire);
      expect(await db.streamsDao.downloadedFilePath(trackId), isNull);
    },
  );

  test(
    'при паузе лимитом строка downloaded_files не зависает в downloading (BUG-07)',
    () async {
      final (container, db, trackId) = await setupContainer(
        prefs: const Prefs(
          autoDownloadLikes: true,
          autoDownloadWifiOnly: false,
          downloadLimitBytes: 1024,
        ),
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await expectLater(
        container
            .read(downloadControllerProvider.notifier)
            .start(trackId, origin: DownloadOrigin.manual, checkFreeSpace: false),
        throwsA(isA<DownloadException>()),
      );

      final dlRow = await (db.select(
        db.downloadedFiles,
      )..where((t) => t.localTrackId.equals(trackId))).getSingleOrNull();
      expect(dlRow, isNull);
    },
  );
}
