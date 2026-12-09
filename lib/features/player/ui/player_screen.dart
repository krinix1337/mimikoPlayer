import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app_providers.dart';
import '../../catalog/track_share.dart';
import '../../catalog/ui/track_menu.dart';
import '../../../core/db/daos/library_dao.dart';
import '../../../core/sources/source_id.dart';
import '../../../core/sources/stream_target.dart';
import '../../../core/prefs/prefs.dart';
import '../../../features/downloads/download_service.dart';
import '../../../features/home/wave_mode_label.dart';
import '../../../features/karaoke/ui/karaoke_screen.dart'
    show KaraokeLyricsView, showKaraokeStyleSheet;
import '../../../features/library/library_actions.dart';
import '../../../l10n/app_localizations.dart';
import '../../../router/routes.dart';
import '../../../theme/app_motion.dart';
import '../../../wave_providers.dart';
import '../../../widgets/expandable_bottom_sheet.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_loader.dart';
import '../../../widgets/feedback_icon.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/track_badges.dart';
import '../../../widgets/track_cover.dart';
import '../../../widgets/wavy_slider.dart';
import '../../../widgets/track_tile.dart';
import '../../../widgets/source_label.dart';
import '../player_snapshot.dart';
import 'mini_player.dart' show liftSnackBars;

