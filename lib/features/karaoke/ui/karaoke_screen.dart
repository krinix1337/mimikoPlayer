import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/prefs/prefs.dart';
import '../../../features/settings/ui/settings_widgets.dart';
import '../../../l10n/app_localizations.dart';
import '../../../sources/lyrics/lrclib.dart';
import '../../../theme/app_motion.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/track_cover.dart';
import '../lyric_line_layout.dart';
import '../../../widgets/expressive_loader.dart';

/// Караоке в духе Apple Music: активная строка крупная и цветная, остальные
/// приглушены и уходят вверх, маска заполняется по мере строки, список сам
/// подматывается. Тап по строке — перемотка на неё.
class KaraokeScreen extends ConsumerStatefulWidget {
  const KaraokeScreen({super.key, required this.trackId});

  final String trackId;

  @override
  ConsumerState<KaraokeScreen> createState() => _KaraokeScreenState();
}

class _KaraokeScreenState extends ConsumerState<KaraokeScreen> {
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActive = -1;

  /// Трек, чей текст сейчас на экране.
  String? _shownTrack;

  /// Пока пользователь сам крутит список, автоскролл молчит — иначе
  /// прокрутка у него под пальцем прыгает обратно.
  bool _userScrolling = false;

  Timer? _scrollResume;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      // Программный ensureVisible тоже поднимает isScrollingNotifier, поэтому
      // смотрим именно жест пользователя.
      if (_scroll.position.userScrollDirection == ScrollDirection.idle) return;
      _userScrolling = true;
      _scrollResume?.cancel();
      // Через несколько секунд после ручного листания автоскролл включается
      // снова, иначе текст навсегда оставался там, куда его увели.
      _scrollResume = Timer(const Duration(seconds: 4), () {
        if (mounted) _userScrolling = false;
      });
    });
  }

  void _openStyleSheet(BuildContext context) => showKaraokeStyleSheet(context);

  @override
  void dispose() {
    _scrollResume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Текст идёт за тем, что играет: раньше экран оставался на треке, с
    // которого его открыли, и после автоперехода подсвечивал чужие строки
    // по времени нового трека.
    final trackId =
        ref.watch(
          playerSnapshotProviderValue.select((s) => s.current?.localTrackId),
        ) ??
        widget.trackId;
    if (trackId != _shownTrack) {
      final changed = _shownTrack != null;
      _shownTrack = trackId;
      if (changed) {
        _lineKeys.clear();
        _lastActive = -1;
        _userScrolling = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    }
    final lyrics = ref.watch(trackLyricsProvider(trackId));
    final current = ref.watch(
      playerSnapshotProviderValue.select(
        (s) => (
          s.position,
          s.current?.coverUrl,
          s.current?.title,
          s.current?.artist,
        ),
      ),
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final blurBg = ref.watch(
      prefsProvider.select((p) => p.lyricsBlurBackground),
    );
    final headerTitle =
        current.$3 != null && current.$3!.isNotEmpty ? current.$3! : l.playerLyrics;
    final headerArtist = current.$4;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: scheme.surface),
          if (blurBg) ...[
            BlurredCover(url: current.$2, opacity: isDark ? 0.42 : 0.28),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.surface.withValues(alpha: isDark ? 0.56 : 0.74),
                    scheme.surface.withValues(alpha: isDark ? 0.86 : 0.92),
                  ],
                ),
              ),
            ),
          ],
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Row(
                    children: [
                      const ExpressiveBackButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              headerTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (headerArtist != null && headerArtist.isNotEmpty)
                              Text(
                                headerArtist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: l.settingsSectionKaraoke,
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.surfaceContainerHigh
                              .withValues(alpha: 0.75),
                          foregroundColor: scheme.onSurface,
                        ),
                        icon: const Icon(Icons.tune_rounded, size: 20),
                        onPressed: () => _openStyleSheet(context),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: switch (lyrics) {
                    AsyncValue(:final error?) => _Notice(text: '$error'),
                    AsyncValue(:final value?) when value.isEmpty => _Notice(
                      text: l.playerLyricsMissing,
                    ),
                    AsyncValue(:final value?) => _LyricsBody(
                      trackId: trackId,
                      lyrics: value,
                      at: current.$1,
                      scroll: _scroll,
                      keys: _lineKeys,
                      lastActive: _lastActive,
                      onActiveChanged: (index) => _lastActive = index,
                      userScrolling: () => _userScrolling,
                      clearUserScrolling: () => _userScrolling = false,
                      onSeek: value.synced
                          ? (line) {
                              final offsetMs =
                                  ref.read(prefsProvider).lyricsOffsetMs;
                              final raw =
                                  line.start - Duration(milliseconds: offsetMs);
                              ref
                                  .read(playbackControllerProvider)
                                  .seek(raw.isNegative ? Duration.zero : raw);
                            }
                          : null,
                    ),
                    _ => const Center(child: ExpressiveLoader()),
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Открывает панель быстрого стиля и тайминга караоке поверх плеера.
Future<void> showKaraokeStyleSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    useRootNavigator: true,
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _KaraokeQuickSheet(),
  );
}

/// Переиспользуемый синхронный виджет текста караоке: автоскролл, ручное
/// листание с автовозвратом, плавная заливка строки и сдвиг тайминга.
class KaraokeLyricsView extends ConsumerStatefulWidget {
  const KaraokeLyricsView({
    super.key,
    required this.trackId,
    this.padding,
    this.compact = false,
  });

  final String trackId;
  final EdgeInsets? padding;
  final bool compact;

  @override
  ConsumerState<KaraokeLyricsView> createState() => _KaraokeLyricsViewState();
}

class _KaraokeLyricsViewState extends ConsumerState<KaraokeLyricsView> {
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActive = -1;
  String? _shownTrack;
  bool _userScrolling = false;
  Timer? _scrollResume;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.userScrollDirection == ScrollDirection.idle) return;
      _userScrolling = true;
      _scrollResume?.cancel();
      _scrollResume = Timer(const Duration(seconds: 4), () {
        if (mounted) _userScrolling = false;
      });
    });
  }

  @override
  void dispose() {
    _scrollResume?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final trackId =
        ref.watch(
          playerSnapshotProviderValue.select((s) => s.current?.localTrackId),
        ) ??
        widget.trackId;
    if (trackId != _shownTrack) {
      _shownTrack = trackId;
      _lastActive = -1;
      _userScrolling = false;
      _lineKeys.clear();
      if (_scroll.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(0);
        });
      }
    }
    final lyrics = ref.watch(trackLyricsProvider(trackId));
    final position = ref.watch(
      playerSnapshotProviderValue.select((s) => s.position),
    );
    return switch (lyrics) {
      AsyncValue(:final error?) => _Notice(
        text: '$error',
        compact: widget.compact,
      ),
      AsyncValue(:final value?) when value.isEmpty => _Notice(
        text: l.playerLyricsMissing,
        compact: widget.compact,
      ),
      AsyncValue(:final value?) => _LyricsBody(
        trackId: trackId,
        lyrics: value,
        at: position,
        scroll: _scroll,
        keys: _lineKeys,
        lastActive: _lastActive,
        onActiveChanged: (index) => _lastActive = index,
        userScrolling: () => _userScrolling,
        clearUserScrolling: () => _userScrolling = false,
        padding: widget.padding,
        compact: widget.compact,
        onSeek: value.synced
            ? (line) {
                final raw =
                    line.start - Duration(milliseconds: prefs.lyricsOffsetMs);
                ref
                    .read(playbackControllerProvider)
                    .seek(raw.isNegative ? Duration.zero : raw);
              }
            : null,
      ),
      _ => const Center(child: ExpressiveLoader()),
    };
  }
}

