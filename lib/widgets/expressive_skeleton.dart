import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

class _SkeletonScope extends InheritedWidget {
  const _SkeletonScope({required this.animation, required super.child});

  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SkeletonScope>()?.animation;

  @override
  bool updateShouldNotify(_SkeletonScope oldWidget) =>
      animation != oldWidget.animation;
}

/// Единый контроллер дыхания для всей группы скелетонов на экране:
/// вместо десятка независимых тикеров крутится ровно одна лёгкая анимация,
/// которая автоматически останавливается при выключенных анимациях или эффектах.
class SkeletonPulseScope extends StatefulWidget {
  const SkeletonPulseScope({super.key, required this.child});

  final Widget child;

  @override
  State<SkeletonPulseScope> createState() => _SkeletonPulseScopeState();
}

class _SkeletonPulseScopeState extends State<SkeletonPulseScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
    value: 0.45,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOutSine,
  );

  void _sync() {
    final motion = Motion.of(context);
    final shouldAnimate =
        motion.enabled &&
        !motion.prefs.reducedEffects &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (shouldAnimate) {
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    } else {
      _controller.stop();
      _controller.value = 0.45;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SkeletonPulseScope oldWidget) {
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
    return RepaintBoundary(
      child: _SkeletonScope(animation: _curved, child: widget.child),
    );
  }
}

/// Тональный скругляемый блок-заглушка в духе M3 Expressive без тяжёлых шейдеров.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius,
    this.tint = false,
  });

  final double? width;
  final double height;
  final double? radius;
  final bool tint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prefs = Motion.of(context).prefs;
    final resolvedRadius =
        radius ?? prefs.corner.radius.clamp(10.0, 22.0);
    final base = tint
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.08),
            scheme.surfaceContainerHigh,
          )
        : scheme.surfaceContainerHigh.withValues(alpha: 0.72);
    final highlight = tint
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.16),
            scheme.surfaceContainerHighest,
          )
        : scheme.surfaceContainerHighest.withValues(alpha: 0.96);

    final animation = _SkeletonScope.maybeOf(context);
    if (animation == null) {
      return SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(resolvedRadius),
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.lerp(base, highlight, animation.value),
            borderRadius: BorderRadius.circular(resolvedRadius),
          ),
        ),
      ),
    );
  }
}

/// Текстовая строка-скелетон с пилюльными краями.
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({
    super.key,
    this.width,
    this.height = 13,
    this.tint = false,
  });

  final double? width;
  final double height;
  final bool tint;

  @override
  Widget build(BuildContext context) => SkeletonBox(
    width: width,
    height: height,
    radius: height / 2,
    tint: tint,
  );
}

/// Круглая заглушка (для карточек артистов и аватаров).
class SkeletonCircle extends StatelessWidget {
  const SkeletonCircle({super.key, required this.size, this.tint = false});

  final double size;
  final bool tint;

  @override
  Widget build(BuildContext context) => SkeletonBox(
    width: size,
    height: size,
    radius: size / 2,
    tint: tint,
  );
}

/// Готовый список строк треков для экранов поиска, чарта, альбома и артиста.
class SkeletonTrackList extends StatelessWidget {
  const SkeletonTrackList({
    super.key,
    this.count = 6,
    this.numbered = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  final int count;
  final bool numbered;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final prefs = Motion.of(context).prefs;
    final coverRadius = (prefs.corner.radius * 0.45).clamp(8.0, 14.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: padding,
            child: Row(
              children: [
                if (numbered) ...[
                  const SkeletonLine(width: 18, height: 12),
                  const SizedBox(width: 10),
                ],
                SkeletonBox(width: 48, height: 48, radius: coverRadius),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine(
                        width: i.isEven ? 170 : 140,
                        height: 14,
                        tint: i == 0,
                      ),
                      const SizedBox(height: 7),
                      SkeletonLine(
                        width: i % 3 == 0 ? 110 : 90,
                        height: 11,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                const SkeletonBox(width: 24, height: 24, radius: 12),
              ],
            ),
          ),
      ],
    );
  }
}