/// Полный экран плеера: вне нижней навигации, с кнопкой «назад».
///
/// Позиция трека приходит ~5 раз в секунду, поэтому она изолирована в
/// [_Progress] — иначе на каждом тике пересобиралось всё дерево вместе с
/// обложкой, и на бюджетном железе это заметная просадка кадров.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with TickerProviderStateMixin {
  double _swipeDirection = 1;

  /// Смещение обложки под пальцем: соседний трек въезжает вместе с ним.
  double _drag = 0;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 210),
  );
  double _settleFrom = 0;
  double _settleTo = 0;
  bool _settling = false;
  final ValueNotifier<bool> showLyrics = ValueNotifier<bool>(false);

  void toggleLyrics() {
    showLyrics.value = !showLyrics.value;
  }

  Future<void> openFullscreenLyrics(String trackId) async {
    final motion = Motion.of(context);
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: motion.micro(280),
        reverseTransitionDuration: motion.micro(240),
        pageBuilder: (context, _, _) =>
            _FullscreenLyricsScreen(trackId: trackId),
        transitionsBuilder: (context, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  /// Свайп сразу отправляет команду плееру и держит целевой индекс до его
  /// подтверждения: быстрые свайпы цепляются друг за друга и не отскакивают.
  int _switchEpoch = 0;
  int? _optimisticIndex;
  int? _freezeIndex;
  int? _pendingTarget;
  int _currentBaseIndex = -1;
  int _swipeToken = 0;
  Timer? _optimisticResetTimer;
  bool _dragging = false;
  String? _lastTrackId;
  int _lastIndex = -1;
  final Set<String> _prefetchedCovers = <String>{};
  double _latestArtSize = 300;

  /// Насколько плеер утащен вниз пальцем: свайп вниз сворачивает его, не
  /// заставляя тянуться к стрелке в верхнем углу.
  double _dismiss = 0;
  late final AnimationController _dismissAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _dismissFrom = 0;
  double _dismissTo = 0;
  bool _closing = false;

  Future<void> _animateDismissTo(double target) {
    _dismissFrom = _dismiss;
    _dismissTo = target;
    return _dismissAnim.forward(from: 0);
  }

  void _onDismissEnd(DragEndDetails details, double height) {
    if (_closing) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dismiss > height * 0.22 || velocity > 900) {
      _closing = true;
      // Доезжаем до низа и только потом закрываем маршрут: иначе обратный
      // переход стартовал бы с исходной позиции и страница прыгала вверх.
      unawaited(
        _animateDismissTo(height).then((_) {
          if (mounted) Navigator.of(context).maybePop();
        }),
      );
    } else {
      unawaited(_animateDismissTo(0));
    }
  }

  @override
  void initState() {
    super.initState();
    _dismissAnim.addListener(() {
      final value = Curves.easeOutCubic.transform(_dismissAnim.value);
      if (mounted) {
        setState(
          () => _dismiss = _dismissFrom + (_dismissTo - _dismissFrom) * value,
        );
      }
    });
    _settle.addListener(() {
      final value = Curves.easeOutCubic.transform(_settle.value);
      if (mounted) {
        setState(() => _drag = _settleFrom + (_settleTo - _settleFrom) * value);
      }
    });
  }

  @override
  void dispose() {
    _optimisticResetTimer?.cancel();
    showLyrics.dispose();
    _dismissAnim.dispose();
    _settle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.current, s.isRadio)),
    );
    final current = snapshot.$1;
    // Соседи по очереди: их обложки показываются во время свайпа и заранее
    // прогреваются в ImageCache на +4 вперёд и -2 назад.
    final place = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.queue, s.index)),
    );
    final queue = place.$1;
    final snapshotIndex = place.$2;
    if (_optimisticIndex != null &&
        (_optimisticIndex == snapshotIndex ||
            _optimisticIndex! < 0 ||
            _optimisticIndex! >= queue.length)) {
      _optimisticIndex = null;
    }
    final activeIndex =
        _freezeIndex ?? _optimisticIndex ?? snapshotIndex;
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
    for (final offset in const [-2, -1, 1, 2, 3, 4]) {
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
          final key = '${_latestArtSize.round()}|$url';
          if (!_prefetchedCovers.add(key)) continue;
          if (_prefetchedCovers.length > 64) {
            _prefetchedCovers.remove(_prefetchedCovers.first);
          }
          unawaited(
            TrackCover.prefetch(context, url: url, size: _latestArtSize),
          );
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
        _settling = false;
        _drag = 0;
        _switchEpoch++;
      }
    }
    if (!_settling &&
        _optimisticIndex == null &&
        snapshotIndex != _lastIndex) {
      _swipeDirection = snapshotIndex > _lastIndex ? 1 : -1;
      _lastIndex = snapshotIndex;
    }

    final height = MediaQuery.sizeOf(context).height;
    final pulled = (_dismiss / height).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) {
        if (!_closing) _dismissAnim.stop();
      },
      onVerticalDragUpdate: (details) {
        if (_closing) return;
        setState(
          () => _dismiss = (_dismiss + details.delta.dy).clamp(0, height),
        );
      },
      onVerticalDragEnd: (details) => _onDismissEnd(details, height),
      onVerticalDragCancel: () {
        if (!_closing) unawaited(_animateDismissTo(0));
      },
      child: Transform.translate(
        offset: Offset(0, _dismiss),
        child: ClipRRect(
          // Пока тянем, у страницы появляются скруглённые углы — видно, что
          // это лист, который уезжает вниз.
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(32 * (pulled * 4).clamp(0, 1)),
          ),
          child: _scaffold(
            context,
            displayed,
            snapshot,
            queue,
            activeIndex,
            nextTrack,
            prevTrack,
          ),
        ),
      ),
    );
  }

  Widget _scaffold(
    BuildContext context,
    NowPlaying? current,
    (NowPlaying?, bool) snapshot,
    List<String> queue,
    int activeIndex,
    NowPlaying? nextTrack,
    NowPlaying? prevTrack,
  ) {
    _currentBaseIndex = activeIndex;
    return liftSnackBars(
      context,
      MediaQuery.paddingOf(context).bottom + 104,
      Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Theme.of(context).colorScheme.surface),
          BlurredCover(url: current?.coverUrl, opacity: 0.35),
          SafeArea(
            child: current == null
                ? const _EmptyPlayer()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TopBar(
                        isRadio: snapshot.$2,
                        trackId: current.localTrackId,
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            final artSize = _artworkSize(
                              context,
                              box.maxHeight,
                            );
                            _latestArtSize = artSize;
                            final offset = _drag.clamp(
                              -box.maxWidth,
                              box.maxWidth,
                            );
                            final toward = offset <= 0 ? 1 : -1;
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragStart: (_) {
                                _dragging = true;
                                _settle.stop();
                                if (_settling) {
                                  // Предыдущий свайп ещё доезжал: закрепляем
                                  // его цель и сразу принимаем новый жест.
                                  final committed =
                                      _pendingTarget ?? activeIndex;
                                  _settling = false;
                                  _freezeIndex = null;
                                  _pendingTarget = null;
                                  _optimisticIndex = committed;
                                  _swipeToken++;
                                  setState(() {
                                    _drag = 0;
                                    _currentBaseIndex = committed;
                                    _lastTrackId =
                                        committed >= 0 &&
                                            committed < queue.length
                                        ? queue[committed]
                                        : current.localTrackId;
                                    _lastIndex = committed;
                                    _switchEpoch++;
                                  });
                                }
                              },
                              onHorizontalDragUpdate: (details) {
                                setState(() => _drag += details.delta.dx);
                              },
                              onHorizontalDragCancel: () {
                                _dragging = false;
                                if (!_settling) _animateDragTo(0);
                              },
                              onHorizontalDragEnd: (details) {
                                _dragging = false;
                                unawaited(_onSwipe(details, box.maxWidth, queue));
                              },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // Оба соседа собраны заранее, просто не
                                  // рисуются: их обложки успевают загрузиться
                                  // до свайпа, и трек не въезжает серым
                                  // квадратом.
                                  for (final (track, side) in [
                                    (nextTrack, 1),
                                    (prevTrack, -1),
                                  ])
                                    if (track != null)
                                      Offstage(
                                        key: ValueKey(side),
                                        offstage: offset == 0 || toward != side,
                                        child: Transform.translate(
                                          offset: Offset(
                                            offset + side * box.maxWidth,
                                            0,
                                          ),
                                          child: _Artwork(
                                            current: track,
                                            artSize: artSize,
                                            preview: true,
                                          ),
                                        ),
                                      ),
                                  Transform.translate(
                                    offset: Offset(offset, 0),
                                    child: AnimatedSwitcher(
                                      key: ValueKey(_switchEpoch),
                                      duration: const Duration(
                                        milliseconds: 260,
                                      ),
                                      switchInCurve: Curves.easeOutCubic,
                                      switchOutCurve: Curves.easeInCubic,
                                      transitionBuilder: (child, animation) {
                                        final slide = Tween<Offset>(
                                          begin: Offset(
                                            0.16 * _swipeDirection,
                                            0,
                                          ),
                                          end: Offset.zero,
                                        ).animate(animation);
                                        return FadeTransition(
                                          opacity: animation,
                                          child: SlideTransition(
                                            position: slide,
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: _Artwork(
                                        key: ValueKey(current.localTrackId),
                                        current: current,
                                        artSize: artSize,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const _IssueStrip(),
                      const _Progress(),
                      _Controls(playing: _playing()),
                      const SizedBox(height: 14),
                    ],
                  ),
          ),
        ],
      ),
    ),
    );
  }

  bool _playing() =>
      ref.watch(playerSnapshotProviderValue.select((s) => s.playing));

  Future<void> _onSwipe(
    DragEndDetails details,
    double width,
    List<String> queue,
  ) async {
    final baseIndex = _currentBaseIndex;
    final velocity = details.primaryVelocity ?? 0;
    final dragged = _drag;
    final forward = velocity < 0 || (velocity == 0 && dragged < 0);
    if (velocity.abs() < 150 && dragged.abs() < 72) {
      if (dragged != 0) _animateDragTo(0);
      return;
    }

    _swipeDirection = forward ? 1 : -1;
    final controller = ref.read(playbackControllerProvider);
    final neighborIndex = baseIndex + (forward ? 1 : -1);
    final hasNeighbor = neighborIndex >= 0 && neighborIndex < queue.length;
    if (!hasNeighbor) {
      _animateDragTo(0);
      if (forward) {
        unawaited(controller.skipNext());
      } else {
        unawaited(controller.skipPrevious());
      }
      return;
    }

    // Держим уезжающую карточку на месте до конца скольжения, а команду
    // skipToIndex отдаём сразу, чтобы быстрые свайпы не откатывались.
    final neighborId = queue[neighborIndex];
    final token = ++_swipeToken;
    _freezeIndex = baseIndex;
    _pendingTarget = neighborIndex;
    _optimisticIndex = neighborIndex;
    _settling = true;
    unawaited(controller.skipToIndex(neighborIndex));
    _optimisticResetTimer?.cancel();
    _optimisticResetTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted || token != _swipeToken || _optimisticIndex == null) return;
      setState(() => _optimisticIndex = null);
    });
    await _animateDragTo(forward ? -width : width);
    if (!mounted || token != _swipeToken) return;
    setState(() {
      _settling = false;
      _freezeIndex = null;
      _pendingTarget = null;
      _drag = 0;
      _lastTrackId = neighborId;
      _lastIndex = neighborIndex;
      _switchEpoch++;
    });
  }

  Future<void> _animateDragTo(double target) {
    _settleFrom = _drag;
    _settleTo = target;
    return _settle.forward(from: 0).whenComplete(() {});
  }
}