/// Тонкая подстройка рассинхрона субтитров: шаг ±0.25 с и быстрый сброс.
class LyricsOffsetRow extends ConsumerWidget {
  const LyricsOffsetRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final offsetMs = ref.watch(prefsProvider.select((p) => p.lyricsOffsetMs));
    final controller = ref.read(prefsProvider.notifier);
    final unit = l.localeName.startsWith('ru') ? 'с' : 's';
    final formatted = offsetMs == 0
        ? '0.00 $unit'
        : '${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(2)} $unit';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Row(
        children: [
          Icon(
            Icons.timer_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.lyricsSyncOffset,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatted,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: offsetMs == 0
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton.filledTonal(
            tooltip: '-0.25 $unit',
            onPressed: offsetMs <= -5000
                ? null
                : () => controller.setLyricsOffsetMs(
                    (offsetMs - 250).clamp(-5000, 5000),
                  ),
            icon: const Icon(Icons.remove_rounded, size: 18),
          ),
          const SizedBox(width: 6),
          ActionChip(
            label: Text(l.lyricsSyncReset),
            onPressed: offsetMs == 0
                ? null
                : () => controller.setLyricsOffsetMs(0),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            tooltip: '+0.25 $unit',
            onPressed: offsetMs >= 5000
                ? null
                : () => controller.setLyricsOffsetMs(
                    (offsetMs + 250).clamp(-5000, 5000),
                  ),
            icon: const Icon(Icons.add_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

class _KaraokeQuickSheet extends ConsumerWidget {
  const _KaraokeQuickSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final prefs = ref.watch(prefsProvider);
    final controller = ref.read(prefsProvider.notifier);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: SettingsInnerSection(
          icon: Icons.lyrics_rounded,
          title: l.settingsSectionKaraoke,
          children: [
            ChoiceRow<LyricsSize>(
              icon: Icons.format_size_rounded,
              label: l.lyricsSize,
              values: LyricsSize.values,
              current: prefs.lyricsSize,
              labelOf: (v) => switch (v) {
                LyricsSize.small => l.lyricsSizeSmall,
                LyricsSize.normal => l.lyricsSizeNormal,
                LyricsSize.large => l.lyricsSizeLarge,
              },
              onPick: controller.setLyricsSize,
            ),
            ChoiceRow<LyricsAlign>(
              icon: Icons.format_align_center_rounded,
              label: l.lyricsAlign,
              values: LyricsAlign.values,
              current: prefs.lyricsAlign,
              columns: 2,
              labelOf: (v) => v == LyricsAlign.start
                  ? l.lyricsAlignStart
                  : l.lyricsAlignCenter,
              onPick: controller.setLyricsAlign,
            ),
            ChoiceRow<LyricsFillStyle>(
              icon: Icons.auto_fix_high_rounded,
              label: l.lyricsFillStyle,
              values: LyricsFillStyle.values,
              current: prefs.lyricsFillStyle,
              labelOf: (v) => switch (v) {
                LyricsFillStyle.sweep => l.lyricsFillSweep,
                LyricsFillStyle.glow => l.lyricsFillGlow,
                LyricsFillStyle.highlight => l.lyricsFillHighlight,
              },
              onPick: controller.setLyricsFillStyle,
            ),
            ChoiceRow<LyricsSpacing>(
              icon: Icons.format_line_spacing_rounded,
              label: l.lyricsSpacing,
              values: LyricsSpacing.values,
              current: prefs.lyricsSpacing,
              labelOf: (v) => switch (v) {
                LyricsSpacing.compact => l.lyricsSpacingCompact,
                LyricsSpacing.normal => l.lyricsSpacingNormal,
                LyricsSpacing.relaxed => l.lyricsSpacingRelaxed,
              },
              onPick: controller.setLyricsSpacing,
            ),
            SwitchRow(
              icon: Icons.opacity_rounded,
              label: l.lyricsDim,
              value: prefs.lyricsDimOthers,
              onChanged: controller.setLyricsDim,
            ),
            SwitchRow(
              icon: Icons.blur_on_rounded,
              label: l.lyricsBlurBg,
              value: prefs.lyricsBlurBackground,
              onChanged: controller.setLyricsBlurBackground,
            ),
            const LyricsOffsetRow(),
          ],
        ),
      ),
    );
  }
}

class _LyricsBody extends StatefulWidget {
  const _LyricsBody({
    this.trackId,
    required this.lyrics,
    required this.at,
    required this.scroll,
    required this.keys,
    required this.lastActive,
    required this.onActiveChanged,
    required this.userScrolling,
    required this.clearUserScrolling,
    required this.onSeek,
    this.padding,
    this.compact = false,
  });

  final String? trackId;
  final Lyrics lyrics;
  final Duration at;
  final ScrollController scroll;
  final Map<int, GlobalKey> keys;
  final int lastActive;
  final ValueChanged<int> onActiveChanged;
  final bool Function() userScrolling;
  final VoidCallback clearUserScrolling;
  final ValueChanged<LyricLine>? onSeek;
  final EdgeInsets? padding;
  final bool compact;

  @override
  State<_LyricsBody> createState() => _LyricsBodyState();
}

class _LyricsBodyState extends State<_LyricsBody> {
  /// Первый переход к текущей строке — без анимации: иначе при открытии
  /// караоке список полсекунды едет от начала текста.
  bool _didInitialScroll = false;

  @override
  void didUpdateWidget(_LyricsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackId != widget.trackId ||
        oldWidget.lyrics != widget.lyrics) {
      _didInitialScroll = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final motion = Motion.of(context);
    final rawAt = widget.at + Duration(milliseconds: motion.prefs.lyricsOffsetMs);
    final syncedAt = rawAt.isNegative ? Duration.zero : rawAt;
    final active = widget.lyrics.lineAt(syncedAt);
    if (active != widget.lastActive) widget.onActiveChanged(active);

    if (active >= 0 &&
        !widget.userScrolling() &&
        widget.lyrics.lines.isNotEmpty) {
      final initial = !_didInitialScroll;
      final reduceMotion = !motion.enabled;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final key = widget.keys.putIfAbsent(active, () => GlobalKey());
        if (key.currentContext != null) {
          _didInitialScroll = true;
          Scrollable.ensureVisible(
            key.currentContext!,
            alignment: widget.compact ? 0.36 : 0.32,
            duration: initial || reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
          );
        } else if (widget.scroll.hasClients) {
          // Активная строка за пределами окна ленивого ListView.builder:
          // подводим скролл к расчётной позиции, чтобы строка материализовалась.
          final pos = widget.scroll.position;
          final ratio = (active / widget.lyrics.lines.length).clamp(0.0, 1.0);
          final target =
              (pos.maxScrollExtent * ratio - pos.viewportDimension * 0.28)
                  .clamp(pos.minScrollExtent, pos.maxScrollExtent);
          widget.scroll.jumpTo(target);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final retryCtx = widget.keys[active]?.currentContext;
            if (retryCtx != null) {
              _didInitialScroll = true;
              Scrollable.ensureVisible(
                retryCtx,
                alignment: widget.compact ? 0.36 : 0.32,
                duration: initial || reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
              );
            }
          });
        }
      });
    }

