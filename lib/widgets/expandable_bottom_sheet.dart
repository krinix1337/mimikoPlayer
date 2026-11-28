import 'dart:async';

import 'package:flutter/material.dart';

/// Открывает шторку по правилам M3 Expressive: поднимается от середины экрана,
/// легко тянется за верхнюю полоску до почти полного экрана (`0.96`) и не
/// затемняет фон слишком сильно.
Future<T?> showExpandableBottomSheet<T>({
  required BuildContext context,
  required Widget Function(BuildContext context) headerBuilder,
  required Widget Function(BuildContext context, ScrollController scroll)
  bodyBuilder,
}) => showModalBottomSheet<T>(
  useRootNavigator: true,
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
  barrierColor: Colors.black.withValues(alpha: 0.40),
  clipBehavior: Clip.antiAlias,
  builder: (context) => _ExpandableBottomSheet(
    headerBuilder: headerBuilder,
    bodyBuilder: bodyBuilder,
  ),
);

class _ExpandableBottomSheet extends StatefulWidget {
  const _ExpandableBottomSheet({
    required this.headerBuilder,
    required this.bodyBuilder,
  });

  final Widget Function(BuildContext context) headerBuilder;
  final Widget Function(BuildContext context, ScrollController scroll)
  bodyBuilder;

  @override
  State<_ExpandableBottomSheet> createState() => _ExpandableBottomSheetState();
}

class _ExpandableBottomSheetState extends State<_ExpandableBottomSheet> {
  static const double _minSize = 0.32;
  static const double _halfSize = 0.58;
  static const double _fullSize = 0.96;

  final DraggableScrollableController _sheet = DraggableScrollableController();

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  /// Шапку с полоской тянут как ручку: лист меняет высоту, даже когда список
  /// уже прокручен вглубь.
  void _dragHeader(DragUpdateDetails details) {
    if (!_sheet.isAttached) return;
    final size = _sheet.pixelsToSize(_sheet.pixels - details.delta.dy);
    // До самого минимума не доводим: на нём лист закрывается сам, а закрывать
    // его посреди жеста рано.
    _sheet.jumpTo(size.clamp(_minSize + 0.02, _fullSize).toDouble());
  }

  void _releaseHeader(DragEndDetails details) {
    if (!_sheet.isAttached) return;
    final velocity = details.primaryVelocity ?? 0;
    final size = _sheet.size;
    final double? target;
    if (velocity > 500) {
      // Бросок вниз: с полного экрана — на половину, с половины — закрыть.
      target = size > _halfSize + 0.03 ? _halfSize : null;
    } else if (velocity < -500) {
      target = size < _halfSize - 0.03 ? _halfSize : _fullSize;
    } else if (size < (_minSize + _halfSize) / 2) {
      target = null;
    } else {
      target = size < (_halfSize + _fullSize) / 2 ? _halfSize : _fullSize;
    }
    if (target == null) {
      Navigator.of(context).pop();
      return;
    }
    unawaited(
      _sheet.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final handleColor = Theme.of(
      context,
    ).colorScheme.onSurfaceVariant.withValues(alpha: 0.4);
    return DraggableScrollableSheet(
      controller: _sheet,
      expand: false,
      initialChildSize: _halfSize,
      minChildSize: _minSize,
      maxChildSize: _fullSize,
      snap: true,
      // Без промежуточной точки бросок вниз с полного экрана пролетал
      // половину и закрывал лист целиком.
      snapSizes: const [_halfSize],
      shouldCloseOnMinExtent: true,
      builder: (context, scroll) => Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: _dragHeader,
            onVerticalDragEnd: _releaseHeader,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: handleColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  widget.headerBuilder(context),
                ],
              ),
            ),
          ),
          Expanded(child: widget.bodyBuilder(context, scroll)),
        ],
      ),
    );
  }
}