/// Радиус обложки в плеере: одна формула на текущий трек и на превью соседа.
double _artworkRadius(BuildContext context, double artSize) {
  final motion = Motion.of(context);
  return switch (motion.prefs.artworkShape) {
    ArtworkShape.rounded => motion.prefs.corner.radius,
    ArtworkShape.soft => 10,
    ArtworkShape.circle => artSize / 2,
  };
}

/// Размер обложки в плеере: крупнее на широких экранах, без переполнения
/// на узких `360×640`.
double _artworkSize(BuildContext context, double availableHeight) {
  final byWidth = (MediaQuery.sizeOf(context).width - 44).clamp(160.0, 380.0);
  // Под обложкой — заголовок, артист, компактный бейдж источника и отступы:
  // резерв растёт пропорционально системному масштабу шрифта.
  final reserved = (64 + MediaQuery.textScalerOf(context).scale(132))
      .ceilToDouble();
  final byHeight = (availableHeight - reserved).clamp(80.0, 380.0);
  return (byWidth < byHeight ? byWidth : byHeight).toDouble();
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.isRadio, required this.trackId});

  final bool isRadio;
  final String trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final played = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.sourceTitle, s.isRadio)),
    );
    final waveMode =
        played.$2 && ref.watch(stationProvider) == WaveStationIds.myVibe
        ? waveModeLabel(
            ref.watch(waveSettingsProvider).value,
            l,
            soundCloud: ref.watch(
              prefsProvider.select((p) => p.waveSoundCloud),
            ),
          )
        : null;
    final label = played.$2
        ? (waveMode ?? (played.$1.isNotEmpty ? played.$1 : l.playerRadio))
        : (played.$1.isNotEmpty ? played.$1 : l.playerTitle);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: l.playerBack,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _PlayerLyricsToggleButton(trackId: trackId),
          IconButton(
            tooltip: l.menuAddToPlaylist,
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: () => showAddToPlaylist(context, ref, trackId),
          ),
          IconButton(
            tooltip: l.playerQueue,
            icon: const Icon(Icons.queue_music_rounded),
            onPressed: () => showQueueSheet(context),
          ),
          IconButton(
            tooltip: l.playerSleep,
            // Включённый таймер видно по цвету значка.
            color:
                ref.watch(
                  playerSnapshotProviderValue.select((s) => s.sleepAt != null),
                )
                ? theme.colorScheme.primary
                : null,
            icon: const Icon(Icons.bedtime_rounded),
            onPressed: () => showSleepSheet(context, ref),
          ),
        ],
      ),
    );
  }
}

class _Artwork extends ConsumerWidget {
  const _Artwork({
    super.key,
    required this.current,
    required this.artSize,
    this.preview = false,
  });

  final NowPlaying current;
  final double artSize;

  /// Карточка соседнего трека, въезжающая следом за пальцем: та же
  /// раскладка — обложка, название, исполнитель, — чтобы после свайпа трек
  /// не стоял голой картинкой и ничего не прыгало, когда он станет текущим.
  /// Источник и скачивание относятся к играющему треку — у превью на их
  /// месте пустое место той же высоты.
  final bool preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final state = preview
        ? null
        : context.findAncestorStateOfType<_PlayerScreenState>();
    final artRadius = _artworkRadius(context, artSize);
    final cover = TrackCover(
      url: current.coverUrl,
      size: artSize,
      radius: artRadius,
    );
    final showFlags = preview
        ? current.explicitFlag
        : ref.watch(
            playerSnapshotProviderValue.select(
              (s) => current.explicitFlag || current.isAi || s.uncensored,
            ),
          );

