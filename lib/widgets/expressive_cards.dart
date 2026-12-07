import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/db/daos/library_dao.dart';
import '../core/sources/source_dto.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_motion.dart';
import 'expressive_shapes.dart';
import 'pressable.dart';
import 'track_cover.dart';

/// Варианты фигур «печенье» M3 Expressive для аватаров, станций и значков разделов.
const List<(int lobes, double depth)> kExpressiveShapes = [
  (9, 0.06),
  (4, 0.16),
  (8, 0.08),
  (12, 0.05),
  (6, 0.10),
];

/// Мягкая контрастная подложка карточки M3 Expressive: хорошо отделяется
/// от фона в любой палитре, включая Material You и AMOLED.
Color expressiveCardColor(ColorScheme scheme) =>
    Color.lerp(scheme.surfaceContainer, scheme.surfaceContainerHigh, 0.45)!;

/// Контрастная подложка для элементов внутри модальных листов (`surfaceContainerHigh`):
/// не сливается с фоном шторки в Material You и тёмной теме.
Color expressiveSheetCardColor(ColorScheme scheme) => Color.alphaBlend(
  scheme.primary.withValues(alpha: 0.045),
  scheme.surfaceContainerHighest,
);

/// Единая круглая тональная кнопка «Назад» для внутренних экранов в стиле `_Page`.
class ExpressiveBackButton extends StatelessWidget {
  const ExpressiveBackButton({
    super.key,
    this.icon = Icons.arrow_back_rounded,
    this.onPressed,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = Localizations.of<AppLocalizations>(context, AppLocalizations);
    return IconButton.filledTonal(
      tooltip:
          tooltip ??
          l?.playerBack ??
          MaterialLocalizations.of(context).backButtonTooltip,
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh,
        foregroundColor: scheme.onSurface,
        fixedSize: const Size.square(40),
        minimumSize: const Size.square(40),
        padding: EdgeInsets.zero,
      ),
      icon: Icon(icon),
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
    );
  }
}

/// Тональный диалог подтверждения с фигурным значком M3 Expressive.
Future<bool> showExpressiveConfirmDialog(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String message,
  required String cancelLabel,
  required String confirmLabel,
  bool destructive = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final scheme = theme.colorScheme;
      final radius = Motion.of(dialogContext).prefs.corner.radius.clamp(
        18.0,
        28.0,
      );
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        icon: Center(
          child: ExpressiveShapeBadge(
            size: 52,
            lobes: 9,
            depth: 0.08,
            spin: false,
            backgroundColor: destructive
                ? scheme.errorContainer
                : scheme.primaryContainer,
            child: Icon(
              icon,
              size: 24,
              color: destructive
                  ? scheme.onErrorContainer
                  : scheme.onPrimaryContainer,
            ),
          ),
        ),
        title: Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.35,
          ),
        ),
        actionsAlignment: MainAxisAlignment.end,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: scheme.errorContainer,
                    foregroundColor: scheme.onErrorContainer,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// Фигурная тональная подложка M3 Expressive с иконкой или произвольным содержимым.
/// Когда [spin] включён и вращение разрешено в настройках, сам контур «печенья»
/// плавно вращается на кэшированном GPU-слое, а содержимое внутри остаётся ровным.
class ExpressiveShapeBadge extends StatefulWidget {
  const ExpressiveShapeBadge({
    super.key,
    required this.backgroundColor,
    required this.child,
    this.size = 42,
    this.lobes = 9,
    this.depth = 0.08,
    this.spin = true,
    this.spinDirection,
    this.clipChild = false,
  });

  final Color backgroundColor;
  final Widget child;
  final double size;
  final int lobes;
  final double depth;
  final bool spin;

  /// `1` — по часовой, `-1` — против; `null` чередуется от числа лепестков.
  final int? spinDirection;

  /// Обрезать содержимое по контуру «печенья», чтобы картинки без прозрачности
  /// не перекрывали фигурный силуэт квадратом.
  final bool clipChild;

  @override
  State<ExpressiveShapeBadge> createState() => _ExpressiveShapeBadgeState();
}

class _ExpressiveShapeBadgeState extends State<ExpressiveShapeBadge> {
  CookieSpinScopeState? _scope;
  bool _attached = false;

  void _syncTicker() {
    final motion = Motion.of(context);
    final nextScope = CookieSpinScope.maybeOf(context);
    if (_scope != nextScope && _attached) {
      _scope?.release();
      _attached = false;
    }
    _scope = nextScope;
    final wantsSpin =
        widget.spin &&
        nextScope != null &&
        motion.enabled &&
        motion.prefs.spinCookies &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (wantsSpin && !_attached) {
      _attached = true;
      nextScope.retain();
    } else if (!wantsSpin && _attached) {
      _attached = false;
      nextScope?.release();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ExpressiveShapeBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void deactivate() {
    if (_attached) {
      _attached = false;
      _scope?.release();
    }
    super.deactivate();
  }

  @override
  void dispose() {
    if (_attached) {
      _attached = false;
      _scope?.release();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clipper = CookieClipper(lobes: widget.lobes, depth: widget.depth);
    final cookie = RepaintBoundary(
      child: ClipPath(
        clipper: clipper,
        child: SizedBox.square(
          dimension: widget.size,
          child: ColoredBox(color: widget.backgroundColor),
        ),
      ),
    );
    final innerChild = widget.clipChild
        ? ClipPath(
            clipper: clipper,
            child: SizedBox.square(
              dimension: widget.size,
              child: Center(child: widget.child),
            ),
          )
        : Center(child: widget.child);

    final scope = _scope;
    if (!_attached || scope == null) {
      return SizedBox.square(
        dimension: widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: [cookie, innerChild],
        ),
      );
    }

    final direction = widget.spinDirection ?? (widget.lobes.isEven ? 1 : -1);
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: scope.turns,
            builder: (_, turns, child) => Transform.rotate(
              angle: direction * turns * 2 * math.pi,
              child: child,
            ),
            child: cookie,
          ),
          innerChild,
        ],
      ),
    );
  }
}

