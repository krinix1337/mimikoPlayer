import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'core/db/database.dart';
import 'core/content/ai_filter.dart';
import 'core/content/artist_blocklist.dart';
import 'core/content/censor_base.dart';
import 'core/content/remix_filter.dart';
import 'core/logging/app_logger.dart';
import 'core/prefs/prefs.dart';
import 'core/prefs/prefs_store.dart';
import 'core/sources/registry.dart';
import 'core/sources/stream_resolver.dart';
import 'core/sources/stream_target.dart';
import 'sources/local/local_source.dart';
import 'sources/soundcloud/soundcloud_source.dart';
import 'sources/yandex/yandex_api.dart';
import 'sources/yandex/yandex_auth.dart';
import 'sources/yandex/yandex_source.dart';

/// Единая точка сборки зависимостей. Нужна потому, что audio_service после
/// смерти процесса поднимает `main()` headless: состояние приходится
/// восстанавливать из БД, а не из того, что было в UI.
class AppServices {
  AppServices._() {
    db = AppDatabase();
    yandexApi = YandexApi();
    yandexAuth = YandexAuth(db.authDao, yandexApi!);
    yandex = YandexSource(api: yandexApi)..attachAuth(yandexAuth!);
    registry = SourceRegistry([yandex!, SoundCloudSource(), LocalSource()]);
    resolver = StreamResolver(registry: registry, store: db.streamsDao);
  }

  /// Тестовый конструктор с подменяемыми зависимостями (без фоновых таймеров
  /// и продакшен-БД).
  @visibleForTesting
  AppServices.forTesting({
    required AppDatabase db,
    SourceRegistry? registry,
    StreamResolver? resolver,
    this.yandexApi,
    this.yandexAuth,
    this.yandex,
  }) {
    this.db = db;
    final resolvedRegistry = registry ?? SourceRegistry(const []);
    this.registry = resolvedRegistry;
    this.resolver =
        resolver ??
        StreamResolver(registry: resolvedRegistry, store: db.streamsDao);
  }

  YandexApi? yandexApi;
  YandexAuth? yandexAuth;
  YandexSource? yandex;

  late final AppDatabase db;
  late final SourceRegistry registry;
  late final StreamResolver resolver;

  /// Качество, выбранное в настройках; applyPreferences перечитывает его
  /// после каждой правки, плеер берёт его изсюда при разборе потока.
  Quality defaultQuality = Quality.auto;

  /// Плавное затухание громкости; читается из настроек вместе с качеством.
  bool fadeEnabled = true;

  /// Длина кроссфейда между треками, секунды. 0 — выключен.
  int crossfadeSeconds = 6;

  /// Учитывать ли прослушивания в статистике (история для волны пишется всегда).
  bool collectStats = true;

  /// Язык из настроек (null — системный): фоновый плеер подписывает
  /// уведомление без BuildContext.
  String? localeCode;

  /// Фильтр явно помеченных ИИ-треков; нужен и фоновой докачке волны.
  bool hideAiTracks = false;

  /// Эквалайзер: пресет и включённость читает фоновый плеер, а не UI.
  bool eqEnabled = false;
  String eqPreset = 'flat';
  List<double> eqCustomGains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  double eqCustomLevel = 0;

  /// Плеер подписывается сюда, чтобы применить настройки без Riverpod.
  void Function()? onEqualizerChanged;

  static AppServices? _instance;

  /// Колбэк, если чтение настроек при старте превысило 900 мс и дочиталось
  /// уже после первого кадра.
  static void Function(Prefs prefs)? onLateStartupPrefs;

  static AppServices ensure() => _instance ??= AppServices._();

  /// Быстрое чтение только пользовательских настроек до первого кадра,
  /// чтобы не задерживать `runApp` тяжёлыми таблицами и очисткой кэша.
  Future<Prefs> readFastStartupPrefs() async {
    var prefs = const Prefs();
    try {
      prefs = await loadPrefs(db);
    } on Object catch (error) {
      AppLogger.instance.warn('старт: настройки не прочитаны из БД: $error');
    }
    _applyPrefsFields(prefs);
    return prefs;
  }