    Widget artworkSlot() {
      if (preview || state == null) {
        return preview
            ? cover
            : Hero(tag: coverHeroTag(current.localTrackId), child: cover);
      }
      final motion = Motion.of(context);
      return ValueListenableBuilder<bool>(
        valueListenable: state.showLyrics,
        builder: (context, lyricsOpen, _) => SizedBox(
          height: artSize,
          width: double.infinity,
          child: AnimatedSwitcher(
            duration: motion.micro(260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
                child: child,
              ),
            ),
            child: lyricsOpen
                ? _InlineLyricsBox(
                    key: const ValueKey('inline_lyrics_box'),
                    trackId: current.localTrackId,
                    height: artSize,
                    radius: artRadius,
                    onOpenFullscreen: () =>
                        state.openFullscreenLyrics(current.localTrackId),
                  )
                : Center(
                    key: ValueKey('cover_${current.localTrackId}'),
                    child: Hero(
                      tag: coverHeroTag(current.localTrackId),
                      child: cover,
                    ),
                  ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Column(
        children: [
          const Spacer(flex: 2),
          artworkSlot(),
          const Spacer(flex: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Тап по названию ведёт в альбом, по исполнителю — к артисту.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: preview ? null : () => _openAlbum(context, ref),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          current.title,
                          textAlign: TextAlign.start,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: preview
                          ? null
                          : () => openArtistFromTrack(
                              context,
                              ref,
                              current.localTrackId,
                              closePlayer: true,
                            ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          current.artist,
                          textAlign: TextAlign.start,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: l.collectionShare,
                visualDensity: VisualDensity.compact,
                iconSize: 22,
                color: muted,
                icon: const Icon(Icons.share_rounded),
                onPressed: preview
                    ? null
                    : () => shareTrackById(ref, current.localTrackId),
              ),
              IconButton(
                tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                visualDensity: VisualDensity.compact,
                iconSize: 22,
                color: muted,
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: preview
                    ? null
                    : () => showTrackMenu(
                        context,
                        ref,
                        current.localTrackId,
                        closePlayer: true,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _SourceBadge(trackId: current.localTrackId, live: !preview),
                if (showFlags)
                  if (preview)
                    const TrackBadges(explicit: true)
                  else
                    const _TrackFlags(),
              ],
            ),
          ),
          SizedBox(height: artSize < 220 ? 6 : 12),
        ],
      ),
    );
  }
}

/// Плеер лежит поверх вкладок, а альбом — внутри них: сначала закрываем
/// плеер, иначе альбом открылся бы под ним.
Future<void> _openAlbum(BuildContext context, WidgetRef ref) async {
  final router = GoRouter.of(context);
  final localTrackId = ref
      .read(playerSnapshotProviderValue)
      .current
      ?.localTrackId;
  if (localTrackId == null) return;
  final albumId = await ref
      .read(appServicesProvider)
      .db
      .tracksDao
      .albumRemoteIdOf(localTrackId);
  if (albumId == null || albumId.isEmpty || !context.mounted) return;
  pushShellRoute(router, Routes.albumFor(albumId), closePlayer: true);
}

/// Полоса прогресса и время — единственное, что перерисовывается на тик.
class _Progress extends ConsumerStatefulWidget {
  const _Progress();

  @override
  ConsumerState<_Progress> createState() => _ProgressState();
}

class _ProgressState extends ConsumerState<_Progress> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.position, s.duration)),
    );
    final playing = ref.watch(
      playerSnapshotProviderValue.select((s) => s.playing),
    );
    final total = state.$2.inMilliseconds;
    final value =
        _drag ??
        (total == 0 ? 0.0 : (state.$1.inMilliseconds / total).clamp(0.0, 1.0));

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
      child: Column(
        children: [
          WavySlider(
            value: value.clamp(0.0, 1.0),
            playing: playing,
            onChanged: total == 0 ? null : (v) => setState(() => _drag = v),
            onChangeCancel: () {
              if (mounted) setState(() => _drag = null);
            },
            onChangeEnd: total == 0
                ? null
                : (v) {
                    ref
                        .read(playbackControllerProvider)
                        .seek(Duration(milliseconds: (v * total).round()));
                    if (mounted) setState(() => _drag = null);
                  },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _drag == null
                      ? _format(state.$1)
                      : _format(
                          Duration(milliseconds: (_drag! * total).round()),
                        ),
                ),
                Text(total == 0 ? '—' : _format(state.$2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IssueStrip extends ConsumerWidget {
  const _IssueStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final issue = ref.watch(playerSnapshotProviderValue.select((s) => s.issue));
    if (issue == null) return const SizedBox.shrink();
    return _IssueBanner(issue: issue);
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.playing});

  final bool playing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final controller = ref.read(playbackControllerProvider);
    final shuffle = ref.watch(
      playerSnapshotProviderValue.select((s) => s.shuffle),
    );
    final repeat = ref.watch(
      playerSnapshotProviderValue.select((s) => s.repeat),
    );
    final feedback = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.liked, s.disliked, s.current?.localTrackId),
      ),
    );
    final liked = feedback.$1;
    final disliked = feedback.$2;
    final currentId = feedback.$3;
    ref.listen(
      playerSnapshotProviderValue.select((s) => (s.liked, s.disliked)),
      (previous, next) {
        if (previous != next) ref.invalidate(collectionProvider);
      },
    );
    final busy = ref.watch(
      playerSnapshotProviderValue.select((s) => s.buffering && !s.playing),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Суммарная ширина 7 кнопок (4×42 + 2×54 + 92) = 368 px: на >= 400 dp
          // сохраняем точный размер M3 Expressive, а на узких 360 dp — мягко масштабируем.
          final scale = constraints.maxWidth >= 368
              ? 1.0
              : (constraints.maxWidth / 372).clamp(0.75, 1.0);
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            // По три кнопки с каждой стороны: иначе play съезжал с центра.
            children: [
              _ControlButton(
                scale: scale,
                active: disliked,
                feedbackKind: FeedbackAnimKind.dislike,
                itemKey: currentId,
                icon: disliked
                    ? Icons.thumb_down_alt_rounded
                    : Icons.thumb_down_alt_outlined,
                tooltip: disliked ? l.feedbackUndislike : l.feedbackDislike,
                onPressed: () =>
                    _toggleFeedback(context, ref, disliked ? 0 : -1),
              ),
              _ControlButton(
                scale: scale,
                active: shuffle == PlaybackShuffle.shuffled,
                icon: shuffle == PlaybackShuffle.shuffled
                    ? Icons.shuffle_rounded
                    : Icons.shuffle_outlined,
                tooltip: l.collectionShuffleAll,
                onPressed: () => controller.setShuffle(
                  shuffle == PlaybackShuffle.shuffled
                      ? PlaybackShuffle.ordered
                      : PlaybackShuffle.shuffled,
                ),
              ),
              _ControlButton(
                scale: scale,
                icon: Icons.skip_previous_rounded,
                size: 30,
                tonal: true,
                tooltip: l.commonPrevious,
                onPressed: controller.skipPrevious,
              ),
              _PlayToggle(
                scale: scale,
                playing: playing,
                busy: busy,
                onToggle: controller.togglePlay,
              ),
              _ControlButton(
                scale: scale,
                icon: Icons.skip_next_rounded,
                size: 30,
                tonal: true,
                tooltip: l.commonNext,
                onPressed: controller.skipNext,
              ),
              _ControlButton(
                scale: scale,
                active: repeat != PlaybackRepeat.none,
                icon: _repeatIcon(repeat),
                tooltip: l.playerRepeat,
                onPressed: () => controller.setRepeat(_nextRepeat(repeat)),
              ),
              _ControlButton(
                scale: scale,
                active: liked,
                feedbackKind: FeedbackAnimKind.like,
                itemKey: currentId,
                icon: liked
                    ? Icons.favorite_rounded
                    : Icons.favorite_outline_rounded,
                tooltip: liked ? l.commonUnlike : l.commonLike,
                onPressed: () => _toggleFeedback(context, ref, liked ? 0 : 1),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _toggleFeedback(
    BuildContext context,
    WidgetRef ref,
    int next,
  ) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final current = ref.read(playbackControllerProvider).snapshot.current;
    if (current == null) return;
    final services = ref.read(appServicesProvider);
    final actions = LibraryActions(services);
    final downloader = ref.read(downloadControllerProvider.notifier);
    final controller = ref.read(playbackControllerProvider);
    final previous = await actions.setFeedbackLocal(current.localTrackId, next);
    if (next == 1) {
      unawaited(downloader.trackLiked(current.localTrackId));
    }
    if (next == -1) {
      // Дизлайк убирает трек из очереди и сразу переходит к следующему,
      // не дожидаясь ответа Яндекса и буфера следующего трека (BUG-27).
      unawaited(controller.dropCurrent());
    } else {
      await controller.refreshLikedState();
    }
    if (!ref.context.mounted) return;
    ref.invalidate(collectionProvider);
    final message = switch (next) {
      1 => l.waveLikeAdded,
      -1 => l.feedbackDislikeAdded,
      _ => l.feedbackCleared,
    };
    final localOnlySuffix = l.feedbackLocalOnly;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1600),
        ),
      );
    unawaited(
      actions
          .syncFeedbackRemote(current.localTrackId, next, previous: previous)
          .then((synced) {
            if (!synced && services.yandex != null && context.mounted) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(content: Text('$message · $localOnlySuffix')),
                );
            }
          }),
    );
  }
}

