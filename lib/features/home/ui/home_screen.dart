import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../../core/content/remix_filter.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/prefs/prefs.dart';
import '../../../features/library/ui/track_like_action.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/player_launch.dart';
import '../../../router/routes.dart';
import '../../../sources/yandex/yandex_station.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/blur_settings.dart';
import '../../../wave_providers.dart';
import '../../../widgets/expressive_shapes.dart';
import '../../../widgets/feedback_icon.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_cover.dart';
import '../wave_mode_label.dart';
import '../../../widgets/expressive_loader.dart';

/// Главная: живой цвет волны во весь экран, крупное название, круглая кнопка
/// запуска и пилюля «что играет».
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _startingWave = false;

  Future<void> _onStartPressed() async {
    if (_startingWave) return;
    setState(() => _startingWave = true);
    try {
      await startWave(ref);
    } finally {
      if (mounted) setState(() => _startingWave = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context);
    final title = ref.watch(waveStationTitleProvider);
    final stationTitle = title.isEmpty ? l.waveTitle : title;
    final station = ref.watch(stationProvider);
    final waveSoundCloud = ref.watch(
      prefsProvider.select((p) => p.waveSoundCloud),
    );
    final modeLabel = station == WaveStationIds.myVibe
        ? waveModeLabel(
            ref.watch(waveSettingsProvider).value,
            l,
            soundCloud: waveSoundCloud,
          )
        : null;
    // Что играет и откуда: «Любимое», артист, плейлист. Для волны эту роль
    // играет modeLabel, поэтому её заголовок не перекрываем.
    final played = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.sourceTitle, s.isRadio, s.current != null),
      ),
    );
    final contextTitle = !played.$2 && played.$3 && played.$1.isNotEmpty
        ? played.$1
        : null;
    final resolving = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => s.resolving && s.current == null,
      ),
    );
    final wave = ref.watch(waveTracksProvider);
    // select: без него весь экран перестраивался на каждый тик позиции.
    final nowPlaying = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.current?.localTrackId, s.current?.coverUrl),
      ),
    );
    final hasTrack = nowPlaying.$1 != null;
    final motion = Motion.of(context);
    final prefs = ref.watch(prefsProvider);
    final scheme = theme.colorScheme;

    final upcoming = wave.value ?? const <WaveTrack>[];
    // Фон ведётся за тем, что играет сейчас, — трек могли включить и из
    // коллекции. Пока играть нечего, берём ближайший трек волны.
    final cover = hasTrack
        ? nowPlaying.$2
        : (upcoming.isEmpty ? null : upcoming.first.source.coverUrl);

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: scheme.surface),
          // Пятна цвета дают движение, обложка — оттенок. Силу размытия
          // обложки задаёт общий раздел «Размытие».
          if (prefs.homeBackground != HomeBackground.cover)
            ColorBlobs(
              colors: [scheme.primary, scheme.tertiary, scheme.secondary],
              speed: motion.enabled && !prefs.reducedEffects ? 1 : 0,
            ),
          if (prefs.homeBackground != HomeBackground.blobs)
            BlurredCover(
              url: cover,
              opacity: switch (prefs.homeCoverTone) {
                HomeCoverTone.darker => 0.32,
                HomeCoverTone.normal => 0.42,
                HomeCoverTone.lighter => 0.55,
              },
              blur: currentBlur.hasCover,
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.surface.withValues(
                    alpha: switch (prefs.homeCoverTone) {
                      HomeCoverTone.darker => 0.55,
                      HomeCoverTone.normal => 0.35,
                      HomeCoverTone.lighter => 0.18,
                    },
                  ),
                  Colors.transparent,
                  scheme.surface.withValues(
                    alpha: switch (prefs.homeCoverTone) {
                      // Низ раньше уходил почти в чёрный и обрезал обложку
                      // чёрной полосой у навигации. Панель и так на своей
                      // подложке, поэтому хватает лёгкого затемнения.
                      HomeCoverTone.darker => 0.30,
                      HomeCoverTone.normal => 0.18,
                      HomeCoverTone.lighter => 0.10,
                    },
                  ),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 20, 8, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: () => showWaveSettingsSheet(context, ref),
                        icon: const Icon(Icons.tune_rounded),
                        tooltip: l.waveTune,
                      ),
                      Expanded(
                        // Крупным текстом — только «Моя волна» без режима.
                        // Любая другая станция, режим или источник — пилюля
                        // с крестиком, который возвращает к «Моей волне».
                        child: switch ((
                          modeLabel,
                          contextTitle,
                          station == WaveStationIds.myVibe,
                        )) {
                          (null, null, true) => Text(
                            stationTitle,
                            style: theme.textTheme.displaySmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                          (final mode?, _, _) => Center(
                            child: _WaveModePill(
                              label: mode,
                              onClear: () =>
                                  _resetWaveMode(context, contextTitle != null),
                            ),
                          ),
                          (null, final playing?, _) => Center(
                            child: _WaveModePill(
                              label: playing,
                              onClear: () =>
                                  ref.read(playbackControllerProvider).stop(),
                            ),
                          ),
                          _ => Center(
                            child: _WaveModePill(
                              label: stationTitle,
                              onClear: () => _backToMyVibe(ref),
                            ),
                          ),
                        },
                      ),
                      IconButton(
                        tooltip: l.navSearch,
                        icon: const Icon(Icons.search_rounded),
                        onPressed: () => context.push(Routes.search),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                _WaveStage(
                  busy: wave.isLoading || resolving || _startingWave,
                  cover: cover,
                  onStart: _onStartPressed,
                ),
                const SizedBox(height: 16),
                _WaveControls(
                  wave: wave.value ?? const [],
                  failed: wave.hasError,
                ),
                const Spacer(),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _backToMyVibe(WidgetRef ref) async {
    ref.read(stationProvider.notifier).select(WaveStationIds.myVibe);
    ref.invalidate(waveTracksProvider);
    if (ref.read(playerSnapshotProviderValue).isRadio) {
      await startWave(ref);
    }
  }

  Future<void> _resetWaveMode(
    BuildContext context,
    bool hasNonRadioContext,
  ) async {
    final source = ref.read(yandexSourceProvider);
    if (source == null) return;
    final previousSettings = ref.read(waveSettingsProvider).value;
    final previousSoundCloud = ref.read(prefsProvider).waveSoundCloud;
    final messenger = ScaffoldMessenger.of(context);
    final rejectedNote = AppLocalizations.of(context).waveRejectedNote;

    AppLogger.instance.info(
      'волна: мгновенный сброс режима (context=$hasNonRadioContext)',
    );
    // Сбрасываем оба состояния синхронно до сетевого запроса: пилюля гаснет
    // в 0 мс и не мигает 1 секунду старым текстом (BUG-31).
    unawaited(ref.read(prefsProvider.notifier).setWaveSoundCloud(false));
    ref
        .read(waveSettingsProvider.notifier)
        .setOptimistic(const WaveSettings());
    if (hasNonRadioContext) {
      unawaited(ref.read(playbackControllerProvider).stop());
    }
    ref.invalidate(waveTracksProvider);

    final ok = await source.station.saveSettings(
      WaveStationIds.myVibe,
      const WaveSettings(),
    );
    if (!ok) {
      unawaited(
        ref.read(prefsProvider.notifier).setWaveSoundCloud(previousSoundCloud),
      );
      ref.read(waveSettingsProvider.notifier).setOptimistic(previousSettings);
      if (mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(rejectedNote)));
      }
      return;
    }
    if (mounted && ref.read(playerSnapshotProviderValue).isRadio) {
      await startWave(ref);
    }
  }
}

