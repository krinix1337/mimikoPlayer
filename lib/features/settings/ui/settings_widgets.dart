import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../app_providers.dart';
import '../../../core/content/artist_blocklist.dart';
import '../../../core/db/daos/downloads_dao.dart';
import '../../../core/prefs/prefs.dart';
import '../../../core/platform/mimiko_platform.dart';
import '../../../core/sources/music_source.dart';
import '../../../core/sources/source_id.dart';
import '../../../features/downloads/download_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/keyboard_theme.dart';
import '../../../widgets/connected_button_group.dart';
import '../../../widgets/expressive_cards.dart';
import '../../../widgets/expressive_shapes.dart';
import '../../../widgets/pressable.dart';
import '../../../widgets/human_bytes.dart';
import '../../../widgets/source_label.dart';

/// Единый внутренний отступ строк настроек: одинаковый везде, чтобы
/// плашки групп не отличались друг от друга на глаз.
const kSettingsRowPadding = EdgeInsets.all(16);

/// Карточка-секция настроек: заголовок и группа строк в общей оболочке.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (kKeyboardTestTheme) {
      final tokens = theme.extension<KeyboardTokens>();
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            for (var i = 0; i < children.length; i++) ...[
              SettingsGroupItem(
                radius: tokens?.itemRadius,
                pressedRadius: tokens?.itemPressedRadius,
                child: children[i],
              ),
              if (i != children.length - 1) const SizedBox(height: 2),
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          // Группа M3 Expressive: каждый пункт — своя плашка с зазором 2 px,
          // крайние скруглены сильно, средние — слегка.
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            () {
              final corner = Motion.of(context).prefs.corner.radius * 0.7;
              final itemRadius = BorderRadius.vertical(
                top: Radius.circular(i == 0 ? corner : 6),
                bottom: Radius.circular(
                  i == children.length - 1 ? corner : 6,
                ),
              );
              return Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: itemRadius,
                ),
                clipBehavior: Clip.antiAlias,
                child: Material(
                  type: MaterialType.transparency,
                  child: children[i],
                ),
              );
            }(),
          ],
        ],
      ),
    );
  }
}

/// Тональная группа M3 Expressive для внутренних подразделов настроек:
/// мягкий контрастный фон [expressiveCardColor], 4 px зазор и акцентированный
/// заголовок секции.
class SettingsInnerSection extends StatelessWidget {
  const SettingsInnerSection({
    super.key,
    required this.title,
    required this.children,
    this.icon,
  });

  final String title;
  final List<Widget> children;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (kKeyboardTestTheme) {
      return SettingsSection(title: title, children: children);
    }
    final outer = Motion.of(context).prefs.corner.radius.clamp(16.0, 24.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 17, color: scheme.primary),
                    const SizedBox(width: 7),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Material(
              color: expressiveCardColor(scheme),
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(i == 0 ? outer : 10),
                bottom: Radius.circular(i == children.length - 1 ? outer : 10),
              ),
              clipBehavior: Clip.antiAlias,
              child: children[i],
            ),
          ],
        ],
      ),
    );
  }
}

