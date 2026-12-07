import 'package:flutter/material.dart';

import '../theme/app_motion.dart';
import 'feedback_icon.dart';
import 'pressable.dart';
import 'track_cover.dart';

/// Данные одной круглой кнопки действий под шапкой артиста, альбома или плейлиста.
class HeroActionItem {
  const HeroActionItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.primary = false,
    this.active = false,
    this.destructive = false,
    this.feedbackKind,
    this.feedbackItemKey,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool primary;
  final bool active;
  final bool destructive;
  final FeedbackAnimKind? feedbackKind;
  final Object? feedbackItemKey;
}

/// Центрированный ряд круглых кнопок с короткими подписями внизу, как на
/// страницах артиста/альбома/плейлиста в Яндекс Музыке.
class HeroActionRow extends StatelessWidget {
  const HeroActionRow({super.key, required this.items});

  final List<HeroActionItem> items;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        final circleSize = compact ? 48.0 : 54.0;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) SizedBox(width: compact ? 8.0 : 12.0),
                Flexible(
                  child: _HeroActionButton(
                    item: items[i],
                    circleSize: circleSize,
                    compact: compact,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _HeroActionButton extends StatelessWidget {
  const _HeroActionButton({
    required this.item,
    required this.circleSize,
    required this.compact,
  });

  final HeroActionItem item;
  final double circleSize;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final enabled = item.onTap != null;

    final Color bg;
    final Color fg;
    if (item.primary) {
      bg = enabled
          ? scheme.primary
          : scheme.surfaceContainerHighest.withValues(alpha: 0.45);
      fg = enabled ? scheme.onPrimary : scheme.onSurfaceVariant;
    } else if (item.destructive && item.active) {
      bg = scheme.error.withValues(alpha: 0.20);
      fg = scheme.error;
    } else if (item.active) {
      bg = scheme.primary.withValues(alpha: 0.22);
      fg = scheme.primary;
    } else {
      bg = scheme.surfaceContainerHighest.withValues(alpha: 0.65);
      fg = enabled ? scheme.onSurface : scheme.onSurfaceVariant;
    }

    final Widget glyph = item.feedbackKind != null
        ? FeedbackIcon(
            icon: item.icon,
            kind: item.feedbackKind!,
            active: item.active,
            itemKey: item.feedbackItemKey,
            size: item.primary ? 28 : 24,
            color: fg,
          )
        : Icon(item.icon, size: item.primary ? 28 : 24, color: fg);

    return Tooltip(
      message: item.tooltip ?? item.label,
      child: PressableScale(
        minScale: 0.90,
        onTap: item.onTap,
        child: SizedBox(
          width: compact ? circleSize + 14 : circleSize + 24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: Motion.of(context).micro(220),
                curve: Curves.easeOutCubic,
                width: circleSize,
                height: circleSize,
                decoration: BoxDecoration(
                  color: bg,
                  shape: BoxShape.circle,
                  boxShadow: item.primary && enabled
                      ? [
                          BoxShadow(
                            color: scheme.primary.withValues(alpha: 0.28),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ]
                      : null,
                ),
                child: Center(child: glyph),
              ),
              const SizedBox(height: 6),
              Text(
                item.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Общая шапка с размытым фоном и плавным переходом к [ColorScheme.surface]
/// для страниц альбома, плейлиста и разделов коллекции.
class CoverHeroBackdrop extends StatelessWidget {
  const CoverHeroBackdrop({
    super.key,
    this.coverUrl,
    this.coverChild,
    this.glowColor,
    this.coverSize = 196,
    this.coverRadius = 22,
  });

  final String? coverUrl;
  final Widget? coverChild;
  final Color? glowColor;
  final double coverSize;
  final double coverRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final glow = glowColor ?? scheme.primary;
    return SizedBox(
      height: topInset + coverSize + 92,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (coverUrl != null && coverUrl!.isNotEmpty)
              BlurredCover(url: coverUrl, opacity: 0.52)
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.2),
                    radius: 0.95,
                    colors: [
                      glow.withValues(alpha: 0.36),
                      glow.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.surface.withValues(alpha: 0.12),
                    Colors.transparent,
                    scheme.surface.withValues(alpha: 0.72),
                    scheme.surface,
                  ],
                  stops: const [0.0, 0.35, 0.80, 1.0],
                ),
              ),
            ),
            Positioned(
              top: topInset + kToolbarHeight + 6,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  width: coverSize,
                  height: coverSize,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(coverRadius),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.36),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: coverChild ??
                      TrackCover(
                        url: coverUrl,
                        size: coverSize,
                        radius: coverRadius,
                      ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