class _ControlButton extends StatefulWidget {
  const _ControlButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 26,
    this.active = false,
    this.tonal = false,
    this.scale = 1.0,
    this.feedbackKind,
    this.itemKey,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool active;

  /// Тональный контейнер (назад/вперёд) — как кнопки по бокам от play в
  /// M3 Expressive.
  final bool tonal;
  final double scale;
  final FeedbackAnimKind? feedbackKind;
  final Object? itemKey;

  @override
  State<_ControlButton> createState() => _ControlButtonState();
}

class _ControlButtonState extends State<_ControlButton> {
  int _pulseToken = 0;

  void _handleTap() {
    if (widget.feedbackKind == FeedbackAnimKind.dislike) {
      setState(() => _pulseToken++);
    }
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final motion = Motion.of(context);
    // Включённый переключатель (повтор, перемешивание, лайк) получает
    // подложку-пилюлю, а не только цвет иконки.
    final filled = widget.tonal || widget.active;
    final button = PressableScale(
      minScale: 0.85,
      onTap: widget.onPressed == null ? null : _handleTap,
      child: AnimatedContainer(
        duration: motion.micro(220),
        curve: Curves.easeOutCubic,
        width: (widget.tonal ? 54 : 42) * widget.scale,
        height: (widget.tonal ? 54 : 42) * widget.scale,
        decoration: BoxDecoration(
          color: !filled
              ? Colors.transparent
              : widget.active
              ? scheme.primary.withValues(alpha: 0.22)
              : scheme.onSurface.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(
            (widget.tonal ? 18 : 21) * widget.scale,
          ),
        ),
        child: Center(
          child: widget.feedbackKind != null
              ? FeedbackIcon(
                  icon: widget.icon,
                  kind: widget.feedbackKind!,
                  active: widget.active,
                  itemKey: widget.itemKey,
                  pulseToken: _pulseToken,
                  size: widget.size * widget.scale,
                )
              : Icon(
                  widget.icon,
                  size: widget.size * widget.scale,
                  color: widget.active ? scheme.primary : scheme.onSurface,
                ),
        ),
      ),
    );
    if (widget.tooltip == null) return button;
    return Tooltip(message: widget.tooltip!, child: button);
  }
}