  /// Дочитывает приоритет источников, блоклист и кэш цензуры после первого кадра.
  Future<void> warmupAfterFirstFrame(Prefs prefs) async {
    try {
      registry.setPlaybackPriority(await db.settingsDao.playbackPriority());
    } on Object catch (error) {
      AppLogger.instance.warn('старт: приоритет источников не загружен: $error');
    }
    try {
      await ArtistBlocklist.instance.load(db);
    } on Object catch (error) {
      AppLogger.instance.warn('старт: список исключений не загружен: $error');
    }
    if (prefs.hideAiTracks) {
      unawaited(AiFilter.instance.ensureLoaded());
    }
    if (prefs.censorBypass) {
      try {
        final marker = await db.settingsDao.value('censor_cache_v2');
        if (marker == null) {
          await db.streamsDao.clearResolutions();
          await db.settingsDao.setValue('censor_cache_v2', '1');
        }
      } on Object catch (error) {
        AppLogger.instance.warn('старт: сброс кэша цензуры не удался: $error');
      }
      unawaited(CensorBase.instance.ensureLoaded());
    }
  }

  void _applyPrefsFields(Prefs prefs) {
    defaultQuality = Quality.fromWire(prefs.quality);
    fadeEnabled = prefs.fade;
    crossfadeSeconds = prefs.crossfadeSeconds;
    collectStats = prefs.collectStats;
    localeCode = prefs.localeCode;
    hideAiTracks = prefs.hideAiTracks;
    RemixFilter.instance.enabled = prefs.remixFilter;
    eqEnabled = prefs.eqEnabled;
    eqPreset = prefs.eqPreset;
    eqCustomGains = prefs.eqCustomGains;
    eqCustomLevel = prefs.eqCustomLevel;
    onEqualizerChanged?.call();
    CensorBase.instance.enabled = prefs.censorBypass;
  }

  /// Читает настройки из БД и применяет их к сервисам. Ошибки БД не должны
  /// ронять старт приложения — в этом случае возвращаются настройки по умолчанию.
  Future<Prefs> applyPreferences() async {
    try {
      registry.setPlaybackPriority(await db.settingsDao.playbackPriority());
    } on Object catch (error) {
      AppLogger.instance.warn('старт: приоритет источников не загружен: $error');
    }

    var prefs = const Prefs();
    try {
      prefs = await loadPrefs(db);
    } on Object catch (error) {
      AppLogger.instance.warn('старт: настройки не прочитаны из БД: $error');
    }

    _applyPrefsFields(prefs);

    try {
      await ArtistBlocklist.instance.load(db);
    } on Object catch (error) {
      AppLogger.instance.warn('старт: список исключений не загружен: $error');
    }

    if (hideAiTracks) {
      // Список большой и ходит в сеть; грузим после первого кадра.
      unawaited(AiFilter.instance.ensureLoaded());
    }
    if (prefs.censorBypass) {
      // Один раз после обновления сбрасываем старые ссылки: в них мог быть
      // заголовок, из-за которого just_audio шёл через запрещённый локальный
      // HTTP-прокси.
      try {
        final marker = await db.settingsDao.value('censor_cache_v2');
        if (marker == null) {
          await db.streamsDao.clearResolutions();
          await db.settingsDao.setValue('censor_cache_v2', '1');
        }
      } on Object catch (error) {
        AppLogger.instance.warn('старт: сброс кэша цензуры не удался: $error');
      }
      unawaited(CensorBase.instance.ensureLoaded());
    }
    return prefs;
  }

  /// Восстановление аккаунта ходит в сеть, поэтому запускается уже после
  /// первого кадра: на холодном старте этот запрос добавлял секунды к запуску.
  Future<void> restoreAccount() async {
    try {
      await yandexAuth?.restore();
      AppLogger.instance.info(
        'аккаунт: восстановление завершено (yandexReady=${yandexAuth?.state.isReady})',
      );
    } on Object catch (error) {
      AppLogger.instance.warn('аккаунт: ошибка восстановления: $error');
    }
  }

  Future<void> dispose() async {
    await registry.dispose();
    await db.close();
    _instance = null;
  }
}
