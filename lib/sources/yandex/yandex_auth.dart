import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/db/daos/auth_dao.dart';
import '../../core/logging/app_logger.dart';
import '../../core/env.dart';
import '../../core/sources/source_dto.dart';
import '../../core/sources/source_errors.dart';
import 'yandex_api.dart';

/// Ошибка авторизации в человеческом виде: UI показывает [message], а не
/// дамп DioException.
class YandexAuthException implements Exception {
  const YandexAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum _PollKind { token, pending, retryLater, failed }

enum _RefreshOutcome { refreshed, networkError, expired, noRefreshToken }

final class _PollResult {
  const _PollResult(
    this.kind, {
    this.token,
    this.refreshToken,
    this.expiresInSeconds,
    this.message,
  });

  final _PollKind kind;
  final String? token;
  final String? refreshToken;
  final int? expiresInSeconds;
  final String? message;
}

final class DeviceLogin {
  const DeviceLogin({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.interval,
    required this.expiresIn,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final Duration interval;
  final Duration expiresIn;

  /// Яндекс принимает код параметром `code` и уносит его в retpath после
  /// входа — проверено на https://ya.ru/device. Открываем сразу эту ссылку,
  /// чтобы код не пришлось вводить руками.
  Uri get verificationUri {
    final base = Uri.parse(verificationUrl);
    final query = Map<String, String>.from(base.queryParameters)
      ..['code'] = userCode;
    return base.replace(queryParameters: query);
  }
}

/// OAuth device flow Яндекса. Пароль приложения не видит: пользователь
/// подтверждает код на странице Яндекса (проверено живым запросом,
/// docs/API_PROBE.md).
class YandexAuth {
  YandexAuth(this._dao, this._api, {Dio? oauth})
    : _oauth =
          oauth ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {'User-Agent': AppConfig.userAgent},
              validateStatus: (status) => status != null && status < 500,
            ),
          );

  static const provider = 'yandex';

  final AuthDao _dao;
  final YandexApi _api;
  final Dio _oauth;
  final StreamController<AuthState> _changes =
      StreamController<AuthState>.broadcast();

  AuthState _state = const AuthUnknown();
  String? _accessToken;
  String? _refreshToken;
  DateTime? _tokenExpiresAt;
  String? _avatarUrl;
  int _loginGeneration = 0;
  Future<_RefreshOutcome>? _refreshInFlight;

  Stream<AuthState> get changes => _changes.stream;

  AuthState get state => _state;

  String? get accessToken => _accessToken;

  bool get isSignedIn => _state is AuthReady;

  /// Что-то годное для заголовка? Пустой токен — это «не входился».
  bool get hasUsableToken => _accessToken != null && _accessToken!.isNotEmpty;