class _PlayToggle extends StatelessWidget {
  const _PlayToggle({
    required this.playing,
    required this.busy,
    required this.onToggle,
    this.scale = 1.0,
  });

  final bool playing;
  final bool busy;
  final VoidCallback onToggle;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final motion = Motion.of(context);
    // M3 Expressive: на паузе кнопка — широкий скруглённый квадрат, во время
    // игры сжимается в круг. Форма перетекает пружиной.
    return PressableScale(
      minScale: 0.9,
      onTap: busy ? null : onToggle,
      child: AnimatedContainer(
        duration: motion.morph,
        curve: Curves.easeOutBack,
        width: (playing ? 78 : 92) * scale,
        height: 78 * scale,
        decoration: BoxDecoration(
          color: scheme.primary,
          borderRadius: BorderRadius.circular((playing ? 39 : 26) * scale),
          boxShadow: [
            BoxShadow(
              color: scheme.primary.withValues(alpha: 0.3),
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: AnimatedSwitcher(
          duration: motion.micro(200),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: busy
              ? SizedBox(
                  key: const ValueKey('busy'),
                  width: 40 * scale,
                  height: 40 * scale,
                  child: ExpressiveLoader(color: scheme.onPrimary),
                )
              : Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  key: ValueKey(playing),
                  size: 40 * scale,
                  color: scheme.onPrimary,
                ),
        ),
      ),
    );
  }
}

class _TrackFlags extends ConsumerWidget {
  const _TrackFlags();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      playerSnapshotProviderValue.select((s) => s.current),
    );
    final uncensored = ref.watch(
      playerSnapshotProviderValue.select((s) => s.uncensored),
    );
    // Метки меняются при каждом переходе (`uncensored` сбрасывается, пока
    // трек грузится): плавное перетекание вместо мигания плашки.
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        child: current == null
            ? const SizedBox.shrink()
            : TrackBadges(
                key: ValueKey(
                  '${current.explicitFlag}${current.isAi}$uncensored',
                ),
                explicit: current.explicitFlag,
                ai: current.isAi,
                uncensored: uncensored,
              ),
      ),
    );
  }
}

/// Откуда и в каком качестве играет трек: иконка источника, название
/// сервиса и качество отдельными строками — вместо голого «yandex · lossless».
class _SourceBadge extends ConsumerWidget {
  const _SourceBadge({required this.trackId, this.live = true});

  final String trackId;

  /// false — соседний трек при свайпе: он не играет, источник берём из базы.
  final bool live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final snapshot = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.usedSource, s.quality, s.resolving),
      ),
    );
    final origin = ref.watch(trackOriginProvider(trackId)).value;
    // Пока звук грузится (или трек восстановлен после перезапуска и ещё не
    // играл), в снимке плеера источника нет или он от прошлого трека.
    // Тогда показываем, откуда трек взят, — плашка видна всегда.
    final known = live && !snapshot.$3 && snapshot.$1 != null;
    final state = (
      known ? snapshot.$1 : origin,
      known ? snapshot.$2 : null,
      live && snapshot.$3,
    );
    final source = state.$1;
    if (source == null && !state.$3) return const SizedBox.shrink();
    final (icon, name) = switch (source) {
      SourceId.yandex => (Icons.music_note_rounded, l.sourceYandex),
      SourceId.soundcloud => (Icons.cloud_rounded, l.waveModeSoundCloud),
      SourceId.local => (Icons.offline_pin_rounded, l.collectionDownloaded),
      _ => (Icons.help_outline_rounded, l.issueUnknown),
    };
    // Настоящее качество знает только Яндекс. Скачанному файлу и SoundCloud
    // резолвер пишет запрошенное, поэтому для них качество не показываем.
    final quality = source != SourceId.yandex
        ? null
        : switch (state.$2) {
            Quality.lossless => l.qualityLossless,
            Quality.high => l.qualityHigh,
            Quality.normal => l.qualityNormal,
            Quality.low => l.qualityLow,
            _ => null,
          };
    final lossless = state.$2 == Quality.lossless;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: Container(
        key: ValueKey('${state.$3}|$source|${state.$2}'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.$3)
              SizedBox(
                width: 13,
                height: 13,
                child: ExpressiveLoader(color: scheme.primary),
              )
            else
              Icon(icon, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: source == null ? l.commonLoading : name,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                      ),
                    ),
                    if (!state.$3 && quality != null) ...[
                      TextSpan(
                        text: ' · ',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      TextSpan(
                        text: quality,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: lossless
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                          fontWeight: lossless ? FontWeight.w700 : null,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPlayer extends ConsumerWidget {
  const _EmptyPlayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l.playerQueueEmpty,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text(l.playerBack),
          ),
        ],
      ),
    );
  }
}

class _IssueBanner extends StatelessWidget {
  const _IssueBanner({required this.issue});

  final PlayerIssue issue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(
          Motion.of(context).prefs.corner.radius * 0.5,
        ),
      ),
      child: Text(
        describeIssue(issue),
        style: TextStyle(color: scheme.onErrorContainer),
      ),
    );
  }
}

Future<void> showQueueSheet(BuildContext context) => showExpandableBottomSheet<void>(
  context: context,
  headerBuilder: (context) => const _QueueHeader(),
  bodyBuilder: (context, scroll) => _QueueSheetBody(scroll: scroll),
);

