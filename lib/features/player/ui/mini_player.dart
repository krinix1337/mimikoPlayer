import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/prefs/prefs.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/library/ui/track_like_action.dart';
import '../../../features/player/player_snapshot.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/player_launch.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/blur_settings.dart';
import '../../../theme/keyboard_theme.dart';
import '../../../theme/surface.dart';
import '../../../widgets/feedback_icon.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_cover.dart';

/// Полоска «сейчас играет» над навигацией — цельная капсула со встроенным
/// прогрессом внутри и быстрым лайком, без акцента из обложки трека.
/// Нет трека — нет полоски.
class MiniPlayer extends ConsumerStatefulWidget {
  const MiniPlayer({super.key, this.hidden = false});

  /// true — пилюля не нужна на этом экране (волна во время игры). Слот при
  /// этом остаётся в дереве и высота уходит анимацией, без скачка.
  final bool hidden;

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer>
    with TickerProviderStateMixin {
  late final AnimationController _visibility = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addStatusListener(_onAnimationStatus);
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  NowPlaying? _lastCurrent;
  bool? _lastVisible;
  double _drag = 0;
  double _settleFrom = 0;
  double _settleTo = 0;
  bool _dragging = false;
  bool _settling = false;
  int _swipeToken = 0;
  int? _optimisticIndex;
  int? _freezeIndex;
  int _lastIndex = -1;
  String? _lastTrackId;
  double _slotWidth = 220;
  Timer? _optimisticTimer;
  final Set<String> _prefetchedCovers = <String>{};

  @override
  void initState() {
    super.initState();
    _settle.addListener(() {
      final value = Curves.easeOutCubic.transform(_settle.value);
      if (mounted) {
        setState(() => _drag = _settleFrom + (_settleTo - _settleFrom) * value);
      }
    });
  }

  @override
  void dispose() {
    _optimisticTimer?.cancel();
    _visibility.removeStatusListener(_onAnimationStatus);
    _visibility.dispose();
    _settle.dispose();
    super.dispose();
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _lastVisible == false &&
        mounted) {
      setState(() => _lastCurrent = null);
    }
  }

