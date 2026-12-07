import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../core/sources/source_id.dart';
import '../../sources/soundcloud/soundcloud_source.dart';
import 'track_list_importer.dart';
import '../../widgets/expressive_cards.dart';
import '../../widgets/wavy_slider.dart';

/// [byLink] — отдельный перенос по ссылке на открытый плейлист: только
/// поле ссылки, без списка строк.
Future<TrackListImportResult?> showTrackListImportSheet(
  BuildContext context, {
  bool byLink = false,
  String? initialLink,
}) => showModalBottomSheet<TrackListImportResult>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  useRootNavigator: true,
  showDragHandle: true,
  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
  builder: (_) => _TrackListSheet(byLink: byLink, initialLink: initialLink),
);

class _TrackListSheet extends ConsumerStatefulWidget {
  const _TrackListSheet({required this.byLink, this.initialLink});

  final bool byLink;
  final String? initialLink;

  @override
  ConsumerState<_TrackListSheet> createState() => _TrackListSheetState();
}

class _TrackListSheetState extends ConsumerState<_TrackListSheet> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _lines = TextEditingController();
  final TextEditingController _link = TextEditingController();
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _link.text = initial;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _title.dispose();
    _lines.dispose();
    _link.dispose();
    super.dispose();
  }

  void _finishImport(
    TrackListImportResult result,
    AppLocalizations l,
    ScaffoldMessengerState messenger,
  ) {
    ref.invalidate(playlistsProvider);
    Navigator.of(context).pop(result);
    messenger.showSnackBar(
      SnackBar(content: Text(l.importDone(result.matched, result.skipped, 1))),
    );
  }

  Future<void> _run() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_busy) return;
    final services = ref.read(appServicesProvider);
    final yandex = ref.read(yandexSourceProvider);
    final rawSc = services.registry.byId(SourceId.soundcloud);
    final soundCloud = rawSc is SoundCloudSource ? rawSc : null;
    final yandexReady = yandex != null && yandex.auth.isReady;
    final importer = TrackListImporter(
      yandex: yandexReady ? yandex : null,
      soundCloud: soundCloud,
      db: services.db,
    );

    if (widget.byLink) {
      final rawLink = _link.text.trim();
      if (rawLink.isEmpty) {
        setState(() => _error = l.importLinkEmpty);
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
        _done = 0;
        _total = 0;
      });
      try {
        final outcome = await importer.importLink(
          rawLink,
          isCancelled: () => _disposed || !mounted,
          onProgress: (done, total) {
            if (mounted) {
              setState(() {
                _done = done;
                _total = total;
              });
            }
          },
        );
        if (!mounted) return;
        switch (outcome) {
          case LinkImportInvalid():
            setState(() {
              _busy = false;
              _error = l.importLinkFailed;
            });
          case LinkImportNoSources():
            setState(() {
              _busy = false;
              _error = l.importYandexRequired;
            });
          case LinkImportOpenYandex(:final playlistId):
            Navigator.of(context).pop(
              TrackListImportResult(
                matched: 0,
                skipped: 0,
                playlistId: playlistId,
              ),
            );
          case LinkImportCompleted(:final result):
            _finishImport(result, l, messenger);
        }
      } on Object {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = l.importFailed;
          });
        }
      }
      return;
    }

    if (_lines.text.trim().isEmpty) {
      setState(() => _error = l.importListEmpty);
      return;
    }
    if (!yandexReady && soundCloud == null) {
      setState(() => _error = l.importYandexRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _done = 0;
      _total = 0;
    });
    try {
      final result = await importer.import(
        title: _title.text,
        text: _lines.text,
        isCancelled: () => _disposed || !mounted,
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      _finishImport(result, l, messenger);
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = l.importFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final byLink = widget.byLink;
    InputDecoration field(String label, {String? hint, Widget? prefix}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: prefix,
          alignLabelWithHint: true,
          filled: true,
          fillColor: expressiveSheetCardColor(scheme),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
        );
    final content = Column(
      mainAxisSize: byLink ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ExpressiveShapeBadge(
              size: 42,
              lobes: 9,
              depth: 0.08,
              spin: false,
              backgroundColor: scheme.primaryContainer,
              child: Icon(
                byLink
                    ? Icons.link_rounded
                    : Icons.format_list_bulleted_rounded,
                size: 20,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                byLink ? l.importLinkTitle : l.importList,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (byLink)
          TextField(
            controller: _link,
            autofocus: true,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _run(),
            decoration: field(
              l.importLinkLabel,
              hint: l.importLinkHint,
              prefix: const Icon(Icons.link_rounded),
            ),
          )
        else ...[
          TextField(
            controller: _title,
            textInputAction: TextInputAction.next,
            decoration: field(l.importListTitle),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: TextField(
              controller: _lines,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              decoration: field(l.importListLines, hint: l.importListHint),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          byLink ? l.importLinkNote : l.importListFormat,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (_busy) ...[
          const SizedBox(height: 10),
          WavyProgress(
            value: _total == 0 ? 0 : _done / _total,
            playing: true,
            height: 12,
            stroke: 4,
            amplitude: 2.5,
          ),
          if (_total > 0) ...[
            const SizedBox(height: 6),
            Text(
              l.importMatched(_done, (_total - _done).clamp(0, _total)),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy ? null : _run,
          icon: const Icon(Icons.playlist_add_check_rounded),
          label: Text(l.importListAction),
        ),
      ],
    );
    final padding = EdgeInsets.fromLTRB(
      20,
      0,
      20,
      20 + MediaQuery.viewInsetsOf(context).bottom,
    );
    // По ссылке лист по высоте содержимого, список — почти на весь экран.
    return byLink
        ? Padding(padding: padding, child: content)
        : FractionallySizedBox(
            heightFactor: 0.92,
            child: Padding(padding: padding, child: content),
          );
  }
}