  bool get _isTokenExpired {
    final expiresAt = _tokenExpiresAt;
    if (expiresAt == null) return false;
    return !expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 30)));
  }

  /// Отменяет активный опрос device flow (при закрытии окна входа или повторе).
  void cancelDeviceLogin() {
    _loginGeneration++;
  }

  Future<void> restore() async {
    final row = await _dao.load(provider);
    if (row == null || row.accessToken.isEmpty) {
      _accessToken = null;
      _refreshToken = row?.refreshToken;
      _tokenExpiresAt = null;
      _api.token = null;
      _emit(const AuthNeedsDeviceLogin());
      return;
    }

    _accessToken = row.accessToken;
    _refreshToken = row.refreshToken;
    _tokenExpiresAt = row.expiresAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row.expiresAt!);
    _api.token = row.accessToken;

    var allowRefreshOn401 = true;
    if (row.expiresAt != null && !_tokenExpiresAt!.isAfter(DateTime.now())) {
      allowRefreshOn401 = false;
      final outcome = await _refresh();
      switch (outcome) {
        case _RefreshOutcome.refreshed:
          break;
        case _RefreshOutcome.networkError:
          _emit(const AuthFailed('нет связи для обновления токена'));
          return;
        case _RefreshOutcome.expired:
        case _RefreshOutcome.noRefreshToken:
          _accessToken = null;
          _api.token = null;
          _emit(const AuthExpired());
          return;
      }
    }

    await _loadAccount(
      row.uid,
      row.login,
      row.hasPlus,
      allowRefreshOn401: allowRefreshOn401,
    );
  }

  /// Вызывается перед первым сетевым хопом источника.
  Future<void> ensureValid() async {
    if (!hasUsableToken && _state is! AuthExpired) {
      await restore();
    }

    if (_state is AuthExpired || (hasUsableToken && _isTokenExpired)) {
      if (_refreshToken != null && _refreshToken!.isNotEmpty) {
        final outcome = await _refresh();
        if (outcome == _RefreshOutcome.refreshed) {
          final row = await _dao.load(provider);
          await _loadAccount(
            row?.uid,
            row?.login,
            row?.hasPlus ?? false,
            allowRefreshOn401: false,
          );
          return;
        }
        if (outcome == _RefreshOutcome.networkError) {
          _emit(const AuthFailed('нет связи для обновления токена'));
          return;
        }
        return;
      }
    }

    if (!hasUsableToken) return;
    await retryIfFailed();
  }

  /// Пробует обновить токен после ответа HTTP 401/402 в рантайме.
  Future<bool> refreshAfterUnauthorized() async {
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      _accessToken = null;
      _api.token = null;
      _emit(const AuthExpired());
      return false;
    }
    final outcome = await _refresh();
    if (outcome == _RefreshOutcome.refreshed) {
      final row = await _dao.load(provider);
      return await _loadAccount(
        row?.uid,
        row?.login,
        row?.hasPlus ?? false,
        allowRefreshOn401: false,
      );
    }
    if (outcome == _RefreshOutcome.networkError) {
      _emit(const AuthFailed('нет связи для обновления токена'));
    }
    return false;
  }

  DateTime? _lastRetry;

  /// Старт без сети оставлял аккаунт в AuthFailed до перезапуска: токен цел,
  /// просто `/account/status` не ответил. Повторяем не чаще раза в 30 секунд.
  Future<void> retryIfFailed() async {
    if (_state is! AuthFailed || !hasUsableToken) return;
    final last = _lastRetry;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return;
    }
    _lastRetry = DateTime.now();
    try {
      if (_isTokenExpired &&
          _refreshToken != null &&
          _refreshToken!.isNotEmpty) {
        final outcome = await _refresh();
        if (outcome != _RefreshOutcome.refreshed) return;
      }
      final row = await _dao.load(provider);
      await _loadAccount(
        row?.uid,
        row?.login,
        row?.hasPlus ?? false,
        allowRefreshOn401: false,
      );
    } on Object catch (error) {
      AppLogger.instance.warn('повтор входа не удался: $error');
    }
  }

  Future<DeviceLogin> startDeviceLogin() async {
    _loginGeneration++;
    final Response<dynamic> response;
    try {
      response = await _oauth.post<dynamic>(
        '${AppConfig.yandexOAuthHost}/device/code',
        options: Options(
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
        data: Uri(
          queryParameters: {
            'client_id': AppConfig.yandexClientId,
            'device_id': await _deviceId(),
            'device_name': 'phoneyandex',
          },
        ).query,
      );
    } on Object {
      throw const YandexAuthException(
        'Нет связи с oauth.yandex.ru — проверь сеть или VPN',
      );
    }

    final json = _asMap(response.data);
    final error = json['error'];
    if (error != null || response.statusCode != 200) {
      throw YandexAuthException(
        'Яндекс не выдал код: ${error ?? response.statusCode}',
      );
    }

    // Код короткоживущий и всё равно показывается на экране — он нужен в логе,
    // чтобы прогон входа можно было закончить с другой машины.
    AppLogger.instance.info(
      'device flow: код ${json['user_code']} на ${json['verification_url']}',
    );

    return DeviceLogin(
      deviceCode: '${json['device_code']}',
      userCode: '${json['user_code']}',
      verificationUrl: '${json['verification_url'] ?? 'https://ya.ru/device'}',
      interval: Duration(seconds: (json['interval'] as num?)?.toInt() ?? 5),
      expiresIn: Duration(
        seconds: (json['expires_in'] as num?)?.toInt() ?? 300,
      ),
    );
  }

  /// Опрашивает выдачу токена, пока пользователь не подтвердит код.
  /// Сетевые сбои (например, DNS описывается после переключения VPN-маршрута)
  /// терпимы: пробуем до истечения кода, а не сдаёмся с первой ошибки.
  Future<bool> completeDeviceLogin(
    DeviceLogin login, {
    Duration? timeout,
  }) async {
    final generation = ++_loginGeneration;
    final deadline = DateTime.now().add(
      timeout ?? login.expiresIn + const Duration(seconds: 30),
    );
    var lastError = 'время подтверждения истекло';

    while (DateTime.now().isBefore(deadline)) {
      if (generation != _loginGeneration) return false;
      await Future<void>.delayed(login.interval);
      if (generation != _loginGeneration) return false;

      final attempt = await _pollOnce(login.deviceCode);
      if (generation != _loginGeneration) return false;
      switch (attempt.kind) {
        case _PollKind.token:
          _avatarUrl = null;
          await _store(
            accessToken: attempt.token!,
            refreshToken: attempt.refreshToken,
            expiresInSeconds: attempt.expiresInSeconds,
          );
          if (generation != _loginGeneration) return false;
          return await _loadAccount(
            null,
            null,
            false,
            allowRefreshOn401: false,
          );

        case _PollKind.pending:
          continue;

        case _PollKind.retryLater:
          lastError = attempt.message ?? lastError;
          continue;

        case _PollKind.failed:
          if (generation != _loginGeneration) return false;
          _emit(
            AuthFailed(attempt.message ?? 'Яндекс отказал в выдаче токена'),
          );
          return false;
      }
    }

    if (generation != _loginGeneration) return false;
    _emit(AuthFailed(lastError));
    return false;
  }

  Future<_PollResult> _pollOnce(String deviceCode) async {
    try {
      final response = await _oauth.post<dynamic>(
        '${AppConfig.yandexOAuthHost}/token',
        options: Options(
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
        data: Uri(
          queryParameters: {
            'grant_type': 'device_code',
            'code': deviceCode,
            'client_id': AppConfig.yandexClientId,
            'client_secret': AppConfig.yandexClientSecret,
          },
        ).query,
      );

      final json = _asMap(response.data);
      final token = json['access_token'];
      if (token != null) {
        return _PollResult(
          _PollKind.token,
          token: '$token',
          refreshToken: json['refresh_token']?.toString(),
          expiresInSeconds: (json['expires_in'] as num?)?.toInt(),
        );
      }

      final error = json['error']?.toString();
      if (error == null) {
        return _PollResult(
          _PollKind.retryLater,
          message: 'Яндекс вернул пустой ответ',
        );
      }
      if (error == 'authorization_pending' || error == 'slow_down') {
        return const _PollResult(_PollKind.pending);
      }
      if (error == 'expired_token' || error == 'access_denied') {
        return _PollResult(
          _PollKind.failed,
          message: json['error_description']?.toString() ?? error,
        );
      }
      return _PollResult(_PollKind.retryLater, message: error);
    } on Object catch (e) {
      return _PollResult(_PollKind.retryLater, message: 'сеть недоступна: $e');
    }
  }

  Future<void> logout() async {
    cancelDeviceLogin();
    await _dao.clear(provider);
    _accessToken = null;
    _refreshToken = null;
    _tokenExpiresAt = null;
    _avatarUrl = null;
    _api.token = null;
    _emit(const AuthNeedsDeviceLogin());
  }

  Future<_RefreshOutcome> _refresh() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    final run = _performRefresh();
    _refreshInFlight = run;
    return run.whenComplete(() {
      if (identical(_refreshInFlight, run)) {
        _refreshInFlight = null;
      }
    });
  }

  Future<_RefreshOutcome> _performRefresh() async {
    final refresh = _refreshToken;
    if (refresh == null || refresh.isEmpty) {
      return _RefreshOutcome.noRefreshToken;
    }

    // Без сети dio бросает исключение: оно улетало из restore() мимо всех
    // обработчиков. Сбой сети — это «не обновили», а не «токен умер».
    final Response<dynamic> response;
    try {
      response = await _oauth.post<dynamic>(
        '${AppConfig.yandexOAuthHost}/token',
        options: Options(
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
        data: Uri(
          queryParameters: {
            'grant_type': 'refresh_token',
            'refresh_token': refresh,
            'client_id': AppConfig.yandexClientId,
            'client_secret': AppConfig.yandexClientSecret,
          },
        ).query,
      );
    } on Object catch (error) {
      AppLogger.instance.warn('обновление токена: нет связи ($error)');
      return _RefreshOutcome.networkError;
    }

    final json = _asMap(response.data);
    final token = json['access_token']?.toString();
    if (token == null || token.isEmpty) {
      _accessToken = null;
      _api.token = null;
      _emit(const AuthExpired());
      return _RefreshOutcome.expired;
    }

    await _store(
      accessToken: token,
      refreshToken: json['refresh_token']?.toString() ?? refresh,
      expiresInSeconds: (json['expires_in'] as num?)?.toInt(),
    );
    return _RefreshOutcome.refreshed;
  }

  Future<void> _store({
    required String accessToken,
    String? refreshToken,
    int? expiresInSeconds,
  }) async {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
    _api.token = accessToken;
    final expiresAt = expiresInSeconds == null
        ? null
        : DateTime.now().add(Duration(seconds: expiresInSeconds));
    _tokenExpiresAt = expiresAt;

    final row = await _dao.load(provider);
    await _dao.save(
      provider: provider,
      accessToken: accessToken,
      refreshToken: refreshToken ?? row?.refreshToken,
      expiresAtEpochMs: expiresAt?.millisecondsSinceEpoch,
      uid: row?.uid,
      login: row?.login,
      displayName: row?.displayName,
      hasPlus: row?.hasPlus ?? false,
    );
  }

  Future<bool> _loadAccount(
    String? knownUid,
    String? knownLogin,
    bool knownPlus, {
    bool allowRefreshOn401 = true,
  }) async {
    final result = await _api.get('/account/status');
    if (!result.isOk) {
      if (result.failure?.reason == SourceFailReason.authExpired) {
        if (allowRefreshOn401 &&
            _refreshToken != null &&
            _refreshToken!.isNotEmpty) {
          final outcome = await _refresh();
          if (outcome == _RefreshOutcome.refreshed) {
            return _loadAccount(
              knownUid,
              knownLogin,
              knownPlus,
              allowRefreshOn401: false,
            );
          }
          if (outcome == _RefreshOutcome.networkError) {
            _emit(const AuthFailed('нет связи для обновления токена'));
            return false;
          }
        }
        _accessToken = null;
        _api.token = null;
        _emit(const AuthExpired());
      } else {
        _emit(AuthFailed(result.failure?.message ?? 'нет ответа'));
      }
      return false;
    }

    final status = result.asMap ?? const <String, dynamic>{};
    final account = _asMap(status['account']);
    final plus = _asMap(status['plus']);
    final uid = '${account['uid'] ?? knownUid ?? ''}';
    final login = '${account['login'] ?? knownLogin ?? ''}';
    final hasPlus = status.isNotEmpty
        ? (plus['hasPlus'] == true)
        : knownPlus;

    final expiresAt =
        _tokenExpiresAt ?? DateTime.now().add(const Duration(days: 365));

    _emit(
      AuthReady(
        uid: uid,
        login: login,
        hasPlus: hasPlus,
        accessTokenExpiresAt: expiresAt,
        avatarUrl: _avatarUrl,
      ),
    );
    // Аватар живёт в Яндекс ID, отдельно от музыкального профиля. Не ждём
    // его: вход и счётчики должны появляться сразу, картинка — следом.
    unawaited(_refreshAvatar(uid, login, hasPlus, expiresAt));

    final row = await _dao.load(provider);
    await _dao.save(
      provider: provider,
      accessToken: _accessToken ?? row?.accessToken ?? '',
      refreshToken: _refreshToken ?? row?.refreshToken,
      expiresAtEpochMs: _tokenExpiresAt?.millisecondsSinceEpoch ?? row?.expiresAt,
      uid: uid,
      login: login,
      displayName: account['fullName']?.toString(),
      hasPlus: hasPlus,
    );
    return true;
  }

  /// `login.yandex.ru/info` отдаёт `default_avatar_id`; сам файл лежит на
  /// avatars.yandex.net. Ошибку не показываем: без аватара остаётся иконка.
  Future<void> _refreshAvatar(
    String uid,
    String login,
    bool hasPlus,
    DateTime expiresAt,
  ) async {
    final token = _accessToken;
    if (token == null || token.isEmpty) return;
    try {
      final response = await _oauth.get<dynamic>(
        'https://login.yandex.ru/info',
        queryParameters: const {'format': 'json'},
        options: Options(headers: {'Authorization': 'OAuth $token'}),
      );
      final data = response.data;
      final avatarId = data is Map
          ? (data['default_avatar_id'] ?? '').toString()
          : '';
      final empty = data is Map && data['is_avatar_empty'] == true;
      final url = empty || avatarId.isEmpty
          ? null
          : 'https://avatars.yandex.net/get-yapic/$avatarId/islands-200';
      if (_avatarUrl == url) return;
      _avatarUrl = url;
      final current = _state;
      if (current is! AuthReady || current.uid != uid) return;
      _emit(
        AuthReady(
          uid: uid,
          login: login,
          hasPlus: hasPlus,
          accessTokenExpiresAt: expiresAt,
          avatarUrl: url,
        ),
      );
    } on Object catch (error) {
      AppLogger.instance.warn('яндекс-аватар: $error');
    }
  }

  Future<String> _deviceId() async {
    final row = await _dao.load(provider);
    String? stored;
    final rawExtra = row?.extraJson;
    if (rawExtra != null && rawExtra.isNotEmpty) {
      try {
        stored = _asMap(jsonDecode(rawExtra))['device_id'] as String?;
      } on FormatException {
        stored = null;
      }
    }
    if (stored != null && stored.isNotEmpty) return stored;

    final generated = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await _dao.save(
      provider: provider,
      accessToken: row?.accessToken ?? '',
      refreshToken: row?.refreshToken,
      expiresAtEpochMs: row?.expiresAt,
      uid: row?.uid,
      login: row?.login,
      displayName: row?.displayName,
      hasPlus: row?.hasPlus ?? false,
      extra: {'device_id': generated},
    );
    return generated;
  }

  void _emit(AuthState state) {
    _state = state;
    if (!_changes.isClosed) _changes.add(state);
  }

  static Map<String, dynamic> _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};

  Future<void> dispose() => _changes.close();
}