  void _syncVisibility(bool visible, Motion motion) {
    if (_lastVisible == null) {
      _lastVisible = visible;
      _visibility.value = visible ? 1.0 : 0.0;
      return;
    }
    if (_lastVisible == visible) return;
    _lastVisible = visible;
    AppLogger.instance.info('mini_player: visible=$visible');
    if (!motion.enabled) {
      _visibility.value = visible ? 1.0 : 0.0;
      if (!visible) _lastCurrent = null;
      return;
    }
    _visibility.duration = visible ? motion.micro(260) : motion.micro(220);
    if (visible) {
      _visibility.forward();
    } else {
      _visibility.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    // select: позиция меняется несколько раз в секунду, и без него пилюля
    // пересобиралась целиком на каждом тике.
    final snapshot = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.current, s.playing, s.buffering, s.liked),
      ),
    );
    final place = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.queue, s.index)),
    );
    final current = snapshot.$1;
    final queue = place.$1;
    final snapshotIndex = place.$2;
    if (_optimisticIndex != null &&
        (_optimisticIndex == snapshotIndex ||
            _optimisticIndex! < 0 ||
            _optimisticIndex! >= queue.length)) {
      _optimisticIndex = null;
    }
    final activeIndex = _freezeIndex ?? _optimisticIndex ?? snapshotIndex;
    final expectedId = activeIndex >= 0 && activeIndex < queue.length
        ? queue[activeIndex]
        : null;
    final previewTrack =
        expectedId != null && expectedId != current?.localTrackId
        ? ref.watch(trackPreviewProvider(expectedId)).value
        : null;
    final displayed = previewTrack ?? current;
    final nextTrack = activeIndex >= 0 && queue.length > activeIndex + 1
        ? ref.watch(trackPreviewProvider(queue[activeIndex + 1])).value
        : null;
    final prevTrack = activeIndex > 0 && activeIndex - 1 < queue.length
        ? ref.watch(trackPreviewProvider(queue[activeIndex - 1])).value
        : null;

    final prefetchUrls = <String>[];
    for (final offset in const [-1, 1, 2]) {
      final idx = activeIndex + offset;
      if (idx < 0 || idx >= queue.length) continue;
      final preview = ref.watch(trackPreviewProvider(queue[idx])).value;
      final url = preview?.coverUrl;
      if (url != null && url.isNotEmpty) prefetchUrls.add(url);
    }
    if (prefetchUrls.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final url in prefetchUrls) {
          if (!_prefetchedCovers.add(url)) continue;
          if (_prefetchedCovers.length > 48) {
            _prefetchedCovers.remove(_prefetchedCovers.first);
          }
          unawaited(TrackCover.prefetch(context, url: url, size: 46));
        }
      });
    }

    if (!_settling &&
        !_dragging &&
        _optimisticIndex == null &&
        _lastTrackId != displayed?.localTrackId) {
      _lastTrackId = displayed?.localTrackId;
      if (_drag != 0) {
        _settle.stop();
        _drag = 0;
      }
    }
    if (!_settling &&
        _optimisticIndex == null &&
        snapshotIndex != _lastIndex) {
      _lastIndex = snapshotIndex;
    }

    if (displayed != null) _lastCurrent = displayed;
    final motion = Motion.of(context);
    final visible = current != null && !widget.hidden;
    _syncVisibility(visible, motion);

    final shown = displayed ?? _lastCurrent;
    if (shown == null || (_visibility.isDismissed && !visible)) {
      return const SizedBox.shrink();
    }

    final l = AppLocalizations.of(context);
    final controller = ref.read(playbackControllerProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final corner = ref.watch(prefsProvider.select((p) => p.corner));
    final pillRadius = corner.radius;
    final coverRadius = switch (corner) {
      CornerRadius.soft => 6.0,
      CornerRadius.round => 11.0,
      CornerRadius.pill => 16.0,
    };
    // Те же поля, что у нижней панели: иначе пилюля шире на пару пикселей.
    final compact = ref.watch(prefsProvider.select((p) => p.compactUi));
    final side = compact ? 16.0 : 12.0;
    final liked = snapshot.$4;

    return AnimatedBuilder(
      animation: _visibility,
      builder: (context, child) {
        final raw = _visibility.value;
        final t = Curves.easeOutCubic.transform(raw);
        if (t <= 0.001) return const SizedBox.shrink();
        final animating = raw < 0.99;
        // При скрытии/появлении отключаем BackdropFilter (Opacity + blur в
        // Impeller рисуют жёсткую прямоугольную границу под пилюлей) и
        // сжимаем слот к нижнему краю без ClipRect и сдвига вниз, чтобы низ
        // пилюли никогда не резало ровной линией над панелью навигации.
        final opacity = Curves.easeOut.transform(raw).clamp(0.0, 1.0);
        return Align(
          alignment: Alignment.bottomCenter,
          heightFactor: t,
          child: Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: 0.92 + 0.08 * t,
              alignment: Alignment.bottomCenter,
              child: KeyedSubtree(
                key: const ValueKey('pill'),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side, 6, side, 4),
                  child: AppSurface(
                    radius: pillRadius,
                    blurSigma: animating ? 0.0 : null,
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.42),
                      width: 1,
                    ),
                    // Слегка подсвечиваем капсулу плеера тональным акцентом темы,
                    // чтобы она выразительно отделялась от нижней панели навигации.
                    color: kKeyboardTestTheme
                        ? scheme.surfaceContainerHigh
                        : Color.alphaBlend(
                            scheme.primary.withValues(alpha: 0.08),
                            scheme.surfaceContainerHighest,
                          ).withValues(
                            alpha: animating
                                ? 0.97
                                : (currentBlur.hasBottom ? 0.78 : 0.97),
                          ),
                    shadow: false,
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Свайп вверх разворачивает плеер; свайп по горизонтали интерактивно
        // листает обложку и название к соседнему треку, как в Яндексе.
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -250) {
            openPlayer(context);
          }
        },
        onHorizontalDragStart: (_) {
          _swipeToken++;
          _settle.stop();
          if (_settling) {
            _settling = false;
            if (_freezeIndex != null) {
              _freezeIndex = null;
              _lastTrackId = null;
            }
          }
          _drag = 0;
          _dragging = true;
        },
        onHorizontalDragUpdate: (details) {
          final nextDrag = _drag + details.delta.dx;
          final hasNext = activeIndex >= 0 && activeIndex + 1 < queue.length;
          final hasPrev = activeIndex > 0 && activeIndex - 1 < queue.length;
          final damped =
              (nextDrag < 0 && !hasNext) || (nextDrag > 0 && !hasPrev)
              ? _drag + details.delta.dx * 0.35
              : nextDrag;
          setState(() {
            _drag = damped.clamp(-_slotWidth, _slotWidth).toDouble();
          });
        },
        onHorizontalDragEnd: (details) => _onHorizontalDragEnd(
          details,
          queue,
          activeIndex,
          snapshotIndex,
          motion,
        ),
        onHorizontalDragCancel: () {
          _dragging = false;
          if (!_settling && _drag != 0) {
            unawaited(_animateDragTo(0, motion));
          }
        },
        child: InkWell(
          onTap: () => openPlayer(context),
          child: Stack(
            children: [
              SizedBox(
                // Фиксированная высота: обложка, две строки и кнопки считаются
                // от одной оси, поэтому строка не «плавает» по вертикали.
                height: 64,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.maxWidth > 0
                                ? constraints.maxWidth
                                : 220.0;
                            _slotWidth = width;
                            final offset = _drag.clamp(-width, width).toDouble();
                            final sideDir = offset < 0
                                ? 1
                                : (offset > 0 ? -1 : 0);
                            final incoming = sideDir == 1
                                ? nextTrack
                                : (sideDir == -1 ? prevTrack : null);
                            final progress = (offset.abs() / width).clamp(
                              0.0,
                              1.0,
                            );
                            return ClipRect(
                              child: SizedBox(
                                height: 62,
                                width: width,
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  clipBehavior: Clip.hardEdge,
                                  children: [
                                    // Фиксированные два слота с ключами на уровне Stack,
                                    // чтобы появление входящего трека не сдвигало индекс
                                    // текущего элемента и не сбрасывало его наследников.
                                    KeyedSubtree(
                                      key: const ValueKey('mini_in_slot'),
                                      child: incoming != null && sideDir != 0
                                          ? Transform.translate(
                                              offset: Offset(
                                                offset + sideDir * width,
                                                0,
                                              ),
                                              child: Opacity(
                                                opacity:
                                                    (0.42 + 0.58 * progress)
                                                        .clamp(0.0, 1.0),
                                                child: SizedBox(
                                                  width: width,
                                                  height: 62,
                                                  child: _MiniTrackContent(
                                                    key: ValueKey(
                                                      'mini_in_${incoming.localTrackId}',
                                                    ),
                                                    track: incoming,
                                                    buffering: false,
                                                    coverRadius: coverRadius,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                    KeyedSubtree(
                                      key: const ValueKey('mini_cur_slot'),
                                      child: Transform.translate(
                                        offset: Offset(offset, 0),
                                        child: Opacity(
                                          opacity: (1.0 - 0.14 * progress)
                                              .clamp(0.0, 1.0),
                                          child: SizedBox(
                                            width: width,
                                            height: 62,
                                            child: _MiniTrackContent(
                                              key: ValueKey(
                                                'mini_cur_${shown.localTrackId}',
                                              ),
                                              track: shown,
                                              buffering: snapshot.$3,
                                              coverRadius: coverRadius,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 4),
                      _MiniLikeButton(
                        liked: liked,
                        trackId: shown.localTrackId,
                        tooltip: liked ? l.commonUnlike : l.commonLike,
                        onPressed: () =>
                            toggleCurrentTrackLike(context, ref, shown, liked),
                      ),
                      const SizedBox(width: 4),
                      _TinyButton(
                        tooltip: snapshot.$2 ? l.commonPause : l.commonPlay,
                        icon: snapshot.$2
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        radius: (pillRadius * 0.56).clamp(10.0, 18.0),
                        onPressed: controller.togglePlay,
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: (pillRadius * 0.48).clamp(8.0, 16.0),
                right: (pillRadius * 0.48).clamp(8.0, 16.0),
                bottom: 0,
                height: 2.8,
                child: const RepaintBoundary(child: _MiniPillProgress()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onHorizontalDragEnd(
    DragEndDetails details,
    List<String> queue,
    int activeIndex,
    int snapshotIndex,
    Motion motion,
  ) async {
    _dragging = false;
    final vx = details.primaryVelocity ?? 0;
    final dragged = _drag;
    final width = _slotWidth;
    final distanceThreshold = (width * 0.28).clamp(48.0, 84.0);
    final passedThreshold =
        vx.abs() >= 220 || dragged.abs() >= distanceThreshold;
    if (!passedThreshold) {
      if (dragged != 0) unawaited(_animateDragTo(0, motion));
      return;
    }

    final forward = vx < 0 || (vx == 0 && dragged < 0);
    final neighborIndex = activeIndex + (forward ? 1 : -1);
    final hasNeighbor = neighborIndex >= 0 && neighborIndex < queue.length;
    final controller = ref.read(playbackControllerProvider);

    void dispatchSkip() {
      if (!hasNeighbor) {
        if (forward) {
          unawaited(controller.skipNext());
        } else {
          unawaited(controller.skipPrevious());
        }
        return;
      }
      if (forward && neighborIndex == snapshotIndex + 1) {
        unawaited(controller.skipNext());
      } else if (!forward && neighborIndex == snapshotIndex - 1) {
        unawaited(controller.skipPrevious());
      } else {
        unawaited(controller.skipToIndex(neighborIndex));
      }
    }

    if (!hasNeighbor) {
      unawaited(_animateDragTo(0, motion));
      dispatchSkip();
      return;
    }

    final neighborId = queue[neighborIndex];
    final token = ++_swipeToken;
    _freezeIndex = activeIndex;
    _optimisticIndex = neighborIndex;
    _settling = true;
    dispatchSkip();
    _optimisticTimer?.cancel();
    _optimisticTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted || token != _swipeToken || _optimisticIndex == null) return;
      setState(() => _optimisticIndex = null);
    });
    await _animateDragTo(forward ? -width : width, motion);
    if (!mounted || token != _swipeToken) return;
    setState(() {
      _settling = false;
      _freezeIndex = null;
      _drag = 0;
      _lastTrackId = neighborId;
      _lastIndex = neighborIndex;
    });
  }

  Future<void> _animateDragTo(double target, Motion motion) {
    if (!motion.enabled) {
      setState(() => _drag = target);
      return Future<void>.value();
    }
    _settle.duration = motion.micro(220);
    _settleFrom = _drag;
    _settleTo = target;
    return _settle.forward(from: 0).whenComplete(() {});
  }
}

class _MiniTrackContent extends StatelessWidget {
  const _MiniTrackContent({
    super.key,
    required this.track,
    required this.buffering,
    required this.coverRadius,
  });

  final NowPlaying track;
  final bool buffering;
  final double coverRadius;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Без Hero: перелёт обложки в пилюлю при закрытии плеера шёл снизу
          // экрана и дёргал обложку, когда пилюля уезжала.
          TrackCover(
            url: track.coverUrl,
            size: 46,
            radius: coverRadius,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _MiniDownloadPin(trackId: track.localTrackId),
                  ],
                ),
                Text(
                  buffering ? l.commonLoading : track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniDownloadPin extends ConsumerWidget {
  const _MiniDownloadPin({required this.trackId});

  final String trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(isDownloadedProvider(trackId)).value ?? false;
    if (!stored) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Icon(
        Icons.offline_pin_rounded,
        size: 14,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

class _MiniLikeButton extends StatelessWidget {
  const _MiniLikeButton({
    required this.liked,
    required this.trackId,
    required this.tooltip,
    required this.onPressed,
  });

  final bool liked;
  final String trackId;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: FeedbackIcon(
        icon: liked ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
        kind: FeedbackAnimKind.like,
        active: liked,
        itemKey: trackId,
        size: 22,
        color: liked ? scheme.primary : scheme.onSurface,
      ),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    );
  }
}

class _TinyButton extends StatelessWidget {
  const _TinyButton({
    required this.icon,
    required this.tooltip,
    required this.radius,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final double radius;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton.filledTonal(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: EdgeInsets.zero,
        minimumSize: const Size(40, 40),
        maximumSize: const Size(40, 40),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: MorphIcon(
        icon,
        size: 24,
        color: scheme.onPrimaryContainer,
      ),
    );
  }
}

/// Тонкая полоса прогресса у нижнего края мини-плеера в акцентном цвете темы
/// (без извлечения цвета из обложки и без затемнения контента внутри).
class _MiniPillProgress extends ConsumerWidget {
  const _MiniPillProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(prefsProvider.select((p) => p.miniPlayerProgress));
    if (!enabled) return const SizedBox.shrink();
    final data = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.position, s.duration)),
    );
    final total = data.$2.inMilliseconds;
    final value = total == 0
        ? 0.0
        : (data.$1.inMilliseconds / total).clamp(0.0, 1.0);
    if (value <= 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: FractionallySizedBox(
        widthFactor: value,
        heightFactor: 1,
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
    );
  }
}

/// Обёртка для страниц поверх вкладок (поиск, «Любимое», плейлисты): у них
/// нет нижней панели, поэтому мини-плеер стоит у нижнего края. Раскладка
/// одна и та же всегда — иначе при появлении клавиатуры страница
/// пересоздавалась бы и теряла фокус в поле.
/// Поднимает плавающие уведомления на [lift] пикселей над нижним краем:
/// без этого они прятались под мини-плеером и навигацией.
Widget liftSnackBars(BuildContext context, double lift, Widget child) {
  final theme = Theme.of(context);
  return Theme(
    data: theme.copyWith(
      // Ширину из темы (420) не берём: она больше экрана телефона, и тогда
      // поля игнорировались — уведомление растягивалось от края до края.
      snackBarTheme: SnackBarThemeData(
        behavior: theme.snackBarTheme.behavior,
        elevation: theme.snackBarTheme.elevation,
        backgroundColor: theme.snackBarTheme.backgroundColor,
        contentTextStyle: theme.snackBarTheme.contentTextStyle,
        actionTextColor: theme.snackBarTheme.actionTextColor,
        shape: theme.snackBarTheme.shape,
        insetPadding: EdgeInsets.fromLTRB(16, 8, 16, lift),
      ),
    ),
    child: child,
  );
}

/// Помечает, что выше по дереву [AppShell] уже рисует нижний мини-плеер:
/// вложенные экраны внутри оболочки не должны добавлять второй [MiniPlayer].
class ShellMiniPlayerScope extends InheritedWidget {
  const ShellMiniPlayerScope({super.key, required super.child});

  static bool hasAncestor(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellMiniPlayerScope>() !=
      null;

  @override
  bool updateShouldNotify(ShellMiniPlayerScope oldWidget) => false;
}

class MiniPlayerHost extends ConsumerWidget {
  const MiniPlayerHost({super.key, required this.child});

  final Widget child;

  /// Капсула 64 + вертикальные поля 6/4 и запас.
  static const double _pillHeight = 82;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ShellMiniPlayerScope.hasAncestor(context)) return child;
    final enabled = ref.watch(prefsProvider.select((p) => p.showMiniPlayer));
    final hasTrack = ref.watch(
      playerSnapshotProviderValue.select((s) => s.current != null),
    );
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final visible = enabled && hasTrack && !keyboard;
    final media = MediaQuery.of(context);
    // Пилюля плавает поверх страницы, как во вкладках: список уходит под
    // неё, а не обрывается сплошной полосой. Её высоту страница получает
    // нижним отступом — SliverBottomInset добавляет хвост под последний ряд.
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.hasBoundedWidth ? constraints.maxWidth : 0,
              minHeight: constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : 0,
            ),
            child: MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(
                  bottom: media.padding.bottom + (visible ? _pillHeight : 0),
                ),
              ),
              // Уведомления страницы встают над пилюлей, а не под ней.
              child: liftSnackBars(
                context,
                media.padding.bottom + (visible ? _pillHeight : 0),
                child,
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 4),
              child: MiniPlayer(hidden: !visible),
            ),
          ),
        ],
      ),
    );
  }
}