class _QueueSheetBody extends ConsumerStatefulWidget {
  const _QueueSheetBody({required this.scroll});

  final ScrollController scroll;

  @override
  ConsumerState<_QueueSheetBody> createState() => _QueueSheetBodyState();
}

class _QueueSheetBodyState extends ConsumerState<_QueueSheetBody> {
  /// Строка текущего трека: к ней лист прокручивается при открытии.
  final GlobalKey _currentRow = GlobalKey();
  bool _scrolledToCurrent = false;
  bool _loadingMore = false;
  DateTime? _lastLoadMoreAt;
  List<CollectionRow>? _cachedRows;

  /// В длинной очереди текущий трек мог стоять пятисотым, а лист всегда
  /// открывался на первом. Сначала прыгаем примерно (строки строятся лениво),
  /// потом доводим точно по ключу строки.
  void _revealCurrent(int current) {
    if (_scrolledToCurrent || current <= 0) return;
    _scrolledToCurrent = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.scroll.hasClients) return;
      final position = widget.scroll.position;
      widget.scroll.jumpTo(
        (current * 58.0).clamp(0.0, position.maxScrollExtent).toDouble(),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _currentRow.currentContext;
        if (!mounted || row == null) return;
        Scrollable.ensureVisible(row, alignment: 0.3);
      });
    });
  }

  void _triggerLoadMore() {
    if (_loadingMore) return;
    final last = _lastLoadMoreAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(milliseconds: 1200)) {
      return;
    }
    _lastLoadMoreAt = DateTime.now();
    setState(() => _loadingMore = true);
    unawaited(
      ref.read(playbackControllerProvider).loadMoreRadio().whenComplete(() {
        if (mounted) setState(() => _loadingMore = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(
      playerSnapshotProviderValue.select((s) => (s.queue, s.index, s.isRadio)),
    );
    final l = AppLocalizations.of(context);
    final queue = snapshot.$1;
    final current = snapshot.$2;
    final isRadio = snapshot.$3;
    final rows = ref.watch(queueRowsProvider(queue));

    if (rows case AsyncValue(:final value?)) {
      _cachedRows = value;
    }

    if (rows case AsyncValue(:final error?)) {
      return _QueueNote(
        controller: widget.scroll,
        child: Text(l.dbError('$error'), textAlign: TextAlign.center),
      );
    }
    if (rows is AsyncData && queue.isEmpty) {
      return _QueueNote(
        controller: widget.scroll,
        child: Text(l.playerQueueEmpty, textAlign: TextAlign.center),
      );
    }
    final display = rows.value ?? _cachedRows;
    if (display == null) {
      return _QueueNote(
        controller: widget.scroll,
        child: const Center(child: ExpressiveLoader()),
      );
    }

    _revealCurrent(current);
    final showFooterLoader = isRadio && _loadingMore;
    final list = ListView.builder(
      controller: widget.scroll,
      padding: EdgeInsets.only(
        bottom: 8 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      itemCount: display.length + (showFooterLoader ? 1 : 0),
      itemBuilder: (context, position) {
        if (position >= display.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: SizedBox(width: 24, height: 24, child: ExpressiveLoader()),
            ),
          );
        }
        return _QueueRow(
          key: position == current ? _currentRow : null,
          row: display[position],
          position: position,
          current: position == current,
          onTap: () {
            // Позиция, а не id: у повтора в плейлисте одна и та же строка
            // стоит несколько раз, и поиск по id прыгал всегда на первую.
            ref.read(playbackControllerProvider).skipToIndex(position);
            Navigator.of(context).pop();
          },
        );
      },
    );

    if (!isRadio) return list;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        final nearBottom =
            notification.metrics.pixels > 0 &&
            notification.metrics.extentAfter < 280;
        final pulledBottom =
            notification is OverscrollNotification &&
            notification.overscroll > 0;
        if (!_loadingMore && (nearBottom || pulledBottom)) {
          _triggerLoadMore();
        }
        return false;
      },
      child: list,
    );
  }
}

