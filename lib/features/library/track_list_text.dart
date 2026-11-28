import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/db/daos/library_dao.dart';
import '../../core/sources/source_dto.dart';
import '../../l10n/app_localizations.dart';

/// Список треков текстом: по строке «Исполнитель — Название».
String formatTrackList(Iterable<({String artist, String title})> items) =>
    items
        .map(
          (item) => item.artist.trim().isEmpty
              ? item.title
              : '${item.artist.trim()} — ${item.title}',
        )
        .join('\n');

/// Список строк коллекции текстом: по строке «Исполнитель — Название».
String trackListText(List<CollectionRow> rows) => formatTrackList([
  for (final row in rows) (artist: row.artist, title: row.title),
]);

/// Список треков альбома/каталога текстом: совместим с импортом списков.
String remoteTrackListText(List<SourceTrack> tracks) => formatTrackList([
  for (final track in tracks)
    (artist: track.artists.join(', '), title: track.title),
]);

Future<void> _copyFormatted(
  BuildContext context,
  String text,
  int count,
) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  messenger.showSnackBar(
    SnackBar(content: Text(l.trackListCopied(count))),
  );
}

/// Копирует список треков коллекции или плейлиста в буфер обмена.
Future<void> copyTrackList(
  BuildContext context,
  List<CollectionRow> rows,
) => _copyFormatted(context, trackListText(rows), rows.length);

/// Копирует список треков альбома или каталога в буфер обмена.
Future<void> copyRemoteTrackList(
  BuildContext context,
  List<SourceTrack> tracks,
) => _copyFormatted(context, remoteTrackListText(tracks), tracks.length);