/// Пункт группы в стиле Expressive Keyboard: отдельная тональная плашка,
/// углы мягко набухают от 6 до 22 при касании. Жест не перехватывается —
/// внутри продолжают работать ListTile, InkWell и слайдеры.
class SettingsGroupItem extends StatefulWidget {
  const SettingsGroupItem({
    super.key,
    required this.child,
    this.onTap,
    this.radius,
    this.pressedRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double? radius;
  final double? pressedRadius;

  @override
  State<SettingsGroupItem> createState() => _SettingsGroupItemState();
}

class _SettingsGroupItemState extends State<SettingsGroupItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<KeyboardTokens>();
    final radius = _pressed
        ? widget.pressedRadius ?? tokens?.itemPressedRadius ?? 22
        : widget.radius ?? tokens?.itemRadius ?? 6;
    final content = widget.onTap == null
        ? widget.child
        : InkWell(onTap: widget.onTap, child: widget.child);
    return Listener(
      onPointerDown: (_) {
        if (!_pressed) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        decoration: BoxDecoration(
          color: scheme.surfaceBright,
          borderRadius: BorderRadius.circular(radius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(type: MaterialType.transparency, child: content),
      ),
    );
  }
}

/// Строка с набором вариантов. Ячейки одинаковой ширины и высоты, поэтому
/// подписи не скачут от строки к строке, а короткие наборы влезают в один ряд.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.label,
    required this.values,
    required this.current,
    required this.labelOf,
    required this.onPick,
    this.note,
    this.columns,
    this.icon,
  });

  final String label;
  final List<T> values;
  final T current;
  final String Function(T) labelOf;
  final ValueChanged<T> onPick;
  final String? note;
  final int? columns;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = columns ?? values.length.clamp(1, 4);
    return Padding(
      padding: kSettingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Варианты — группа соединённых кнопок M3 Expressive; длинные
          // наборы делим на ряды по [columns].
          for (var start = 0; start < values.length; start += count) ...[
            if (start > 0) const SizedBox(height: 6),
            ConnectedButtonGroup<T>(
              options: [
                for (final value in values.skip(start).take(count))
                  ConnectedOption(value: value, label: labelOf(value)),
              ],
              selected: current,
              onPick: onPick,
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(
              note!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.note,
    this.icon,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? note;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: icon == null
          ? null
          : ExpressiveShapeBadge(
              size: 38,
              lobes: 8,
              depth: 0.07,
              backgroundColor: value
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest,
              child: Icon(
                icon,
                size: 19,
                color: value
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
            ),
      title: Text(
        label,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: note == null
          ? null
          : Text(note!, style: theme.textTheme.bodySmall),
      trailing: Switch(value: value, onChanged: onChanged),
    );
  }
}

class SliderRow extends StatefulWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChangedEnd,
    this.divisions,
    this.note,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double value) display;
  final ValueChanged<double> onChangedEnd;
  final String? note;

  @override
  State<SliderRow> createState() => _SliderRowState();
}

class _SliderRowState extends State<SliderRow> {
  late double _value = widget.value;
  bool _dragging = false;

  @override
  void didUpdateWidget(SliderRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && oldWidget.value != widget.value) {
      _value = widget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: kSettingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.label, style: theme.textTheme.titleMedium),
              ),
              if (kKeyboardTestTheme)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    widget.display(_value),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                )
              else
                Text(
                  widget.display(_value),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
            ],
          ),
          Slider(
            value: _value.clamp(widget.min, widget.max),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            onChanged: (value) => setState(() {
              _dragging = true;
              _value = value;
            }),
            onChangeEnd: (value) {
              _dragging = false;
              widget.onChangedEnd(value);
            },
          ),
          if (widget.note != null)
            Text(
              widget.note!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// Выбор по шкале: одна дорожка с делениями вместо ряда кнопок. Значение
/// меняется перетаскиванием, а выбранная подпись видна справа.
class DiscreteSliderRow<T> extends StatefulWidget {
  const DiscreteSliderRow({
    super.key,
    required this.label,
    required this.values,
    required this.current,
    required this.labelOf,
    required this.onPick,
    this.note,
    this.icon,
  });

  final String label;
  final List<T> values;
  final T current;
  final String Function(T) labelOf;
  final ValueChanged<T> onPick;
  final String? note;
  final IconData? icon;

  @override
  State<DiscreteSliderRow<T>> createState() => _DiscreteSliderRowState<T>();
}

class _DiscreteSliderRowState<T> extends State<DiscreteSliderRow<T>> {
  late double _value = _index.toDouble();

  int get _index {
    final index = widget.values.indexOf(widget.current);
    return index < 0 ? 0 : index;
  }

  @override
  void didUpdateWidget(DiscreteSliderRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current) _value = _index.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final last = (widget.values.length - 1).clamp(1, 100);
    final index = _value.round().clamp(0, widget.values.length - 1);
    return Padding(
      padding: kSettingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 3,
                child: Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AnimatedSwitcher(
                      duration: Motion.of(context).micro(180),
                      child: Container(
                        key: ValueKey(index),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          widget.labelOf(widget.values[index]),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: scheme.primary,
              inactiveTrackColor: scheme.surfaceContainerHighest,
              thumbColor: scheme.primary,
              overlayColor: scheme.primary.withValues(alpha: 0.12),
              activeTickMarkColor: scheme.onPrimary.withValues(alpha: 0.7),
              inactiveTickMarkColor: scheme.onSurfaceVariant.withValues(
                alpha: 0.6,
              ),
            ),
            child: Slider(
              value: _value.clamp(0, last.toDouble()),
              min: 0,
              max: last.toDouble(),
              divisions: last,
              onChanged: (value) => setState(() => _value = value),
              onChangeEnd: (value) =>
                  widget.onPick(widget.values[value.round()]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.labelOf(widget.values.first),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.labelOf(widget.values.last),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (widget.note != null) ...[
            const SizedBox(height: 8),
            Text(
              widget.note!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Палитра акцентов: по пять кругляшей в ряд, как иконки лаунчера.
class AccentRow extends StatelessWidget {
  const AccentRow({
    super.key,
    required this.label,
    required this.current,
    required this.labelOf,
    required this.onPick,
  });

  final String label;
  final AccentColor current;
  final String Function(AccentColor) labelOf;
  final ValueChanged<AccentColor> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: kSettingsRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.colorize_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final width = (constraints.maxWidth - gap * 4) / 5;
              return Wrap(
                spacing: gap,
                runSpacing: 10,
                children: [
                  for (final accent in AccentColor.values)
                    SizedBox(
                      width: width,
                      child: Builder(
                        builder: (_) {
                          final selected = accent == current;
                          final checkColor =
                              ThemeData.estimateBrightnessForColor(
                                    accent.color,
                                  ) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black87;
                          return PressableScale(
                            // Мягкая смена: MaterialApp сам переливает цвета темы.
                            onTap: () {
                              if (!selected) onPick(accent);
                            },
                            child: Column(
                              children: [
                                AnimatedScale(
                                  duration: Motion.of(context).micro(180),
                                  scale: selected ? 1.08 : 1.0,
                                  child: ClipPath(
                                    clipper: CookieClipper(
                                      lobes: selected ? 9 : 16,
                                      depth: selected ? 0.08 : 0.0,
                                    ),
                                    child: Container(
                                      width: 40,
                                      height: 40,
                                      color: accent.color,
                                      alignment: Alignment.center,
                                      child: selected
                                          ? Icon(
                                              Icons.check_rounded,
                                              size: 20,
                                              color: checkColor,
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  labelOf(accent),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: selected
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class LauncherIconRow extends ConsumerWidget {
  const LauncherIconRow({super.key});

  static String assetFor(LauncherIcon icon) => icon.asset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final current = ref.watch(prefsProvider.select((p) => p.launcherIcon));
    final theme = Theme.of(context);

    String name(LauncherIcon icon) => switch (icon) {
      LauncherIcon.defaultIcon => l.paletteBrand,
      LauncherIcon.acid => l.accentAcid,
      LauncherIcon.mono => l.paletteMono,
      LauncherIcon.night => l.themeDark,
      LauncherIcon.sunset => l.accentCoral,
      LauncherIcon.mint => l.accentTeal,
      LauncherIcon.violet => l.accentViolet,
      LauncherIcon.ice => l.accentIce,
      LauncherIcon.amber => l.accentAmber,
      LauncherIcon.forest => l.launcherForest,
    };

    return Padding(
      padding: kSettingsRowPadding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 8.0;
          final width = (constraints.maxWidth - gap * 4) / 5;
          return Wrap(
            spacing: gap,
            runSpacing: 12,
            children: [
              for (final icon in LauncherIcon.values)
                SizedBox(
                  width: width,
                  child: PressableScale(
                    onTap: () => _apply(context, ref, icon),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            // Значок лаунчера квадратный со скруглением, а не
                            // круг: превью должно повторять его форму.
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: icon == current
                                  ? theme.colorScheme.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: Image.asset(
                              icon.asset,
                              width: 50,
                              height: 50,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          name(icon),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _apply(
    BuildContext context,
    WidgetRef ref,
    LauncherIcon icon,
  ) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await MimikoPlatform.setLauncherIcon(icon.component);
    if (!context.mounted) return;
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(l.launcherIconFailed('android'))),
      );
      return;
    }
    await ref.read(prefsProvider.notifier).setLauncherIcon(icon);
    if (!context.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(l.launcherIconApplied)));
  }
}

/// Порядок источников перетаскиванием — по нему цепочка идёт при отказе.
class PriorityTile extends ConsumerWidget {
  const PriorityTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final priority = ref.watch(sourcePriorityProvider);
    final services = ref.read(appServicesProvider);

    return priority.when(
      loading: () => ListTile(title: Text(l.commonLoading)),
      error: (error, _) => ListTile(title: Text(l.dbError('$error'))),
      data: (order) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(
              children: [
                Icon(
                  Icons.swap_vert_circle_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l.settingsPriority,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              l.settingsPriorityNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          _ReorderList(
            order: order,
            labelFor: (id) => _name(context, id),
            roleFor: (id) => _role(context, services.registry.byId(id)),
            onReorder: (next) async {
              await services.db.settingsDao.setPlaybackPriority(next);
              await services.applyPreferences();
              if (context.mounted) ref.invalidate(sourcePriorityProvider);
            },
          ),
        ],
      ),
    );
  }

  static String _name(BuildContext context, SourceId id) => sourceLabel(
    AppLocalizations.of(context),
    id,
    localAsCollection: true,
  );

  static String _role(BuildContext context, MusicSource? source) {
    final l = AppLocalizations.of(context);
    if (source == null) return l.roleAbsent;
    return source.capabilities.canStream ? l.roleStream : l.roleCatalog;
  }
}

class _ReorderList extends StatefulWidget {
  const _ReorderList({
    required this.order,
    required this.labelFor,
    required this.roleFor,
    required this.onReorder,
  });

  final List<SourceId> order;
  final String Function(SourceId) labelFor;
  final String Function(SourceId) roleFor;
  final Future<void> Function(List<SourceId>) onReorder;

  @override
  State<_ReorderList> createState() => _ReorderListState();
}

class _ReorderListState extends State<_ReorderList> {
  late List<SourceId> _items = List.of(widget.order);

  @override
  void didUpdateWidget(_ReorderList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order) _items = List.of(widget.order);
  }

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    itemCount: _items.length,
    onReorderItem: (oldIndex, newIndex) async {
      setState(() {
        final moved = _items.removeAt(oldIndex);
        _items.insert(newIndex, moved);
      });
      await widget.onReorder(List.of(_items));
    },
    // Перетаскивание только за значок слева: когда слушатель стоял на всей
    // строке, палец при прокрутке страницы легко цеплял источник и двигал его.
    itemBuilder: (context, index) {
      final scheme = Theme.of(context).colorScheme;
      final theme = Theme.of(context);
      return Container(
        key: ValueKey(_items[index]),
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              ExpressiveShapeBadge(
                size: 28,
                lobes: 9,
                depth: 0.06,
                backgroundColor: index == 0
                    ? scheme.primaryContainer
                    : scheme.surfaceContainerHighest,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: index == 0
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          title: Text(
            widget.labelFor(_items[index]),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(widget.roleFor(_items[index])),
        ),
      );
    },
  );
}

/// Список исполнителей, которых попросили не рекомендовать: отсюда же их
/// можно вернуть.
class BlockedArtistsTile extends ConsumerWidget {
  const BlockedArtistsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: ArtistBlocklist.instance,
      builder: (context, _) {
        final count = ArtistBlocklist.instance.length;
        final scheme = Theme.of(context).colorScheme;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: ExpressiveShapeBadge(
            size: 38,
            lobes: 8,
            depth: 0.07,
            backgroundColor: count > 0
                ? scheme.errorContainer
                : scheme.surfaceContainerHighest,
            child: Icon(
              Icons.block_rounded,
              size: 19,
              color: count > 0
                  ? scheme.onErrorContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
          title: Text(
            l.settingsBlockedArtists,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(l.settingsBlockedArtistsCount(count)),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Text(
                    '$count',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
          onTap: () => showModalBottomSheet<void>(
            useRootNavigator: true,
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            builder: (_) => const _BlockedArtistsSheet(),
          ),
        );
      },
    );
  }
}

class _BlockedArtistsSheet extends ConsumerWidget {
  const _BlockedArtistsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final db = ref.read(appServicesProvider).db;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(14.0, 22.0);
    return ListenableBuilder(
      listenable: ArtistBlocklist.instance,
      builder: (context, _) {
        final names = ArtistBlocklist.instance.names;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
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
                          lobes: 8,
                          depth: 0.08,
                          spin: false,
                          backgroundColor: scheme.errorContainer,
                          child: Icon(
                            Icons.block_rounded,
                            size: 20,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l.settingsBlockedArtists,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (names.isEmpty)
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                      decoration: BoxDecoration(
                        color: expressiveSheetCardColor(scheme),
                        borderRadius: BorderRadius.circular(outer),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExpressiveShapeBadge(
                            size: 60,
                            lobes: 9,
                            depth: 0.08,
                            spin: false,
                            backgroundColor: scheme.surfaceContainerHigh,
                            child: Icon(
                              Icons.person_off_rounded,
                              size: 26,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            l.settingsBlockedArtistsEmpty,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: names.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => Container(
                          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                          decoration: BoxDecoration(
                            color: expressiveSheetCardColor(scheme),
                            borderRadius: BorderRadius.circular(outer),
                          ),
                          child: Row(
                            children: [
                              ExpressiveShapeBadge(
                                size: 36,
                                lobes: 8,
                                depth: 0.07,
                                spin: false,
                                backgroundColor: scheme.surfaceContainerHigh,
                                child: Icon(
                                  Icons.person_outline_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  names[index],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton.filledTonal(
                                tooltip: l.artistUnblock,
                                style: IconButton.styleFrom(
                                  backgroundColor: scheme.surfaceContainerHigh,
                                  foregroundColor: scheme.onSurface,
                                ),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () => ArtistBlocklist.instance
                                    .unblock(db, names[index]),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class DownloadsTile extends ConsumerWidget {
  const DownloadsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final stats =
        ref.watch(downloadQueueStatsProvider).value ??
        const DownloadQueueStats();
    final summary =
        ref.watch(downloadedFilesSummaryProvider).value ??
        const DownloadedFilesSummary(count: 0, bytes: 0);
    final active = stats.downloading + stats.queued;
    final canPause = stats.downloading > 0 || stats.queued > 0;
    final canResume = stats.paused > 0;

    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: ExpressiveShapeBadge(
            size: 38,
            lobes: 9,
            depth: 0.08,
            backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            child: Icon(
              Icons.download_done_rounded,
              size: 19,
              color: Theme.of(context).colorScheme.onPrimaryContainer,
            ),
          ),
          title: Text(
            l.downloadsSummary(summary.count, humanBytes(l, summary.bytes)),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.downloadsQueueSummary(active, stats.paused)),
              if (stats.skipped > 0) Text(l.downloadsSkipped(stats.skipped)),
            ],
          ),
          trailing: canPause || canResume
              ? IconButton.filledTonal(
                  tooltip: canResume && !canPause
                      ? l.downloadsResume
                      : l.downloadsPause,
                  icon: Icon(
                    canResume && !canPause
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                  ),
                  onPressed: () {
                    final controller = ref.read(
                      downloadControllerProvider.notifier,
                    );
                    if (canResume && !canPause) {
                      unawaited(controller.resumeAll());
                    } else {
                      unawaited(controller.pauseAll());
                    }
                  },
                )
              : null,
        ),
        FutureBuilder<int>(
          future: MimikoPlatform.freeBytes(),
          builder: (context, snapshot) {
            final free = snapshot.data;
            if (free == null || free <= 0) return const SizedBox.shrink();
            return ListTile(
              dense: true,
              leading: const Icon(Icons.sd_storage_rounded, size: 20),
              title: Text(l.downloadsFreeSpace(humanBytes(l, free))),
            );
          },
        ),
      ],
    );
  }
}

class DeleteDownloadsTile extends ConsumerWidget {
  const DeleteDownloadsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final summary = ref.watch(downloadedFilesSummaryProvider).value;
    final stats =
        ref.watch(downloadQueueStatsProvider).value ??
        const DownloadQueueStats();
    final count = summary?.count ?? 0;
    final hasAnything = count > 0 || stats.pending > 0;

    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: ExpressiveShapeBadge(
        size: 38,
        lobes: 8,
        depth: 0.07,
        backgroundColor: hasAnything
            ? scheme.errorContainer
            : scheme.surfaceContainerHighest,
        child: Icon(
          Icons.delete_sweep_rounded,
          size: 19,
          color: hasAnything
              ? scheme.onErrorContainer
              : scheme.onSurfaceVariant,
        ),
      ),
      title: Text(
        l.downloadsDeleteAll,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      enabled: hasAnything,
      textColor: scheme.error,
      onTap: !hasAnything
          ? null
          : () async {
              final confirmed = await showExpressiveConfirmDialog(
                context,
                icon: Icons.delete_sweep_rounded,
                title: l.downloadsDeleteAll,
                message: l.downloadsDeleteAllQuestion,
                cancelLabel: l.commonCancel,
                confirmLabel: l.downloadsDeleteAll,
              );
              if (!confirmed || !context.mounted) return;
              await ref.read(downloadControllerProvider.notifier).removeAll();
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(l.downloadsDeletedAll)));
              }
            },
    );
  }
}

class CacheTile extends ConsumerStatefulWidget {
  const CacheTile({super.key, @visibleForTesting this.tempDirectory});

  /// Переопределение временного каталога для виджет-тестов.
  final Future<Directory> Function()? tempDirectory;

  @override
  ConsumerState<CacheTile> createState() => _CacheTileState();
}

class _CacheTileState extends ConsumerState<CacheTile> {
  int? _bytes;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final dir = await _cacheDir(widget.tempDirectory);
    if (!mounted) return;
    if (dir == null) {
      setState(() => _bytes = 0);
      return;
    }
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } on FileSystemException {
            // Файл мог исчезнуть во время пересчёта.
          }
        }
      }
    } on FileSystemException {
      // Каталог очищен во время чтения — показываем ноль.
    }
    if (mounted) setState(() => _bytes = total);
  }

  static Future<Directory?> _cacheDir([
    Future<Directory> Function()? tempDirectory,
  ]) async {
    try {
      final base = await (tempDirectory?.call() ?? getTemporaryDirectory());
      final dir = Directory('${base.path}/libCachedImageData');
      return await dir.exists() ? dir : null;
    } on Exception {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: ExpressiveShapeBadge(
        size: 38,
        lobes: 9,
        depth: 0.08,
        backgroundColor: scheme.primaryContainer,
        child: Icon(
          Icons.cached_rounded,
          size: 19,
          color: scheme.onPrimaryContainer,
        ),
      ),
      title: Text(
        l.settingsCache,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(_bytes == null ? '—' : humanBytes(l, _bytes!)),
      trailing: FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () async {
          await DefaultCacheManager().emptyCache();
          if (!mounted) return;
          await _measure();
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(l.settingsCacheCleared)));
          }
        },
        child: Text(l.settingsCacheClear),
      ),
    );
  }
}

class DatabaseTile extends ConsumerWidget {
  const DatabaseTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final info = ref.watch(databaseInfoProvider);
    final scheme = Theme.of(context).colorScheme;

    return info.when(
      loading: () => ListTile(title: Text(l.commonLoading)),
      error: (error, _) => ListTile(title: Text(l.dbError('$error'))),
      data: (data) => ExpansionTile(
        leading: ExpressiveShapeBadge(
          size: 38,
          lobes: 8,
          depth: 0.07,
          backgroundColor: scheme.surfaceContainerHighest,
          child: Icon(Icons.storage_rounded, size: 19, color: scheme.primary),
        ),
        title: Text(
          l.settingsSchema(data.schemaVersion),
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          l.settingsRows(
            data.rows.values.fold<int>(0, (sum, value) => sum + value),
          ),
        ),
        children: [
          for (final entry in data.rows.entries)
            ListTile(
              dense: true,
              title: Text(entry.key),
              trailing: Text('${entry.value}'),
            ),
        ],
      ),
    );
  }
}