class _WaveModePill extends StatelessWidget {
  const _WaveModePill({required this.label, required this.onClear});

  final String label;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          PressableScale(
            minScale: 0.8,
            onTap: onClear,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.close_rounded,
                size: 16,
                color: scheme.onPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveStage extends ConsumerWidget {
  const _WaveStage({
    required this.cover,
    required this.busy,
    required this.onStart,
  });

  final String? cover;
  final bool busy;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final motion = Motion.of(context);
    // Пока трека нет — большая кнопка запуска, как на волне в Яндекс Музыке.
    // Когда трек пошёл — обложка без наложенных кнопок: пауза живёт отдельным
    // кругом рядом с плашкой, а не поверх картинки.
    final hasTrack = ref.watch(
      playerSnapshotProviderValue.select((s) => s.current != null),
    );

    final Widget stage = !hasTrack
        ? _startButton(context, l, scheme, motion)
        : _coverStage(context, scheme, motion);
    if (!motion.enabled) return stage;
    // Запуск волны: кнопка уходит в точку, а обложка вырастает из неё с
    // лёгким поворотом — видно, что тап сработал и музыка пошла.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      reverseDuration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: const Interval(0, 0.6),
        ),
        child: ScaleTransition(
          scale: Tween(begin: 0.55, end: 1.0).animate(animation),
          child: RotationTransition(
            turns: Tween(begin: -0.04, end: 0.0).animate(animation),
            child: child,
          ),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(hasTrack), child: stage),
    );
  }

  Widget _startButton(
    BuildContext context,
    AppLocalizations l,
    ColorScheme scheme,
    Motion motion,
  ) {
    return Tooltip(
      message: busy ? l.commonLoading : l.waveStart,
      child: SizedBox(
        width: 116,
        height: 116,
        child: PressableScale(
          minScale: 0.9,
          onTap: busy ? null : onStart,
          child: AnimatedContainer(
            duration: motion.morph,
            curve: Curves.easeOutBack,
            decoration: BoxDecoration(
              color: busy ? scheme.surfaceContainerHigh : scheme.primary,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: busy ? 0 : 0.35),
                  blurRadius: 34,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: busy
                ? Padding(
                    padding: const EdgeInsets.all(34),
                    child: ExpressiveLoader(color: scheme.onPrimary),
                  )
                : Icon(
                    Icons.play_arrow_rounded,
                    size: 58,
                    color: scheme.onPrimary,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _coverStage(BuildContext context, ColorScheme scheme, Motion motion) {
    // Вся обложка ведёт в плеер: отдельной кнопки поверх картинки нет.
    // Обложка квадратная со скруглением, как в плеере и карточках.
    // Смена трека — мягкий перелив обложки, а не мгновенная подмена.
    final art = cover == null
        ? Container(
            key: const ValueKey('none'),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(32),
            ),
            child: Icon(
              Icons.music_note_rounded,
              size: 64,
              color: scheme.onSurfaceVariant,
            ),
          )
        : TrackCover(key: ValueKey(cover), url: cover, size: 232, radius: 32);
    return PressableScale(
      minScale: 0.96,
      onTap: () => openPlayer(context),
      child: SizedBox(
        width: 232,
        height: 232,
        child: !motion.enabled
            ? art
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.92, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: art,
              ),
      ),
    );
  }
}

class _WaveControls extends ConsumerWidget {
  const _WaveControls({required this.wave, required this.failed});

  final List<WaveTrack> wave;
  final bool failed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context);
    final motion = Motion.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.current, s.playing, s.liked),
      ),
    );
    final current = state.$1;
    final playing = state.$2;
    final liked = state.$3;
    final next = wave.isNotEmpty ? wave.first.source : null;

    final text =
        current?.title ??
        next?.title ??
        (failed ? l.waveQueueFailed : l.waveNotStarted);
    final subtitle = current?.artist ?? next?.artists.join(', ');
    final controller = ref.read(playbackControllerProvider);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // Пока волна не запущена, единственный play — большая кнопка выше;
          // маленький пульт появляется только у играющего трека, как в Яндексе.
          if (current != null) ...[
            _RoundAction(
              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              tooltip: playing ? l.commonPause : l.commonPlay,
              onTap: controller.togglePlay,
              primary: true,
              round: playing,
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            // Тап по плашке трека открывает полный плеер, как мини-плеер.
            child: PressableScale(
              minScale: 0.97,
              onTap: current == null ? null : () => openPlayer(context),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(28),
                ),
                // Как в Яндекс Музыке на ПК: сама плашка заливается по мере
                // проигрывания — пройденная часть светлее.
                child: Stack(
                  children: [
                    if (current != null)
                      const Positioned.fill(child: _PillProgressFill()),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: AnimatedSwitcher(
                        duration: motion.micro(240),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, 0.12),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: Column(
                          key: ValueKey('${current?.localTrackId}:$text'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              text,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (subtitle != null && subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (current != null) ...[
            const SizedBox(width: 8),
            _RoundAction(
              icon: liked
                  ? Icons.favorite_rounded
                  : Icons.favorite_outline_rounded,
              tooltip: liked ? l.commonUnlike : l.commonLike,
              active: liked,
              feedbackKind: FeedbackAnimKind.like,
              itemKey: current.localTrackId,
              onTap: () => toggleCurrentTrackLike(context, ref, current, liked),
            ),
          ],
        ],
      ),
    );
  }
}

/// Заливка плашки трека по прогрессу; перестраивается только она.
class _PillProgressFill extends ConsumerWidget {
  const _PillProgressFill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.position, s.duration)),
    );
    final total = data.$2.inMilliseconds;
    final value = total == 0
        ? 0.0
        : (data.$1.inMilliseconds / total).clamp(0.0, 1.0);
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: value,
        heightFactor: 1,
        child: ColoredBox(color: scheme.onSurface.withValues(alpha: 0.10)),
      ),
    );
  }
}

