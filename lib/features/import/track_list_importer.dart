import '../../core/db/database.dart';
import '../../core/sources/cross_source.dart';
import '../../core/sources/source_dto.dart';
import '../../core/sources/source_id.dart';
import '../../sources/soundcloud/soundcloud_source.dart';
import '../../sources/yandex/yandex_source.dart';
import 'playlist_link_fetcher.dart';

/// Перенос списка «Исполнитель — Название» из любого сервиса: строки сначала
/// ищутся в Яндексе, а если трека там нет (или аккаунт не подключён) —
/// автоматически подбираются в SoundCloud и складываются в локальный плейлист.
final class TrackListImporter {
  const TrackListImporter({
    required this.yandex,
    required this.db,
    this.soundCloud,
  });

  final YandexSource? yandex;
  final SoundCloudSource? soundCloud;
  final AppDatabase db;

  Future<LinkImportOutcome> importLink(
    String rawLink, {
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
    PlaylistLinkFetcher? fetcher,
  }) async {
    final ownsFetcher = fetcher == null;
    final linkFetcher =
        fetcher ?? PlaylistLinkFetcher(soundCloud: soundCloud);
    PlaylistLinkResult? found;
    try {
      found = await linkFetcher.fetch(rawLink);
    } on Object {
      found = null;
    } finally {
      if (ownsFetcher) linkFetcher.dispose();
    }
    if (isCancelled?.call() ?? false) {
      return const LinkImportCompleted(
        TrackListImportResult(matched: 0, skipped: 0, playlistId: null),
      );
    }
    switch (found) {
      case PlaylistLinkYandex(:final remotePlaylistId):
        return LinkImportOpenYandex('yandex:$remotePlaylistId');
      case PlaylistLinkRows(:final title, :final rows):
        if (rows.isEmpty) return const LinkImportInvalid();
        final y = yandex;
        final yandexReady = y != null && y.auth.isReady;
        if (!yandexReady && soundCloud == null) {
          return const LinkImportNoSources();
        }
        final result = await import(
          title: title,
          text: rows.join('\n'),
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        return LinkImportCompleted(result);
      case null:
        return const LinkImportInvalid();
    }
  }

  Future<TrackListImportResult> import({
    required String title,
    required String text,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final rows = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ].take(300).toList();
    if (rows.isEmpty || (isCancelled?.call() ?? false)) {
      return const TrackListImportResult(
        matched: 0,
        skipped: 0,
        playlistId: null,
      );
    }

    var matched = 0;
    var skipped = 0;
    final entries =
        <({String localTrackId, String sourceId, String remoteId})>[];
    final cache = <String, SourceTrack?>{};
    for (var i = 0; i < rows.length; i++) {
      if (isCancelled?.call() ?? false) {
        return TrackListImportResult(
          matched: matched,
          skipped: skipped,
          playlistId: null,
        );
      }
      onProgress?.call(i, rows.length);
      final normalizedLine = rows[i].replaceAll('\u00A0', ' ');
      final parts = normalizedLine.split(RegExp(r'\s+[-–—]\s+|\t+'));
      if (parts.length < 2) {
        skipped++;
        continue;
      }
      final artistRaw = parts.first.trim();
      final trackTitle = parts.sublist(1).join(' - ').trim();
      if (artistRaw.isEmpty || trackTitle.isEmpty) {
        skipped++;
        continue;
      }
      final key = '$artistRaw|$trackTitle'.toLowerCase();
      final cached = cache.containsKey(key);
      var found = cache[key];
      if (!cached) {
        found = await _findBestTrack(
          artistRaw: artistRaw,
          trackTitle: trackTitle,
        );
        cache[key] = found;
      }
      if (isCancelled?.call() ?? false) {
        return TrackListImportResult(
          matched: matched,
          skipped: skipped,
          playlistId: null,
        );
      }
      if (found == null) {
        skipped++;
        continue;
      }
      final ingested = await db.tracksDao.ingest(found);
      entries.add((
        localTrackId: ingested.localTrackId,
        sourceId: found.ref.source.wire,
        remoteId: found.ref.remoteId,
      ));
      matched++;
    }
    if (entries.isEmpty || (isCancelled?.call() ?? false)) {
      onProgress?.call(rows.length, rows.length);
      return TrackListImportResult(
        matched: matched,
        skipped: skipped,
        playlistId: null,
      );
    }

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final playlistId = 'pl_list_$stamp';
    await db.libraryDao.ensurePlaylistShell(
      id: playlistId,
      source: SourceId.local,
      remotePlaylistId: 'list:$stamp',
      title: title.trim().isEmpty ? 'Импорт' : title.trim(),
      kind: 'imported',
      totalTracks: entries.length,
    );
    await db.libraryDao.clearPlaylistTracks(playlistId);
    await db.libraryDao.appendPlaylistTracks(playlistId, entries);
    onProgress?.call(rows.length, rows.length);
    return TrackListImportResult(
      matched: matched,
      skipped: skipped,
      playlistId: playlistId,
    );
  }

  Future<SourceTrack?> _findBestTrack({
    required String artistRaw,
    required String trackTitle,
  }) async {
    final artistCandidates = _splitArtists(artistRaw);
    final primaryArtist = artistCandidates.isEmpty
        ? artistRaw
        : artistCandidates.first;
    final cleanTitle = crossSourceQuery(trackTitle, artistCandidates);

    final y = yandex;
    if (y != null && y.auth.isReady) {
      final direct = await _searchYandex(
        y,
        query: '$artistRaw $trackTitle',
        title: trackTitle,
        artists: artistCandidates,
      );
      if (direct != null) return direct;
      if (artistCandidates.length > 1 || cleanTitle != trackTitle) {
        final fallback = await _searchYandex(
          y,
          query: '$primaryArtist $cleanTitle',
          title: trackTitle,
          artists: artistCandidates,
        );
        if (fallback != null) return fallback;
      }
    }

    final sc = soundCloud;
    if (sc != null) {
      final scDirect = await _searchSoundCloud(
        sc,
        query: '$artistRaw $trackTitle',
        title: trackTitle,
        artists: artistCandidates,
      );
      if (scDirect != null) return scDirect;
      if (artistCandidates.length > 1 || cleanTitle != trackTitle) {
        final scFallback = await _searchSoundCloud(
          sc,
          query: '$primaryArtist $cleanTitle',
          title: trackTitle,
          artists: artistCandidates,
        );
        if (scFallback != null) return scFallback;
      }
    }
    return null;
  }

  Future<SourceTrack?> _searchYandex(
    YandexSource y, {
    required String query,
    required String title,
    required List<String> artists,
  }) async {
    try {
      final result = await y.search(query, pageSize: 12);
      return pickCrossSourceMatch(
        result.tracks,
        title: title,
        artists: artists,
        duration: Duration.zero,
      );
    } on Object {
      return null;
    }
  }

  Future<SourceTrack?> _searchSoundCloud(
    SoundCloudSource sc, {
    required String query,
    required String title,
    required List<String> artists,
  }) async {
    try {
      final result = await sc.search(query, pageSize: 12);
      final strict = pickCrossSourceMatch(
        result.tracks,
        title: title,
        artists: artists,
        duration: Duration.zero,
      );
      if (strict != null) return strict;

      // На SoundCloud автор часто вписан прямо в название («Artist - Title»),
      // а поле исполнителя занимает имя загрузившего канала.
      final cleanTitle = normalizeMatchText(title);
      final artistKeys = [
        for (final a in artists)
          if (normalizeMatchText(a) case final k when k.length >= 2) k,
      ];
      if (cleanTitle.length < 3 || artistKeys.isEmpty) return null;
      for (final candidate in result.tracks) {
        final candTitle = normalizeMatchText(candidate.title);
        final candArtists = [
          for (final a in candidate.artists) normalizeMatchText(a),
        ].join(' ');
        final haystack = '$candTitle $candArtists';
        final hasTitle = candTitle.contains(cleanTitle) ||
            cleanTitle.contains(candTitle);
        final hasArtist = artistKeys.any(
          (k) => RegExp(r'(?:^|\s)' + RegExp.escape(k) + r'(?:$|\s)')
              .hasMatch(haystack),
        );
        if (hasTitle && hasArtist) return candidate;
      }
      return null;
    } on Object {
      return null;
    }
  }

  static List<String> _splitArtists(String raw) {
    final list = <String>[raw.trim()];
    for (final part in raw.split(
      RegExp(r'\s*(?:,|&|;|feat\.?|ft\.?|×)\s*', caseSensitive: false),
    )) {
      final cleaned = part.trim();
      if (cleaned.isNotEmpty && !list.contains(cleaned)) {
        list.add(cleaned);
      }
    }
    return list;
  }
}

final class TrackListImportResult {
  const TrackListImportResult({
    required this.matched,
    required this.skipped,
    required this.playlistId,
  });

  final int matched;
  final int skipped;
  final String? playlistId;
}

/// Результат переноса публичного плейлиста по ссылке.
sealed class LinkImportOutcome {
  const LinkImportOutcome();
}

final class LinkImportInvalid extends LinkImportOutcome {
  const LinkImportInvalid();
}

final class LinkImportNoSources extends LinkImportOutcome {
  const LinkImportNoSources();
}

final class LinkImportOpenYandex extends LinkImportOutcome {
  const LinkImportOpenYandex(this.playlistId);

  final String playlistId;
}

final class LinkImportCompleted extends LinkImportOutcome {
  const LinkImportCompleted(this.result);

  final TrackListImportResult result;
}
