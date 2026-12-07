import 'package:drift/drift.dart';

import '../../sources/stream_target.dart';
import '../../sources/source_id.dart';
import '../database.dart';

class HistoryDao {
  HistoryDao(this._db);

  final AppDatabase _db;

  /// Пишем локально всегда, даже без сети: история нужна и для вытеснения
  /// офлайна, и для «давно не слушанного».
  Future<void> record({
    required String localTrackId,
    required SourceId source,
    required Quality quality,
    required Duration played,
    required bool completed,
    String? skipReason,
    String? eventJson,
    bool inStats = true,
  }) => _db
      .into(_db.history)
      .insert(
        HistoryCompanion.insert(
          localTrackId: localTrackId,
          playedMs: Value(played.inMilliseconds),
          completed: Value(completed),
          source: source.wire,
          quality: Value(quality.wire),
          skipReason: Value(skipReason),
          eventJson: Value(eventJson),
          inStats: Value(inStats),
        ),
      );

  Future<DateTime?> lastPlayedAt(String localTrackId) async {
    final row =
        await (_db.select(_db.history)
              ..where((t) => t.localTrackId.equals(localTrackId))
              ..orderBy([(t) => OrderingTerm.desc(t.playedAt)])
              ..limit(1))
            .getSingleOrNull();
    return row?.playedAt;
  }

  /// Треки, которые уже звучали или были пропущены вручную: волна не
  /// предлагает их снова сразу после запуска. Группируем по `local_track_id`,
  /// чтобы частые повторы одного трека не вытесняли остальные из [limit].
  Future<Set<String>> recentlyHeardIds({
    int limit = 150,
    int minPlayedMs = 20000,
  }) async {
    final rows = await _db.customSelect(
      '''
      SELECT local_track_id, MAX(played_at) AS last_at
      FROM history
      WHERE completed = 1 OR played_ms >= ? OR skip_reason = 'manual'
      GROUP BY local_track_id
      ORDER BY last_at DESC
      LIMIT ?
      ''',
      variables: [Variable<int>(minPlayedMs), Variable<int>(limit)],
      readsFrom: {_db.history},
    ).get();
    return {for (final row in rows) row.read<String>('local_track_id')};
  }

  /// Последние события прослушивания для локального обучения волны
  /// (отбор затравок SoundCloud и исключение быстрых пропусков).
  Future<List<WaveHistorySignal>> recentWaveSignals({int limit = 80}) async {
    final rows =
        await (_db.select(_db.history)
              ..orderBy([(t) => OrderingTerm.desc(t.playedAt)])
              ..limit(limit))
            .get();
    return [
      for (final row in rows)
        WaveHistorySignal(
          localTrackId: row.localTrackId,
          source: row.source,
          playedMs: row.playedMs,
          completed: row.completed,
          skipReason: row.skipReason,
        ),
    ];
  }

  Future<List<HistoryData>> recent({int limit = 100}) =>
      (_db.select(_db.history)
            ..orderBy([(t) => OrderingTerm.desc(t.playedAt)])
            ..limit(limit))
          .get();
}

/// Запись об одном прослушивании для алгоритмов подбора волны.
final class WaveHistorySignal {
  const WaveHistorySignal({
    required this.localTrackId,
    required this.source,
    required this.playedMs,
    required this.completed,
    this.skipReason,
  });

  final String localTrackId;
  final String source;
  final int playedMs;
  final bool completed;
  final String? skipReason;
}
