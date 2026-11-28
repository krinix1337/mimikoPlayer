import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/app_providers.dart';
import 'package:phoneyandex/core/db/database.dart';
import 'package:phoneyandex/core/sources/source_dto.dart';
import 'package:phoneyandex/features/auth/ui/yandex_login.dart';
import 'package:phoneyandex/l10n/app_localizations.dart';
import 'package:phoneyandex/sources/yandex/yandex_api.dart';
import 'package:phoneyandex/sources/yandex/yandex_auth.dart';

typedef _Responder =
    ResponseBody Function(
      RequestOptions options,
    );

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  _Responder handler;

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
  late AppDatabase db;
  late Dio apiDio;
  late Dio oauthDio;
  late _FakeAdapter apiAdapter;
  late _FakeAdapter oauthAdapter;
  late YandexApi api;
  late YandexAuth auth;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    apiAdapter = _FakeAdapter((_) => _jsonBody({'result': {}}, status: 500));
    oauthAdapter = _FakeAdapter((_) => _jsonBody({}, status: 500));
    apiDio = Dio(
      BaseOptions(
        baseUrl: 'https://api.music.yandex.net',
        validateStatus: (s) => s != null && s < 600,
      ),
    )..httpClientAdapter = apiAdapter;
    oauthDio = Dio(
      BaseOptions(validateStatus: (s) => s != null && s < 600),
    )..httpClientAdapter = oauthAdapter;
    api = YandexApi(dio: apiDio);
    auth = YandexAuth(db.authDao, api, oauth: oauthDio);
  });

  tearDown(() async {
    await auth.dispose();
    await db.close();
  });

  test('AuthDao.save сохраняет extraJson (device_id) и чинит битый JSON', () async {
    await db.authDao.save(
      provider: YandexAuth.provider,
      accessToken: 'tok_1',
      refreshToken: 'ref_1',
      expiresAtEpochMs: 1893456000000,
      uid: '42',
      login: 'user',
      extra: const {'device_id': 'dev-abc'},
    );

    // Повторный save без extra не затирает device_id.
    await db.authDao.save(
      provider: YandexAuth.provider,
      accessToken: 'tok_2',
      refreshToken: 'ref_1',
      expiresAtEpochMs: 1893456000000,
      uid: '42',
      login: 'user',
    );
    var row = await db.authDao.load(YandexAuth.provider);
    expect(jsonDecode(row!.extraJson!), {'device_id': 'dev-abc'});

    // Битый extraJson не роняет startDeviceLogin и не стирает uid/expiresAt.
    await db.authDao.save(
      provider: YandexAuth.provider,
      accessToken: 'tok_2',
      refreshToken: 'ref_1',
      expiresAtEpochMs: 1893456000000,
      uid: '42',
      login: 'user',
      extra: const {'device_id': 'dev-abc'},
    );
    await (db.update(
      db.authTokens,
    )..where((t) => t.provider.equals(YandexAuth.provider))).write(
      const AuthTokensCompanion(extraJson: Value('{broken-json')),
    );

    oauthAdapter.handler = (options) {
      expect(options.data.toString(), contains('device_id='));
      return _jsonBody({
        'device_code': 'dc',
        'user_code': 'uc',
        'verification_url': 'https://ya.ru/device',
        'interval': 1,
        'expires_in': 60,
      });
    };

    await auth.startDeviceLogin();
    row = await db.authDao.load(YandexAuth.provider);
    expect(row?.uid, '42');
    expect(row?.expiresAt, 1893456000000);
    expect(jsonDecode(row!.extraJson!)['device_id'], isNotEmpty);

    // clearExtra: true явно сбрасывает extraJson.
    await db.authDao.save(
      provider: YandexAuth.provider,
      accessToken: 'tok_3',
      clearExtra: true,
    );
    row = await db.authDao.load(YandexAuth.provider);
    expect(row?.extraJson, isNull);
  });

  test(
    'истёкший токен при отсутствии сети переходит в AuthFailed и оживает при retry',
    () async {
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'old_tok',
        refreshToken: 'ref_1',
        expiresAtEpochMs: DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        uid: '42',
        login: 'user',
      );

      oauthAdapter.handler = (options) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'offline',
        );
      };

      await auth.restore();
      expect(auth.state, isA<AuthFailed>());

      oauthAdapter.handler = (_) => _jsonBody({
        'access_token': 'fresh_tok',
        'refresh_token': 'ref_2',
        'expires_in': 3600,
      });
      apiAdapter.handler = (_) => _jsonBody({
        'result': {
          'account': {'uid': 42, 'login': 'user'},
          'plus': {'hasPlus': false},
        },
      });

      await auth.retryIfFailed();
      expect(auth.state, isA<AuthReady>());
      expect(auth.accessToken, 'fresh_tok');
      expect((auth.state as AuthReady).hasPlus, isFalse);
    },
  );

  test(
    'hasPlus сбрасывается после окончания подписки, а 401 лечится refreshAfterUnauthorized',
    () async {
      await db.authDao.save(
        provider: YandexAuth.provider,
        accessToken: 'tok_1',
        refreshToken: 'ref_1',
        expiresAtEpochMs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        uid: '42',
        login: 'user',
        hasPlus: true,
      );

      apiAdapter.handler = (_) => _jsonBody({
        'result': {
          'account': {'uid': 42, 'login': 'user'},
          'plus': {'hasPlus': false},
        },
      });
      await auth.restore();
      expect((auth.state as AuthReady).hasPlus, isFalse);

      // 401 в рантайме обновляет токен и возвращает true.
      oauthAdapter.handler = (_) => _jsonBody({
        'access_token': 'tok_refreshed',
        'refresh_token': 'ref_2',
        'expires_in': 3600,
      });
      expect(await auth.refreshAfterUnauthorized(), isTrue);
      expect(auth.accessToken, 'tok_refreshed');
      expect(auth.state, isA<AuthReady>());
    },
  );

  test(
    'отмена completeDeviceLogin не портит состояние, а сбой _loadAccount возвращает false',
    () async {
      oauthAdapter.handler = (_) => _jsonBody({
        'error': 'authorization_pending',
      });
      final states = <AuthState>[];
      final sub = auth.changes.listen(states.add);

      final pending = auth.completeDeviceLogin(
        const DeviceLogin(
          deviceCode: 'dc1',
          userCode: 'uc1',
          verificationUrl: 'https://ya.ru/device',
          interval: Duration(milliseconds: 20),
          expiresIn: Duration(seconds: 10),
        ),
      );
      auth.cancelDeviceLogin();
      expect(await pending, isFalse);
      expect(states.whereType<AuthFailed>(), isEmpty);

      oauthAdapter.handler = (_) => _jsonBody({
        'access_token': 'tok_ok',
        'refresh_token': 'ref_ok',
        'expires_in': 3600,
      });
      apiAdapter.handler = (_) => _jsonBody({'error': 'boom'}, status: 500);
      final ok = await auth.completeDeviceLogin(
        const DeviceLogin(
          deviceCode: 'dc2',
          userCode: 'uc2',
          verificationUrl: 'https://ya.ru/device',
          interval: Duration(milliseconds: 1),
          expiresIn: Duration(seconds: 5),
        ),
      );
      expect(ok, isFalse);
      await sub.cancel();
    },
  );

  testWidgets('YandexLoginSheet при source == null не падает в initState', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [yandexSourceProvider.overrideWith((_) => null)],
        child: MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showYandexLogin(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
