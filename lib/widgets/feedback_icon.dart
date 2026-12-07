import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

enum FeedbackAnimKind { like, dislike }

/// Выразительная пружинная анимация для кнопок «Нравится» и «Не нравится»:
/// при активации запускает упругий отскок, наклон и мягкое кольцо-вспышку,
/// при смене трека ([itemKey]) сбрасывается без ложного срабатывания.
class FeedbackIcon extends StatefulWidget {
  const FeedbackIcon({
    super.key,
    required this.icon,
    required this.kind,
    required this.active,
    this.itemKey,
    this.pulseToken = 0,
    this.size = 26,
    this.color,
    this.burstColor,
  });

  final IconData icon;
  final FeedbackAnimKind kind;
  final bool active;

  /// Идентификатор сущности (трек/альбом): анимация отклика играет только
  /// внутри того же объекта и не вспыхивает при перелистывании на уже
  /// лайкнутый трек.
  final Object? itemKey;

  /// Принудительный триггер анимации (например, при дизлайке с мгновенным
  /// переходом к следующему треку).
  final int pulseToken;
  final double size;
  final Color? color;
  final Color? burstColor;

  @override
  State<FeedbackIcon> createState() => _FeedbackIconState();
}

class _FeedbackIconState extends State<FeedbackIcon>
    with TickerProviderStateMixin {
  late final AnimationController _activate = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );
  late final AnimationController _deactivate = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  @override
  void dispose() {
    _activate.dispose();
    _deactivate.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FeedbackIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    final motion = Motion.of(context);
    if (!motion.enabled) return;

    final pulseChanged = widget.pulseToken != oldWidget.pulseToken;
    final sameItem = widget.itemKey == oldWidget.itemKey;
    final stateChanged = sameItem && widget.active != oldWidget.active;

    if (pulseChanged && (widget.active || widget.kind == FeedbackAnimKind.dislike)) {
      _playActivate(motion);
      return;
    }
    if (!stateChanged) return;

    if (widget.active) {
      if (!_activate.isAnimating) {
        _playActivate(motion);
      }
    } else {
      _deactivate.duration = motion.micro(220);
      _deactivate.forward(from: 0);
    }
  }

  void _playActivate(Motion motion) {
    _deactivate.reset();
    _activate.duration = motion.micro(widget.kind == FeedbackAnimKind.like ? 460 : 380);
    _activate.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor =
        widget.color ?? (widget.active ? scheme.primary : scheme.onSurface);
    final accent =
        widget.burstColor ??
        (widget.kind == FeedbackAnimKind.like
            ? scheme.primary
            : scheme.onSurfaceVariant);

    return AnimatedBuilder(
      animation: Listenable.merge([_activate, _deactivate]),
      builder: (context, child) {
        final double scale;
        final double angle;
        final double dy;
        final burst = _activate.isAnimating ? _activate.value : 0.0;

        if (_activate.isAnimating || _activate.status == AnimationStatus.completed && burst > 0) {
          final t = _activate.value;
          if (widget.kind == FeedbackAnimKind.like) {
            scale = _likeScale(t);
            angle = _likeTilt(t);
            dy = 0;
          } else {
            scale = _dislikeScale(t);
            angle = _dislikeTilt(t);
            dy = math.sin(t * math.pi) * 2.5;
          }
        } else if (_deactivate.isAnimating) {
          final t = Curves.easeOutCubic.transform(_deactivate.value);
          scale = 0.84 + 0.16 * t;
          angle = 0;
          dy = 0;
        } else {
          scale = 1.0;
          angle = 0;
          dy = 0;
        }

        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              if (burst > 0 && burst < 1)
                Positioned.fill(
                  child: OverflowBox(
                    maxWidth: widget.size * 2.2,
                    maxHeight: widget.size * 2.2,
                    child: CustomPaint(
                      size: Size.square(widget.size * 2.2),
                      painter: _BurstPainter(
                        progress: burst,
                        color: accent,
                        withSparks: widget.kind == FeedbackAnimKind.like,
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(0, dy),
                child: Transform.rotate(
                  angle: angle,
                  child: Transform.scale(scale: scale, child: child),
                ),
              ),
            ],
          ),
        );
      },
      child: Icon(widget.icon, size: widget.size, color: iconColor),
    );
  }

  static double _likeScale(double t) {
    if (t < 0.36) {
      return 0.78 + 0.56 * Curves.easeOutCubic.transform(t / 0.36);
    }
    if (t < 0.68) {
      return 1.34 - 0.42 * Curves.easeInOut.transform((t - 0.36) / 0.32);
    }
    return 0.92 + 0.08 * Curves.easeOutCubic.transform((t - 0.68) / 0.32);
  }

  static double _likeTilt(double t) {
    if (t < 0.45) return -0.10 * math.sin((t / 0.45) * math.pi);
    return 0.06 * math.sin(((t - 0.45) / 0.55) * math.pi);
  }

  static double _dislikeScale(double t) {
    if (t < 0.30) {
      return 1.0 + 0.24 * Curves.easeOutCubic.transform(t / 0.30);
    }
    return 1.24 - 0.24 * Curves.easeOutBack.transform((t - 0.30) / 0.70);
  }

  static double _dislikeTilt(double t) {
    if (t < 0.38) return -0.22 * math.sin((t / 0.38) * math.pi);
    return 0.12 * math.sin(((t - 0.38) / 0.62) * math.pi);
  }
}

class _BurstPainter extends CustomPainter {
  const _BurstPainter({
    required this.progress,
    required this.color,
    required this.withSparks,
  });

  final double progress;
  final Color color;
  final bool withSparks;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxRadius = size.width * 0.46;
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * (1.0 - eased * 0.65)
      ..color = color.withValues(alpha: fade * 0.42);
    canvas.drawCircle(center, maxRadius * (0.42 + 0.58 * eased), ringPaint);

    if (!withSparks) return;
    final sparkPaint = Paint()..color = color.withValues(alpha: fade * 0.85);
    const count = 6;
    final sparkRadius = 2.1 * (1.0 - eased * 0.5);
    for (var i = 0; i < count; i++) {
      final theta = (i * 2 * math.pi / count) - math.pi / 2 + 0.22;
      final dist = maxRadius * (0.48 + 0.52 * eased);
      final pos = Offset(
        center.dx + math.cos(theta) * dist,
        center.dy + math.sin(theta) * dist,
      );
      canvas.drawCircle(pos, sparkRadius, sparkPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BurstPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