    final defaultPadding = widget.compact
        ? const EdgeInsets.fromLTRB(16, 40, 16, 48)
        : const EdgeInsets.fromLTRB(24, 40, 24, 120);

    // Края списка растворяют сам текст, а не кладут чёрные полосы поверх фона:
    // у полос была видна граница, и строки под шапкой словно обрезались.
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [
          Colors.transparent,
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: widget.compact
            ? [
                0,
                (10 / bounds.height).clamp(0.0, 0.12),
                (54 / bounds.height).clamp(0.0, 0.28),
                (1 - 44 / bounds.height).clamp(0.72, 1.0),
                1,
              ]
            : [
                0,
                // Первые 20 px полностью прозрачны: срез строки у шапки не виден.
                (20 / bounds.height).clamp(0.0, 0.2),
                (96 / bounds.height).clamp(0.0, 0.5),
                (1 - 104 / bounds.height).clamp(0.5, 1.0),
                1,
              ],
      ).createShader(bounds),
      child: ListView.builder(
        controller: widget.scroll,
        padding: widget.padding ?? defaultPadding,
        itemCount: widget.lyrics.lines.length,
        itemBuilder: (context, index) {
          final line = widget.lyrics.lines[index];
          final isActive = index == active;
          return _LyricLineView(
            // Ключ у каждой строки постоянный: когда он появлялся только у
            // активной, строка пересоздавалась и анимация обрывалась рывком.
            key: widget.keys.putIfAbsent(index, () => GlobalKey()),
            line: line,
            active: isActive && widget.lyrics.synced,
            dimmed: widget.lyrics.synced && !isActive,
            compact: widget.compact,
            progress: isActive && widget.lyrics.synced
                ? line.progressAt(syncedAt)
                : 0,
            onTap: widget.onSeek == null ? null : () => widget.onSeek!(line),
          );
        },
      ),
    );
  }
}

