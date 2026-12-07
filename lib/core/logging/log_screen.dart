import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_motion.dart';
import '../../widgets/expressive_cards.dart';
import '../../widgets/select_pill.dart';
import 'app_logger.dart';

enum _LogFilter { all, warn, error }

/// Экран встроенного буфера логов: фильтрация по важности, копирование и очистка.
class LogScreen extends StatefulWidget {
  const LogScreen({super.key});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  _LogFilter _filter = _LogFilter.all;

  Future<void> _copyAll(
    BuildContext context,
    List<String> lines,
    String copiedText,
  ) async {
    if (lines.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(copiedText)));
  }

  @override
  Widget build(BuildContext context) {
    final l = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final outer = Motion.of(context).prefs.corner.radius.clamp(12.0, 20.0);

    final titleText = l?.settingsLogs ?? 'Журнал событий';
    final emptyText = l?.logsEmpty ?? 'Пока пусто';
    final filteredEmptyText = l?.logsEmptyFiltered ?? 'Нет записей по фильтру';
    final clearTooltip = l?.logsClearTooltip ?? 'Очистить';
    final copyTooltip = l?.logsCopyAll ?? 'Скопировать';
    final copiedText = l?.logsCopied ?? 'Логи скопированы';
    final allLabel = l?.filterAll ?? 'Все';
    final warnLabel = l?.logsFilterWarn ?? 'Предупреждения';
    final errorLabel = l?.logsFilterError ?? 'Ошибки';

    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<void>(
          stream: AppLogger.instance.changes,
          builder: (context, _) {
            final rawLines = AppLogger.instance.lines;
            final entries = [
              for (var i = rawLines.length - 1; i >= 0; i--)
                _ParsedLog.parse(rawLines[i]),
            ];
            final warnCount = entries.where((e) => e.level == 'W').length;
            final errorCount = entries.where((e) => e.level == 'E').length;
            final shown = switch (_filter) {
              _LogFilter.all => entries,
              _LogFilter.warn => [
                for (final e in entries)
                  if (e.level == 'W' || e.level == 'E') e,
              ],
              _LogFilter.error => [
                for (final e in entries)
                  if (e.level == 'E') e,
              ],
            };

            return Column(
              children: [
                SizedBox(
                  height: 56,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        const ExpressiveBackButton(),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            titleText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (rawLines.isNotEmpty) ...[
                          IconButton(
                            tooltip: copyTooltip,
                            style: IconButton.styleFrom(
                              backgroundColor: scheme.surfaceContainerHigh,
                              foregroundColor: scheme.onSurface,
                              fixedSize: const Size.square(40),
                              minimumSize: const Size.square(40),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () =>
                                unawaited(_copyAll(context, rawLines, copiedText)),
                            icon: const Icon(Icons.content_copy_rounded, size: 19),
                          ),
                          const SizedBox(width: 6),
                        ],
                        IconButton(
                          tooltip: clearTooltip,
                          style: IconButton.styleFrom(
                            backgroundColor: scheme.surfaceContainerHigh,
                            foregroundColor: scheme.onSurface,
                            fixedSize: const Size.square(40),
                            minimumSize: const Size.square(40),
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: () => AppLogger.instance.clear(),
                          icon: const Icon(Icons.delete_outline, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
                if (rawLines.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectPillStrip(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      pills: [
                        SelectPill(
                          label: '$allLabel · ${entries.length}',
                          selected: _filter == _LogFilter.all,
                          onTap: () =>
                              setState(() => _filter = _LogFilter.all),
                        ),
                        SelectPill(
                          label: '$warnLabel · $warnCount',
                          selected: _filter == _LogFilter.warn,
                          onTap: () =>
                              setState(() => _filter = _LogFilter.warn),
                        ),
                        SelectPill(
                          label: '$errorLabel · $errorCount',
                          selected: _filter == _LogFilter.error,
                          onTap: () =>
                              setState(() => _filter = _LogFilter.error),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: rawLines.isEmpty
                      ? _LogEmptyState(
                          icon: Icons.terminal_rounded,
                          text: emptyText,
                        )
                      : shown.isEmpty
                      ? _LogEmptyState(
                          icon: Icons.filter_alt_off_rounded,
                          text: filteredEmptyText,
                        )
                      : ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            2,
                            16,
                            20 + MediaQuery.paddingOf(context).bottom,
                          ),
                          itemCount: shown.length,
                          itemBuilder: (context, index) => _LogEntryCard(
                            entry: shown[index],
                            radius: outer,
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ParsedLog {
  const _ParsedLog({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final String? timestamp;
  final String level;
  final String message;

  static final RegExp _pattern = RegExp(
    r'^(\d{2}:\d{2}:\d{2}\.\d{3})\s+([IWE])\s+(.*)$',
    dotAll: true,
  );

  static _ParsedLog parse(String raw) {
    final match = _pattern.firstMatch(raw);
    if (match == null) {
      return _ParsedLog(timestamp: null, level: 'I', message: raw);
    }
    return _ParsedLog(
      timestamp: match.group(1),
      level: match.group(2) ?? 'I',
      message: match.group(3) ?? '',
    );
  }
}

class _LogEntryCard extends StatelessWidget {
  const _LogEntryCard({required this.entry, required this.radius});

  final _ParsedLog entry;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (badgeBg, badgeFg) = switch (entry.level) {
      'E' => (scheme.errorContainer, scheme.onErrorContainer),
      'W' => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      _ => (scheme.primaryContainer, scheme.onPrimaryContainer),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: expressiveCardColor(scheme),
        borderRadius: BorderRadius.circular(radius),
        border: entry.level == 'E'
            ? Border.all(color: scheme.error.withValues(alpha: 0.35))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  entry.level,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: badgeFg,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              if (entry.timestamp != null) ...[
                const SizedBox(width: 8),
                Text(
                  entry.timestamp!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFamily: 'monospace',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            entry.message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _LogEmptyState extends StatelessWidget {
  const _LogEmptyState({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpressiveShapeBadge(
              size: 72,
              lobes: 9,
              depth: 0.08,
              spin: false,
              backgroundColor: scheme.surfaceContainerHigh,
              child: Icon(icon, size: 32, color: scheme.primary),
            ),
            const SizedBox(height: 14),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