/// Круглая стеклянная кнопка пульта волны: play/pause и «любимое» стоят
/// по бокам плашки трека.
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.primary = false,
    this.round = true,
    this.feedbackKind,
    this.itemKey,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  /// Залита акцентом (play/pause).
  final bool primary;

  /// Круг; иначе скруглённый квадрат — play на паузе, как в плеере M3.
  final bool round;
  final FeedbackAnimKind? feedbackKind;
  final Object? itemKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final motion = Motion.of(context);
    final iconColor = primary
        ? scheme.onPrimary
        : active
        ? scheme.primary
        : scheme.onSurface;
    return Tooltip(
      message: tooltip,
      child: PressableScale(
        minScale: 0.88,
        onTap: onTap,
        child: AnimatedContainer(
          duration: motion.morph,
          curve: Curves.easeOutBack,
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: primary
                ? scheme.primary
                : active
                ? scheme.primary.withValues(alpha: 0.22)
                : scheme.surfaceContainerHighest.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(round ? 28 : 16),
          ),
          child: Center(
            child: feedbackKind != null
                ? FeedbackIcon(
                    icon: icon,
                    kind: feedbackKind!,
                    active: active,
                    itemKey: itemKey,
                    size: 28,
                    color: iconColor,
                  )
                : MorphIcon(icon, size: 28, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// Настройки волны так же, как в Яндексе: спокойное ↔ активное, знакомое ↔
/// новое, язык. Пишется прямо в станцию — рекомендации меняются на аккаунте.
Future<void> showWaveSettingsSheet(BuildContext context, WidgetRef ref) =>
    showModalBottomSheet<void>(
      useRootNavigator: true,
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _WaveSettingsSheet(),
    );

class _WaveSettingsSheet extends ConsumerStatefulWidget {
  const _WaveSettingsSheet();

  @override
  ConsumerState<_WaveSettingsSheet> createState() => _WaveSettingsSheetState();
}

class _WaveSettingsSheetState extends ConsumerState<_WaveSettingsSheet> {
  bool _loaded = false;
  bool _saving = false;
  String? _note;

  /// Абсолютная позиция в бесконечной ленте: остаток от числа режимов даёт
  /// выбранный режим, поэтому крутить можно в обе стороны без упора.
  int _page = _ring;
  late final PageController _wheel = PageController(
    // 0.2 — в кадре пять карточек: видно, что пресетов больше трёх.
    viewportFraction: 0.2,
    initialPage: _page,
  );

  /// Стартуем в середине ленты: первый свайп назад не должен упираться в край.
  /// Кратно числу режимов: 5400 % 12 == 0, поэтому в центре «Обычная волна».
  static const int _ring = 5400;

  @override
  void initState() {
    super.initState();
    final current = ref.read(waveSettingsProvider).value;
    final sc = ref.read(prefsProvider).waveSoundCloud;
    _page = _ring + _activeModeIndex(current, sc);
    _loaded = true;
  }

  static int _activeModeIndex(WaveSettings? s, bool soundCloud) {
    if (soundCloud) return 1;
    return switch (s?.diversity) {
      'favorite' => 2,
      'discover' => 3,
      'popular' => 4,
      _ => switch (s?.moodEnergy) {
        'active' => 5,
        'fun' => 6,
        'calm' => 7,
        'sad' => 8,
        _ => switch (s?.language) {
          'russian' => 9,
          'not-russian' => 10,
          'without-words' => 11,
          _ => 0,
        },
      },
    };
  }

  @override
  void dispose() {
    _wheel.dispose();
    super.dispose();
  }

  List<_WaveModeOption> _modes(AppLocalizations l) => [
    _WaveModeOption(
      label: l.waveBackToUsual,
      icon: Icons.restart_alt_rounded,
      color: const Color(0xFF8E8E93),
      settings: const WaveSettings(),
    ),
    // Обычная волна с подмешанными треками SoundCloud — режим колеса, а не
    // отдельный переключатель: выбирается и сбрасывается как остальные.
    _WaveModeOption(
      label: l.waveModeSoundCloud,
      icon: Icons.cloud_rounded,
      color: const Color(0xFFFF5500),
      settings: const WaveSettings(),
      soundCloud: true,
    ),
    _WaveModeOption(
      label: l.diversityFavorite,
      icon: Icons.favorite_rounded,
      color: const Color(0xFFE85D75),
      settings: const WaveSettings(diversity: 'favorite'),
    ),
    _WaveModeOption(
      label: l.diversityDiscover,
      icon: Icons.explore_rounded,
      color: const Color(0xFF5B7CFA),
      settings: const WaveSettings(diversity: 'discover'),
    ),
    _WaveModeOption(
      label: l.diversityPopular,
      icon: Icons.trending_up_rounded,
      color: const Color(0xFFF08A3C),
      settings: const WaveSettings(diversity: 'popular'),
    ),
    _WaveModeOption(
      label: l.moodEnergyActive,
      icon: Icons.bolt_rounded,
      color: const Color(0xFFE3A21A),
      settings: const WaveSettings(moodEnergy: 'active'),
    ),
    _WaveModeOption(
      label: l.moodEnergyFun,
      icon: Icons.sentiment_very_satisfied_rounded,
      color: const Color(0xFFF3C344),
      settings: const WaveSettings(moodEnergy: 'fun'),
    ),
    _WaveModeOption(
      label: l.moodEnergyCalm,
      icon: Icons.self_improvement_rounded,
      color: const Color(0xFF3FAE9A),
      settings: const WaveSettings(moodEnergy: 'calm'),
    ),
    _WaveModeOption(
      label: l.moodEnergySad,
      icon: Icons.water_drop_rounded,
      color: const Color(0xFF6C86B8),
      settings: const WaveSettings(moodEnergy: 'sad'),
    ),
    _WaveModeOption(
      label: l.languageRussian,
      icon: Icons.translate_rounded,
      color: const Color(0xFFD65A5A),
      settings: const WaveSettings(language: 'russian'),
    ),
    _WaveModeOption(
      label: l.languageForeign,
      icon: Icons.public_rounded,
      color: const Color(0xFF7A6CE0),
      settings: const WaveSettings(language: 'not-russian'),
    ),
    _WaveModeOption(
      label: l.languageInstrumental,
      icon: Icons.music_off_rounded,
      color: const Color(0xFF6E8A8A),
      settings: const WaveSettings(language: 'without-words'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context);
    final modes = _modes(l);
    final selected = modes[_page % modes.length];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.waveSettingsTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(
              '${l.waveTitle} · ${selected.label}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (!_loaded)
              const SizedBox(
                height: 160,
                child: Center(child: ExpressiveLoader()),
              )
            else
              SizedBox(
                height: 160,
                child: PageView.builder(
                  controller: _wheel,
                  // itemCount: null — лента бесконечная в обе стороны.
                  onPageChanged: (index) => setState(() => _page = index),
                  itemBuilder: (context, index) => _ModeCard(
                    controller: _wheel,
                    index: index,
                    option: modes[index % modes.length],
                    onTap: () => _wheel.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              l.waveWheelHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            const _RemixFilterBlock(),
            if (_note != null) ...[
              const SizedBox(height: 8),
              Text(_note!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      shape: const StadiumBorder(),
                      side: BorderSide(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.65,
                        ),
                      ),
                      textStyle: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l.waveClose),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      shape: const StadiumBorder(),
                      textStyle: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: _loaded && !_saving
                        ? () => _start(selected)
                        : null,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: ExpressiveLoader(),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 22),
                    label: Text(l.waveListen),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _start(_WaveModeOption option) async {
    final l = AppLocalizations.of(context);
    final source = ref.read(yandexSourceProvider);
    if (source == null) return;

    setState(() {
      _saving = true;
      _note = null;
    });
    final ok = await source.station.saveSettings(
      WaveStationIds.myVibe,
      option.settings,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _saving = false;
        _note = l.waveRejectedNote;
      });
      return;
    }
    ref
        .read(waveSettingsProvider.notifier)
        .setOptimistic(option.settings);
    await ref.read(prefsProvider.notifier).setWaveSoundCloud(option.soundCloud);
    if (!mounted) return;
    ref.read(stationProvider.notifier).select(WaveStationIds.myVibe);
    ref.invalidate(waveTracksProvider);
    final started = await startWave(ref);
    if (!mounted) return;
    setState(() => _saving = false);
    if (started) {
      Navigator.of(context).pop();
    } else {
      setState(() => _note = l.waveNotStarted);
    }
  }
}

/// «Без перезаливов»: чипсы slowed / sped up / nightcore… Выбор сохраняется
/// сразу и действует на следующую пачку волны.
class _RemixFilterBlock extends ConsumerWidget {
  const _RemixFilterBlock();

  static IconData _icon(RemixKind kind) => switch (kind) {
    RemixKind.slowed => Icons.slow_motion_video_rounded,
    RemixKind.spedUp => Icons.fast_forward_rounded,
    RemixKind.nightcore => Icons.nightlight_round,
    RemixKind.bassBoost => Icons.graphic_eq_rounded,
    RemixKind.eightD => Icons.surround_sound_rounded,
    RemixKind.mylancore => Icons.cloud_queue_rounded,
  };

  static String _label(AppLocalizations l, RemixKind kind) => switch (kind) {
    RemixKind.slowed => l.remixSlowed,
    RemixKind.spedUp => l.remixSpedUp,
    RemixKind.nightcore => l.remixNightcore,
    RemixKind.bassBoost => l.remixBassBoost,
    RemixKind.eightD => l.remix8d,
    RemixKind.mylancore => l.remixMylancore,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = AppLocalizations.of(context);
    final enabled = ref.watch(prefsProvider.select((p) => p.remixFilter));
    final notifier = ref.read(prefsProvider.notifier);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.filter_alt_outlined,
                size: 17,
                color: scheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l.remixFilterTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: enabled.isEmpty
                      ? scheme.surfaceContainerHighest
                      : scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  enabled.isEmpty
                      ? l.blurOff
                      : '${enabled.length}/${RemixKind.values.length}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: enabled.isEmpty
                        ? scheme.onSurfaceVariant
                        : scheme.onPrimaryContainer,
                  ),
                ),
              ),
              if (enabled.isNotEmpty) ...[
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(100),
                  onTap: () => notifier.setRemixFilter(const {}),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < RemixKind.values.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              children: [
                for (var col = 0; col < 2; col++) ...[
                  if (col > 0) const SizedBox(width: 8),
                  if (i + col < RemixKind.values.length)
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final kind = RemixKind.values[i + col];
                          return _RemixChip(
                            icon: _icon(kind),
                            label: _label(l, kind),
                            selected: enabled.contains(kind),
                            onTap: () => notifier.setRemixFilter(
                              enabled.contains(kind)
                                  ? {...enabled.where((k) => k != kind)}
                                  : {...enabled, kind},
                            ),
                          );
                        },
                      ),
                    )
                  else
                    const Spacer(),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RemixChip extends StatelessWidget {
  const _RemixChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final motion = Motion.of(context);
    final bg = selected
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest.withValues(alpha: 0.7);
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return PressableScale(
      minScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: motion.micro(180),
        curve: Curves.easeOutCubic,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.outlineVariant.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaveModeOption {
  const _WaveModeOption({
    required this.label,
    required this.icon,
    required this.color,
    required this.settings,
    this.soundCloud = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final WaveSettings settings;
  final bool soundCloud;
}

/// Карточка режима: тональная плашка с иконкой в цвете режима. Выбранная
/// становится акцентной, скругляется сильнее, а иконка — «печеньем».
class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.controller,
    required this.index,
    required this.option,
    required this.onTap,
  });

  final PageController controller;
  final int index;
  final _WaveModeOption option;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final page = controller.hasClients
            ? (controller.page ?? controller.initialPage.toDouble())
            : controller.initialPage.toDouble();
        final delta = (page - index).abs();
        // Крайние карточки гаснут сильнее: намёк, что колесо продолжается.
        // Живое размытие было здесь же, но на каждом кадре свайпа оно
        // пересчитывалось для пяти карточек — 65% кадров не успевали.
        // M3 Expressive: центральная карточка скругляется сильнее, а
        // иконка в ней превращается в «печенье» — форма показывает выбор.
        final focus = (1 - delta).clamp(0.0, 1.0);
        return Transform.scale(
          scale: 1 - 0.08 * delta.clamp(0.0, 2.0),
          child: Opacity(
            opacity: (1 - 0.22 * delta).clamp(0.25, 1.0),
            child: PressableScale(
              onTap: onTap,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                decoration: BoxDecoration(
                  // Тональная заливка цветом режима поверх поверхности M3.
                  color: Color.alphaBlend(
                    option.color.withValues(alpha: 0.14 + 0.16 * focus),
                    scheme.surfaceContainerHigh,
                  ),
                  borderRadius: BorderRadius.circular(16 + 12 * focus),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    RepaintBoundary(
                      child: ClipPath(
                        clipper: CookieClipper(lobes: 8, depth: 0.08 * focus),
                        child: Container(
                          width: 42,
                          height: 42,
                          color: option.color,
                          child: Icon(option.icon, size: 22, color: Colors.white),
                        ),
                      ),
                    ),
                    child!,
                  ],
                ),
              ),
            ),
          ),
        );
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 7),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            // Одиночное слово ужимаем целиком, фразу переносим по словам:
            // пять карточек оставляют мало ширины.
            child: option.label.contains(' ')
                ? Text(
                    option.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 11,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      option.label,
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
