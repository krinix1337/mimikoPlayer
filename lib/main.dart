import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:workmanager/workmanager.dart';

import 'app.dart';
import 'app_providers.dart';
import 'app_services.dart';
import 'core/logging/app_logger.dart';
import 'core/logging/frame_stats.dart';
import 'core/platform/mimiko_platform.dart';
import 'core/prefs/prefs.dart';
import 'features/downloads/download_worker.dart';
import 'features/player/audio_handler.dart';
import 'features/player/lazy_playback_controller.dart';

Future<void> main() async {
  final startup = Stopwatch()..start();
  void step(String name) => AppLogger.instance.info(
    'старт: $name за ${startup.elapsedMilliseconds} мс',
  );

  WidgetsFlutterBinding.ensureInitialized();
  FrameStats.install();
  unawaited(
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
    ).catchError((Object _) {}),
  );

  final services = AppServices.ensure();
  var prefsTimedOut = false;
  try {
    initialPrefs = await services.readFastStartupPrefs().timeout(
      const Duration(milliseconds: 900),
      onTimeout: () {
        prefsTimedOut = true;
        AppLogger.instance.warn('старт: таймаут быстрого чтения настроек (900 мс)');
        return const Prefs();
      },
    );
  } on Object catch (error) {
    AppLogger.instance.warn('старт: сбой загрузки настроек: $error');
    initialPrefs = const Prefs();
  }
  step('настройки');

  // Запускаем интерфейс сразу через LazyPlaybackController, не дожидаясь
  // системной привязки AudioService: на холодном старте или при фоне HyperOS
  // bindService мог держать чёрный сплэш несколько секунд до первого кадра.
  final lazyController = LazyPlaybackController();
  runApp(AppRoot(controller: lazyController));
  step('runApp');

  unawaited(_initAudioService(services, lazyController, step));

  WidgetsBinding.instance.addPostFrameCallback((_) {
    step('первый кадр');
    unawaited(_postFrameInit(services, prefsTimedOut, step));
  });
}

Future<void> _initAudioService(
  AppServices services,
  LazyPlaybackController lazyController,
  void Function(String) step,
) async {
  MusicBackgroundAudioHandler? createdHandler;
  late final MusicBackgroundAudioHandler handler;
  try {
    handler = await AudioService.init<MusicBackgroundAudioHandler>(
      builder: () => createdHandler ??= MusicBackgroundAudioHandler(services),
      config: AudioServiceConfig(
        androidNotificationChannelId: 'net.nekto.phoneyandex.media',
        androidNotificationChannelName: _channelName(initialPrefs.localeCode),
        androidNotificationChannelDescription: _channelDescription(
          initialPrefs.localeCode,
        ),
        androidNotificationIcon: 'drawable/ic_stat_mimiko',
        // Пауза короче 10 минут не должна ронять foreground-сервис: иначе
        // на Android 17 теряется while-in-use и resume играет в тишину.
        // Ongoing-флаг с этим сочетанием запрещён ассертом плагина.
        androidStopForegroundOnPause: false,
        androidNotificationOngoing: false,
        androidResumeOnClick: true,
        androidNotificationClickStartsActivity: true,
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
        fastForwardInterval: Duration(seconds: 15),
        rewindInterval: Duration(seconds: 15),
      ),
    ).timeout(const Duration(seconds: 4));
  } on TimeoutException {
    AppLogger.instance.warn(
      'старт: таймаут AudioService.init (4 с), продолжаем с локальным handler',
    );
    handler = createdHandler ?? MusicBackgroundAudioHandler(services);
  } on Object catch (error) {
    AppLogger.instance.warn('старт: ошибка AudioService.init: $error');
    handler = createdHandler ?? MusicBackgroundAudioHandler(services);
  }
  lazyController.attach(handler);
  step('плеер');
  unawaited(MimikoPlatform.patchMediaButtons());
}

Future<void> _postFrameInit(
  AppServices services,
  bool prefsTimedOut,
  void Function(String) step,
) async {
  unawaited(_requestNotificationPermission());
  unawaited(_initWorkManager());
  if (prefsTimedOut) {
    try {
      final loaded = await services.readFastStartupPrefs();
      initialPrefs = loaded;
      AppServices.onLateStartupPrefs?.call(loaded);
      await services.warmupAfterFirstFrame(loaded);
    } on Object {
      // Игнорируем: дефолты уже применены.
    }
  } else {
    unawaited(services.warmupAfterFirstFrame(initialPrefs));
  }
  // Аккаунт подтягиваем после первого кадра: логин нужен не для старта,
  // а для запросов к Яндексу, и не должен задерживать окно.
  unawaited(services.restoreAccount());
  step('фоновый прогрев');
}

/// Название канала создаётся один раз на уровне системы и перевести его
/// позже нельзя, поэтому язык читаем из сохранённых настроек заранее.
String _channelName(String? localeCode) =>
    localeCode == 'en' ? 'Playback' : 'Воспроизведение';

String _channelDescription(String? localeCode) => localeCode == 'en'
    ? 'Background music playback'
    : 'Фоновое воспроизведение музыки';

Future<void> _initWorkManager() async {
  try {
    await Workmanager().initialize(downloadCallbackDispatcher);
  } on Object catch (error) {
    AppLogger.instance.warn('WorkManager не инициализирован: $error');
  }
}

Future<void> _requestNotificationPermission() async {
  try {
    final status = await Permission.notification.status;
    if (status.isGranted) return;
    final result = await Permission.notification.request();
    AppLogger.instance.info('разрешение уведомлений: ${result.name}');
  } on Object catch (error) {
    AppLogger.instance.warn('запрос разрешения уведомлений не удался: $error');
  }
}
