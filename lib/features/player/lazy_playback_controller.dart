import 'dart:async';

import 'playback_controller.dart';
import 'player_snapshot.dart';

/// Прокси-контроллер для мгновенного старта UI: позволяет вызвать `runApp`
/// не дожидаясь `AudioService.init(...)`, а затем прозрачно подключает
/// реальный [PlaybackController] и воспроизводит накопившиеся команды.
final class LazyPlaybackController implements PlaybackController {
  PlaybackController? _target;
  PlayerSnapshot _last = const PlayerSnapshot();
  StreamSubscription<PlayerSnapshot>? _sub;
  final StreamController<PlayerSnapshot> _snapshots =
      StreamController<PlayerSnapshot>.broadcast();
  final List<Future<void> Function(PlaybackController controller)> _pending =
      [];

  bool get isAttached => _target != null;

  /// Подключает реальный контроллер после завершения `AudioService.init`.
  void attach(PlaybackController target) {
    if (_target != null) return;
    _target = target;
    _last = target.snapshot;
    if (!_snapshots.isClosed) {
      _snapshots.add(_last);
    }
    _sub = target.snapshots.listen((snap) {
      _last = snap;
      if (!_snapshots.isClosed) {
        _snapshots.add(snap);
      }
    });
    if (_pending.isNotEmpty) {
      final queue = List<Future<void> Function(PlaybackController)>.of(
        _pending,
      );
      _pending.clear();
      unawaited(_drain(target, queue));
    }
  }

  Future<void> _drain(
    PlaybackController target,
    List<Future<void> Function(PlaybackController)> actions,
  ) async {
    for (final action in actions) {
      try {
        await action(target);
      } on Object {
        // Ошибки отложенной команды не должны ронять цепочку остальных.
      }
    }
  }

  Future<void> _run(
    Future<void> Function(PlaybackController controller) action,
  ) {
    final target = _target;
    if (target != null) return action(target);
    final completer = Completer<void>();
    _pending.add((controller) async {
      try {
        await action(controller);
        if (!completer.isCompleted) completer.complete();
      } on Object catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  @override
  Stream<PlayerSnapshot> get snapshots async* {
    yield _last;
    yield* _snapshots.stream;
  }

  @override
  PlayerSnapshot get snapshot => _target?.snapshot ?? _last;

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) => _run(
    (c) => c.playQueue(
      localTrackIds,
      startIndex: startIndex,
      sourceHint: sourceHint,
    ),
  );

  @override
  Future<void> togglePlay() => _run((c) => c.togglePlay());

  @override
  Future<void> seek(Duration position) => _run((c) => c.seek(position));

  @override
  Future<void> skipNext() => _run((c) => c.skipNext());

  @override
  Future<void> skipPrevious() => _run((c) => c.skipPrevious());

  @override
  Future<void> skipToIndex(int displayIndex) =>
      _run((c) => c.skipToIndex(displayIndex));

  @override
  Future<void> setRepeat(PlaybackRepeat value) => _run((c) => c.setRepeat(value));

  @override
  Future<void> setShuffle(PlaybackShuffle value) =>
      _run((c) => c.setShuffle(value));

  @override
  Future<void> stop() => _run((c) => c.stop());

  @override
  Future<void> sleepAfter(Duration? delay) => _run((c) => c.sleepAfter(delay));

  @override
  Future<void> enqueue(String localTrackId) =>
      _run((c) => c.enqueue(localTrackId));

  @override
  Future<void> playNext(String localTrackId) =>
      _run((c) => c.playNext(localTrackId));

  @override
  Future<void> refreshLikedState() => _run((c) => c.refreshLikedState());

  @override
  Future<void> dropCurrent() => _run((c) => c.dropCurrent());

  @override
  Future<void> loadMoreRadio() => _run((c) => c.loadMoreRadio());

  Future<void> dispose() async {
    await _sub?.cancel();
    await _snapshots.close();
  }
}