class _LyricLineView extends StatelessWidget {
  const _LyricLineView({
    super.key,
    required this.line,
    required this.active,
    required this.dimmed,
    required this.progress,
    this.compact = false,
    this.onTap,
  });

  final LyricLine line;
  final bool active;
  final bool dimmed;
  final double progress;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final motion = Motion.of(context);
    final prefs = motion.prefs;
    final scheme = Theme.of(context).colorScheme;
    final scale = prefs.lyricsSize.scale * (compact ? 0.76 : 1.0);
    final centered = prefs.lyricsAlign == LyricsAlign.center;
    final fillStyle = prefs.lyricsFillStyle;
    final spacing = prefs.lyricsSpacing;
    final base = Theme.of(context).textTheme.headlineSmall!.copyWith(
      height: spacing.lineHeight,
      letterSpacing: -0.1,
    );
    final dimAlpha = prefs.lyricsDimOthers ? 0.5 : 0.74;
    final inactive = base.copyWith(
      fontSize: 23 * scale,
      fontWeight: FontWeight.w500,
      color: dimmed
          ? scheme.onSurface.withValues(alpha: dimAlpha)
          : scheme.onSurface.withValues(alpha: 0.82),
    );
    final activeStyle = base.copyWith(
      fontSize: 29 * scale,
      fontWeight: FontWeight.w700,
      color: scheme.primary,
      shadows: fillStyle == LyricsFillStyle.glow
          ? [
              Shadow(
                color: scheme.primary.withValues(alpha: 0.55),
                blurRadius: 18,
              ),
            ]
          : null,
    );

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: active ? 1 : 0),
      duration: motion.micro(300),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        final style = (active ? activeStyle : inactive).copyWith(
          color: Color.lerp(inactive.color, activeStyle.color, t),
        );
        final grow = (23 + 6 * t) / (active ? 29 : 23);
        final dimColor = Color.lerp(
          inactive.color!,
          scheme.primary.withValues(alpha: 0.42),
          t,
        )!;
        final textAlign = centered ? TextAlign.center : TextAlign.start;
        final Widget content;
        if (active && fillStyle != LyricsFillStyle.highlight) {
          content = _SmoothProgress(
            value: progress,
            enabled: motion.enabled,
            builder: (smooth) => _ProgressText(
              text: line.text,
              progress: smooth,
              style: style.copyWith(color: Colors.white),
              dimColor: dimColor,
              accent: scheme.primary,
              centered: centered,
            ),
          );
        } else {
          final textWidget = Text(
            line.text,
            textAlign: textAlign,
            style: style,
          );
          content = active && fillStyle == LyricsFillStyle.highlight
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.36),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: textWidget,
                )
              : textWidget;
        }

        return GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedSize(
            duration: motion.micro(300),
            curve: Curves.easeOutCubic,
            alignment: centered ? Alignment.topCenter : Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical:
                    (active ? (compact ? 7 : 11) : (compact ? 5 : 7)) *
                    spacing.paddingFactor,
              ),
              child: Transform.scale(
                scale: grow,
                alignment:
                    centered ? Alignment.center : Alignment.centerLeft,
                child: SizedBox(
                  width: double.infinity,
                  child: Align(
                    alignment:
                        centered ? Alignment.center : Alignment.centerLeft,
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Плавно догоняет очередное значение прогресса: позиция плеера приходит
/// пять раз в секунду, а заливка должна двигаться каждый кадр.
class _SmoothProgress extends StatefulWidget {
  const _SmoothProgress({
    required this.value,
    required this.enabled,
    required this.builder,
  });

  final double value;
  final bool enabled;
  final Widget Function(double value) builder;

  @override
  State<_SmoothProgress> createState() => _SmoothProgressState();
}

class _SmoothProgressState extends State<_SmoothProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    lowerBound: 0,
    upperBound: 1,
    value: widget.value.clamp(0.0, 1.0),
  );

  @override
  void didUpdateWidget(_SmoothProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.value - widget.value).abs() < 0.0001) return;
    final next = widget.value.clamp(0.0, 1.0);
    if (!widget.enabled || (next - _controller.value).abs() > 0.35) {
      _controller.value = next;
      return;
    }
    _controller.animateTo(
      next,
      duration: const Duration(milliseconds: 185),
      curve: Curves.linear,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => widget.builder(_controller.value),
  );
}