/// Сообщение вместо списка (пусто, ошибка, загрузка). Прокручиваемое, чтобы
/// лист по-прежнему тянулся за палец в любом месте.
class _QueueNote extends StatelessWidget {
  const _QueueNote({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListView(
    controller: controller,
    children: [Padding(padding: const EdgeInsets.all(24), child: child)],
  );
}

class _QueueHeader extends ConsumerWidget {
  const _QueueHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      playerSnapshotProviderValue.select((s) => s.queue.length),
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            AppLocalizations.of(context).playerQueue,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (count > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: expressiveSheetCardColor(scheme),
              borderRadius: BorderRadius.circular(100),
            ),
            child: Text(
              '$count',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.row,
    required this.position,
    required this.current,
    required this.onTap,
  });

  final CollectionRow row;
  final int position;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: current
          ? scheme.primary.withValues(alpha: 0.10)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${position + 1}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: current ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: current ? FontWeight.w700 : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TrackCover(
                url: row.coverPath ?? row.coverUrl,
                size: 44,
                radius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: current ? scheme.primary : scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      row.artist.isEmpty
                          ? sourceLabel(l, row.source)
                          : row.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                row.durationSec > 0
                    ? _format(Duration(seconds: row.durationSec))
                    : '',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Таймер сна живёт в плеере, а не в экране: закрытие страницы его не сбрасывает.
Future<void> showSleepSheet(BuildContext context, WidgetRef ref) =>
    showModalBottomSheet<void>(
      useRootNavigator: true,
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      // Без этого лист обрезался по 9/16 высоты и нижние пункты таймера
      // оставались недоступны на низких экранах.
      isScrollControlled: true,
      builder: (context) {
        final l = AppLocalizations.of(context);
        final controller = ref.read(playbackControllerProvider);
        final sleepAt = ref.read(playerSnapshotProviderValue).sleepAt;
        final left = sleepAt?.difference(DateTime.now());
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
        const options = [15, 30, 45, 60, 90];
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Row(
                    children: [
                      ExpressiveShapeBadge(
                        size: 40,
                        lobes: 9,
                        depth: 0.08,
                        spin: false,
                        backgroundColor: scheme.primaryContainer,
                        child: Icon(
                          Icons.bedtime_rounded,
                          size: 20,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l.playerSleep,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (left != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(outer),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.bedtime_rounded,
                            size: 18,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              left.isNegative
                                  ? l.playerSleepUntilEnd
                                  : l.playerSleepLeft(
                                      (left.inSeconds / 60).ceil(),
                                    ),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Material(
                  color: expressiveSheetCardColor(scheme),
                  borderRadius: BorderRadius.circular(outer),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < options.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 56,
                            endIndent: 16,
                            color: scheme.outlineVariant.withValues(alpha: 0.28),
                          ),
                        ListTile(
                          leading: const Icon(Icons.schedule_rounded),
                          title: Text(l.playerSleepMinutes(options[i])),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                          ),
                          onTap: () {
                            controller.sleepAfter(
                              Duration(minutes: options[i]),
                            );
                            Navigator.of(context).pop();
                          },
                        ),
                      ],
                      Divider(
                        height: 1,
                        indent: 56,
                        endIndent: 16,
                        color: scheme.outlineVariant.withValues(alpha: 0.28),
                      ),
                      ListTile(
                        leading: const Icon(Icons.timer_off_outlined),
                        title: Text(l.playerSleepOff),
                        trailing: sleepAt == null
                            ? Icon(
                                Icons.check_circle_rounded,
                                color: scheme.primary,
                              )
                            : null,
                        onTap: () {
                          controller.sleepAfter(null);
                          Navigator.of(context).pop();
                        },
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Text(
                    l.playerSleepNote,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

IconData _repeatIcon(PlaybackRepeat mode) => switch (mode) {
  PlaybackRepeat.none => Icons.repeat_rounded,
  PlaybackRepeat.all => Icons.repeat_rounded,
  PlaybackRepeat.one => Icons.repeat_one_rounded,
};

PlaybackRepeat _nextRepeat(PlaybackRepeat mode) => switch (mode) {
  PlaybackRepeat.none => PlaybackRepeat.all,
  PlaybackRepeat.all => PlaybackRepeat.one,
  PlaybackRepeat.one => PlaybackRepeat.none,
};

String _format(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = duration.inSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

class _PlayerLyricsToggleButton extends StatelessWidget {
  const _PlayerLyricsToggleButton({required this.trackId});

  final String trackId;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final state = context.findAncestorStateOfType<_PlayerScreenState>();
    if (state == null) {
      return IconButton(
        tooltip: l.playerLyrics,
        icon: const Icon(Icons.lyrics_rounded),
        onPressed: () => context.push(Routes.karaokeFor(trackId)),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: state.showLyrics,
      builder: (context, open, _) {
        if (open) {
          return IconButton.filledTonal(
            tooltip: l.playerLyrics,
            icon: const Icon(Icons.lyrics_rounded),
            onPressed: state.toggleLyrics,
          );
        }
        return IconButton(
          tooltip: l.playerLyrics,
          icon: const Icon(Icons.lyrics_rounded),
          onPressed: state.toggleLyrics,
        );
      },
    );
  }
}

class _InlineLyricsBox extends StatelessWidget {
  const _InlineLyricsBox({
    super.key,
    required this.trackId,
    required this.height,
    required this.radius,
    required this.onOpenFullscreen,
  });

  final String trackId;
  final double height;
  final double radius;
  final VoidCallback onOpenFullscreen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.62),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.36),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          KaraokeLyricsView(
            trackId: trackId,
            compact: true,
            padding: const EdgeInsets.fromLTRB(16, 48, 16, 22),
          ),
          Positioned(
            top: 10,
            right: 10,
            child: IconButton.filledTonal(
              onPressed: onOpenFullscreen,
              style: IconButton.styleFrom(
                backgroundColor: scheme.surfaceContainerHighest.withValues(
                  alpha: 0.84,
                ),
                foregroundColor: scheme.onSurface,
                minimumSize: const Size(36, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.open_in_full_rounded, size: 18),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullscreenLyricsScreen extends ConsumerWidget {
  const _FullscreenLyricsScreen({required this.trackId});

  final String trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final blurBackground = ref.watch(
      prefsProvider.select((p) => p.lyricsBlurBackground),
    );
    final current = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (s.current?.localTrackId, s.current?.coverUrl),
      ),
    );
    final activeTrackId = current.$1 ?? trackId;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Theme.of(context).colorScheme.surface),
          if (blurBackground && current.$2 != null)
            BlurredCover(url: current.$2, opacity: 0.35),
          SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                KaraokeLyricsView(
                  trackId: activeTrackId,
                  padding: const EdgeInsets.fromLTRB(24, 68, 24, 100),
                ),
                Positioned(
                  top: 8,
                  right: 12,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.filledTonal(
                        tooltip: l.settingsSectionKaraoke,
                        onPressed: () => showKaraokeStyleSheet(context),
                        icon: const Icon(Icons.tune_rounded),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: l.playerBack,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_fullscreen_rounded),
                      ),
                    ],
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
