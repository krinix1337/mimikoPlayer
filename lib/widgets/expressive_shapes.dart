import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/prefs/prefs.dart';

final Map<String, Path> _cookieCache = <String, Path>{};
const int _cookieCacheLimit = 64;

/// Форма «печенье» из набора фигур M3 Expressive: круг с мягкими
/// лепестками по краю. Кэширует построенные пути по размеру и форме, чтобы
/// вращающиеся или частые значки не пересчитывали тригонометрию на каждом кадре.
Path cookiePath(Size size, {int lobes = 9, double depth = 0.06}) {
  final w = (size.width * 2).round();
  final h = (size.height * 2).round();
  final key = '$w:$h:$lobes:${(depth * 1000).round()}';
  final cached = _cookieCache[key];
  if (cached != null) return cached;

  final center = size.center(Offset.zero);
  final base = size.shortestSide / 2;
  final path = Path();
  final samples = size.shortestSide <= 56
      ? 56
      : (size.shortestSide <= 120 ? 88 : 144);
  for (var i = 0; i <= samples; i++) {
    final a = i / samples * 2 * math.pi;
    final r = base * (1 - depth + depth * math.cos(lobes * a));
    final p = center + Offset(math.cos(a), math.sin(a)) * r;
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  path.close();
  if (_cookieCache.length >= _cookieCacheLimit) {
    _cookieCache.remove(_cookieCache.keys.first);
  }
  _cookieCache[key] = path;
  return path;
}

class CookieClipper extends CustomClipper<Path> {
  const CookieClipper({this.lobes = 9, this.depth = 0.06});

  final int lobes;
  final double depth;

  @override
  Path getClip(Size size) => cookiePath(size, lobes: lobes, depth: depth);

  @override
  bool shouldReclip(CookieClipper old) =>
      old.lobes != lobes || old.depth != depth;
}

/// Единая корневая область вращения декоративных фигур-«печений».
/// Один `AnimationController` на всё приложение работает только тогда, когда
/// на экране реально смонтирован хотя бы один вращающийся значок.
class CookieSpinScope extends StatefulWidget {
  const CookieSpinScope({
    super.key,
    required this.enabled,
    required this.speed,
    required this.child,
  });

  final bool enabled;
  final AnimationsSpeed speed;
  final Widget child;

  static CookieSpinScopeState? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_CookieSpinInherited>()
      ?.state;

  @override
  State<CookieSpinScope> createState() => CookieSpinScopeState();
}

class CookieSpinScopeState extends State<CookieSpinScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _durationFor(widget.speed),
  );

  int _refs = 0;
  bool _disableAnimations = false;
  bool _disposed = false;

  ValueListenable<double> get turns => _controller;

  static Duration _durationFor(AnimationsSpeed speed) => switch (speed) {
    AnimationsSpeed.off => const Duration(seconds: 24),
    AnimationsSpeed.fast => const Duration(seconds: 14),
    AnimationsSpeed.normal => const Duration(seconds: 24),
    AnimationsSpeed.slow => const Duration(seconds: 36),
  };

  void retain() {
    if (_disposed) return;
    _refs++;
    _sync();
  }

  void release() {
    if (_refs > 0) _refs--;
    if (!_disposed) _sync();
  }

  void _sync() {
    if (_disposed) return;
    final target = _durationFor(widget.speed);
    if (_controller.duration != target) {
      _controller.duration = target;
    }
    final disabled =
        !widget.enabled ||
        widget.speed == AnimationsSpeed.off ||
        _disableAnimations ||
        _refs <= 0;
    if (disabled) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(CookieSpinScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _CookieSpinInherited(state: this, child: widget.child);
}

class _CookieSpinInherited extends InheritedWidget {
  const _CookieSpinInherited({required this.state, required super.child});

  final CookieSpinScopeState state;

  @override
  bool updateShouldNotify(_CookieSpinInherited old) => state != old.state;
}