/// Непрерывная заливка спетой части строки. Текст раскладывается тем же
/// TextPainter, что и обычная строка, и режется на визуальные строки: иначе
/// на переносе градиент заливал обе строки одновременно.
class _ProgressText extends StatefulWidget {
  const _ProgressText({
    required this.text,
    required this.progress,
    required this.style,
    required this.dimColor,
    required this.accent,
    this.centered = false,
  });

  final String text;
  final double progress;
  final TextStyle style;
  final Color dimColor;
  final Color accent;
  final bool centered;

  @override
  State<_ProgressText> createState() => _ProgressTextState();
}

class _ProgressTextState extends State<_ProgressText> {
  String? _cachedText;
  TextStyle? _cachedStyle;
  double? _cachedWidth;
  double? _cachedScale;
  List<String> _parts = const [];
  List<double> _widths = const [];
  double _lineHeight = 0;

  void _layout(String text, TextStyle style, double width, TextScaler scaler) {
    final scale = scaler.scale(10);
    if (_cachedText == text &&
        _cachedStyle == style &&
        _cachedWidth == width &&
        _cachedScale == scale) {
      return;
    }
    final layout = LyricLineLayout.measure(
      text: text,
      style: style,
      width: width,
      textScaler: scaler,
    );
    _cachedText = text;
    _cachedStyle = style;
    _cachedWidth = width;
    _cachedScale = scale;
    _parts = layout.parts;
    _widths = layout.widths;
    _lineHeight = layout.lineHeight;
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        _layout(widget.text, widget.style, width, scaler);
        final total = _widths.fold(0.0, (sum, value) => sum + value);
        final target = widget.progress.clamp(0.0, 1.0) * total;
        final dim = widget.dimColor;
        var consumed = 0.0;
        final lines = <Widget>[];
        for (var i = 0; i < _parts.length; i++) {
          final lineWidth = _widths[i];
          if (_parts[i].isEmpty) {
            lines.add(SizedBox(height: _lineHeight));
            consumed += lineWidth;
            continue;
          }
          final local = lineWidth <= 0
              ? 1.0
              : ((target - consumed) / lineWidth).clamp(0.0, 1.0);
          lines.add(
            _fillLine(_parts[i], local, widget.style, widget.accent, dim),
          );
          consumed += lineWidth;
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: widget.centered
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: lines,
        );
      },
    );
  }

  Widget _fillLine(
    String text,
    double value,
    TextStyle style,
    Color accent,
    Color dim,
  ) {
    if (value >= 0.995) {
      return Text(text, style: style.copyWith(color: accent));
    }
    if (value <= 0.001) {
      return Text(text, style: style.copyWith(color: dim));
    }
    const edge = 0.07;
    final start = (value - edge).clamp(0.0, 1.0);
    final end = (value + edge).clamp(0.0, 1.0);
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: [accent, accent, dim, dim],
        stops: [0.0, start, end, 1.0],
      ).createShader(bounds),
      child: Text(text, style: style.copyWith(color: Colors.white)),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.compact = false});

  final String text;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? 20 : 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpressiveShapeBadge(
              size: compact ? 54 : 72,
              lobes: 9,
              depth: 0.08,
              backgroundColor: scheme.surfaceContainerHigh,
              child: Icon(
                Icons.lyrics_outlined,
                size: compact ? 24 : 32,
                color: scheme.primary,
              ),
            ),
            SizedBox(height: compact ? 10 : 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: (compact
                      ? theme.textTheme.bodyMedium
                      : theme.textTheme.bodyLarge)
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Живой показ настроек караоке: реальная многострочная сцена с плавной
/// бегущей заливкой/сиянием активной строки, которая мгновенно реагирует
/// на выбранные размер, выравнивание, интервал, стиль и размытый фон.
class KaraokeLivePreview extends StatefulWidget {
  const KaraokeLivePreview({super.key, this.prefs});

  final Prefs? prefs;

  @override
  State<KaraokeLivePreview> createState() => _KaraokeLivePreviewState();
}

class _KaraokeLivePreviewState extends State<KaraokeLivePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5400),
  );

  void _sync() {
    final motion = Motion.of(context);
    final prefs = widget.prefs ?? motion.prefs;
    final animated =
        prefs.animations != AnimationsSpeed.off &&
        !MediaQuery.disableAnimationsOf(context);
    if (animated && TickerMode.valuesOf(context).enabled) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0.52;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(KaraokeLivePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefs = widget.prefs ?? Motion.of(context).prefs;
    final outer = prefs.corner.radius.clamp(16.0, 26.0);
    final centered = prefs.lyricsAlign == LyricsAlign.center;
    final scale = prefs.lyricsSize.scale;
    final spacing = prefs.lyricsSpacing;
    final fillStyle = prefs.lyricsFillStyle;
    final dimAlpha = prefs.lyricsDimOthers ? 0.45 : 0.72;
    final gap = 6.0 * spacing.paddingFactor;
    final lines = [
      l.lyricsPreviewLine1,
      l.lyricsPreviewLine2,
      l.lyricsPreviewLine3,
    ];

    final inactiveStyle = theme.textTheme.titleMedium?.copyWith(
      fontSize: 15 * scale,
      height: spacing.lineHeight,
      fontWeight: FontWeight.w500,
      color: scheme.onSurface.withValues(alpha: dimAlpha),
    );
    final activeStyle = theme.textTheme.titleLarge?.copyWith(
      fontSize: 19 * scale,
      height: spacing.lineHeight,
      fontWeight: FontWeight.w700,
      color: scheme.primary,
      shadows: fillStyle == LyricsFillStyle.glow
          ? [
              Shadow(
                color: scheme.primary.withValues(alpha: 0.52),
                blurRadius: 16,
              ),
            ]
          : null,
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(outer),
        color: prefs.lyricsBlurBackground
            ? null
            : expressiveCardColor(scheme),
        gradient: prefs.lyricsBlurBackground
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    scheme.primary.withValues(alpha: 0.22),
                    scheme.surfaceContainerHigh,
                  ),
                  Color.alphaBlend(
                    scheme.tertiary.withValues(alpha: 0.14),
                    scheme.surfaceContainer,
                  ),
                  scheme.surfaceContainerHigh,
                ],
              )
            : null,
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Stack(
        children: [
          if (prefs.lyricsBlurBackground) ...[
            Positioned(
              right: -24,
              top: -28,
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      scheme.primary.withValues(alpha: 0.28),
                      scheme.primary.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: -20,
              bottom: -30,
              child: Container(
                width: 110,
                height: 110,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      scheme.tertiary.withValues(alpha: 0.22),
                      scheme.tertiary.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              crossAxisAlignment: centered
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ExpressiveShapeBadge(
                      size: 30,
                      lobes: 9,
                      depth: 0.08,
                      backgroundColor: scheme.primaryContainer,
                      child: Icon(
                        Icons.lyrics_rounded,
                        size: 16,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.playerLyrics,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    final total = _controller.value * lines.length;
                    final activeIdx = total.floor().clamp(0, lines.length - 1);
                    final localProgress = (total - activeIdx).clamp(0.0, 1.0);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: centered
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < lines.length; i++) ...[
                          if (i > 0) SizedBox(height: gap),
                          if (i == activeIdx)
                            fillStyle == LyricsFillStyle.highlight
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.primaryContainer.withValues(
                                        alpha: 0.42,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      lines[i],
                                      textAlign: centered
                                          ? TextAlign.center
                                          : TextAlign.start,
                                      style: activeStyle,
                                    ),
                                  )
                                : RepaintBoundary(
                                    child: _ProgressText(
                                      text: lines[i],
                                      progress: localProgress,
                                      style: activeStyle!,
                                      dimColor: scheme.primary.withValues(
                                        alpha: 0.40,
                                      ),
                                      accent: scheme.primary,
                                      centered: centered,
                                    ),
                                  )
                          else
                            Text(
                              lines[i],
                              textAlign: centered
                                  ? TextAlign.center
                                  : TextAlign.start,
                              style: inactiveStyle,
                            ),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