/// Тональная пилюля-действие для заголовков секций («Все →»).
class ExpressiveActionPill extends StatelessWidget {
  const ExpressiveActionPill({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PressableScale(
      minScale: 0.92,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: scheme.onSecondaryContainer,
            ),
          ],
        ),
      ),
    );
  }
}

/// Тональная карточка релиза в стилистике M3 Expressive: скруглённая подложка
/// и ровная типографика без рваной высоты соседних карточек.
class ExpressiveAlbumCard extends StatelessWidget {
  const ExpressiveAlbumCard({
    super.key,
    required this.album,
    required this.coverSize,
    required this.onTap,
  });

  final AlbumBrief album;
  final double coverSize;
  final VoidCallback onTap;

  static String? formatSubtitle(
    AppLocalizations l,
    ArtistPlaycount artist, {
    bool showZeroPlays = false,
  }) {
    final minutes = (artist.listenedMs / 60000).round();
    if (minutes >= 1) {
      return minutes < 60
          ? l.listenedMinutes(minutes)
          : '${l.listenedHours(minutes ~/ 60)} ${l.listenedMinutes(minutes % 60)}';
    }
    return showZeroPlays && artist.plays > 0
        ? '${artist.plays}'
        : null;
  }

  static double preferredHeight(BuildContext context, double cardWidth) {
    final coverSize = cardWidth - 16;
    final textHeight = MediaQuery.textScalerOf(context).scale(52).ceilToDouble();
    return 8 + coverSize + 7 + textHeight + 8;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius;
    final inner = (outer - 4).clamp(6.0, 20.0);
    final artistLine = album.artists.join(', ');
    final sub = album.year != null && artistLine.isNotEmpty
        ? '$artistLine · ${album.year}'
        : (album.year != null ? '${album.year}' : artistLine);

    return PressableScale(
      minScale: 0.95,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: expressiveCardColor(scheme),
          borderRadius: BorderRadius.circular(outer),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackCover(
              url: album.coverUrl,
              size: coverSize,
              radius: inner,
            ),
            const SizedBox(height: 7),
            Text(
              album.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                height: 1.15,
              ),
            ),
            if (sub.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  height: 1.2,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Тональная карточка артиста M3 Expressive с чередующейся фигурной рамкой
/// вокруг фото (легкое «печенье»), чтобы не обрезать лицо по краям.
class ExpressiveArtistCard extends StatelessWidget {
  const ExpressiveArtistCard({
    super.key,
    required this.name,
    required this.index,
    this.coverUrl,
    this.subtitle,
    this.onTap,
    this.width = 116,
    this.avatarSize = 84,
  });

  final String name;
  final int index;
  final String? coverUrl;
  final String? subtitle;
  final VoidCallback? onTap;
  final double width;
  final double avatarSize;

  static String? formatSubtitle(
    AppLocalizations l,
    ArtistPlaycount artist, {
    bool showZeroPlays = false,
  }) {
    final minutes = (artist.listenedMs / 60000).round();
    if (minutes >= 1) {
      return minutes < 60
          ? l.listenedMinutes(minutes)
          : '${l.listenedHours(minutes ~/ 60)} ${l.listenedMinutes(minutes % 60)}';
    }
    return showZeroPlays && artist.plays > 0
        ? '${artist.plays}'
        : null;
  }

  static double preferredHeight(
    BuildContext context, {
    double avatarSize = 84,
    bool hasSubtitle = true,
  }) {
    final textHeight = MediaQuery.textScalerOf(
      context,
    ).scale(hasSubtitle ? 44 : 24).ceilToDouble();
    return 10 + avatarSize + 8 + textHeight + 10;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = (Motion.of(context).prefs.corner.radius * 0.9).clamp(10.0, 24.0);
    // Деликатная амплитуда лепестков оставляет портрет хорошо различимым.
    const avatarShapes = <(int, double)>[
      (10, 0.045),
      (8, 0.055),
      (12, 0.038),
      (6, 0.052),
    ];
    final shape = avatarShapes[index % avatarShapes.length];

    return SizedBox(
      width: width,
      child: PressableScale(
        minScale: 0.94,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          decoration: BoxDecoration(
            color: expressiveCardColor(scheme),
            borderRadius: BorderRadius.circular(outer),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              RepaintBoundary(
                child: ClipPath(
                  clipper: CookieClipper(lobes: shape.$1, depth: shape.$2),
                  child: SizedBox(
                    width: avatarSize,
                    height: avatarSize,
                    child: coverUrl == null || coverUrl!.isEmpty
                        ? ColoredBox(
                            color: scheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.person_rounded,
                              size: avatarSize * 0.44,
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        : TrackCover(
                            url: coverUrl,
                            size: avatarSize,
                            radius: 0,
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
