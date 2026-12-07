import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'blur_settings.dart';
import 'keyboard_theme.dart';

/// Панель поверх фона экрана: скругление, тонировка из цветовой схемы и мягкая
/// тень. Размытие подложки включается настройкой «Размытие»: панели делят
/// один снимок экрана в общем BackdropGroup.
class AppSurface extends StatelessWidget {
  const AppSurface({
    super.key,
    required this.child,
    required this.radius,
    this.color,
    this.padding,
    this.shadow = true,
    this.blurSigma,
    this.border,
  });

  final Widget child;
  final double radius;
  final Color? color;
  final EdgeInsets? padding;
  final bool shadow;

  /// null — взять из общих настроек размытия нижней панели.
  final double? blurSigma;
  final Border? border;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = BorderRadius.circular(radius);
    final sigma = blurSigma ?? currentBlur.bottom;
    final surfaceColor = color ?? scheme.surfaceContainerHigh;

    Widget surface = Material(
      color: surfaceColor,
      borderRadius: shape,
      clipBehavior: Clip.antiAlias,
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
    // Стекло не выключается на время прокрутки (как и в GlassTopBar):
    // иначе при начале и конце прокрута панель моргала, а текст списка
    // резко просвечивал без размытия.
    if (sigma > 0) {
      surface = ClipRRect(
        borderRadius: shape,
        child: BackdropFilter.grouped(
          filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: surface,
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: shadow && !kKeyboardTestTheme
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.30),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ]
            : null,
      ),
      child: border == null
          ? surface
          : DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: shape,
                border: border,
              ),
              child: surface,
            ),
    );
  }
}
