import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/core/sources/source_id.dart';
import 'package:phoneyandex/features/player/lazy_playback_controller.dart';
import 'package:phoneyandex/features/player/playback_controller.dart';
import 'package:phoneyandex/features/player/player_snapshot.dart';

class _MockPlaybackController implements PlaybackController {
  _MockPlaybackController(this._snapshot);

  final _stream = StreamController<PlayerSnapshot>.broadcast();
  PlayerSnapshot _snapshot;
  final List<String> calls = [];

  @override
  Stream<PlayerSnapshot> get snapshots => _stream.stream;

  @override
  PlayerSnapshot get snapshot => _snapshot;

  void emit(PlayerSnapshot next) {
    _snapshot = next;
    _stream.add(next);
  }

  Future<void> dispose() => _stream.close();

  @override
  Future<void> togglePlay() async => calls.add('togglePlay');

  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek:${position.inSeconds}');

  @override
  Future<void> playQueue(
    List<String> localTrackIds, {
    int startIndex = 0,
    Map<String, Object?>? sourceHint,
  }) async => calls.add('playQueue:${localTrackIds.length}');

  @override
  Future<void> skipNext() async => calls.add('skipNext');

  @override
  Future<void> skipPrevious() async => calls.add('skipPrevious');

  @override
  Future<void> skipToIndex(int displayIndex) async {}

  @override
  Future<void> setRepeat(PlaybackRepeat value) async {}

  @override
  Future<void> setShuffle(PlaybackShuffle value) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> sleepAfter(Duration? delay) async {}

  @override
  Future<void> enqueue(String localTrackId) async {}

  @override
  Future<void> playNext(String localTrackId) async {}

  @override
  Future<void> refreshLikedState() async {}

  @override
  Future<void> dropCurrent() async {}

  @override
  Future<void> loadMoreRadio() async {}
}

void main() {
  test(
    'LazyPlaybackController буферизует команды до attach и пробрасывает snapshots',
    () async {
      final lazy = LazyPlaybackController();
      addTearDown(lazy.dispose);

      final seen = <PlayerSnapshot>[];
      final sub = lazy.snapshots.listen(seen.add);
      addTearDown(sub.cancel);

      // Команды до attach не падают и выполняются по порядку после привязки.
      final f1 = lazy.togglePlay();
      final f2 = lazy.seek(const Duration(seconds: 42));

      final initial = const PlayerSnapshot(
        current: NowPlaying(
          localTrackId: 't1',
          title: 'Трек',
          artist: 'Артист',
        ),
        queue: ['t1'],
        index: 0,
        playing: false,
        duration: Duration(minutes: 2),
        position: Duration(seconds: 10),
        usedSource: SourceId.local,
      );
      final mock = _MockPlaybackController(initial);
      addTearDown(mock.dispose);

      lazy.attach(mock);
      await Future.wait([f1, f2]);

      expect(lazy.isAttached, isTrue);
      expect(mock.calls, ['togglePlay', 'seek:42']);
      expect(lazy.snapshot.current?.localTrackId, 't1');

      mock.emit(initial.copyWith(playing: true));
      await Future<void>.delayed(Duration.zero);

      expect(seen.any((s) => s.current?.localTrackId == 't1' && !s.playing), isTrue);
      expect(seen.any((s) => s.playing), isTrue);
    },
  );

  test(
    'dispose до attach завершает отложенные команды и игнорирует поздний attach',
    () async {
      final lazy = LazyPlaybackController();
      final pending = lazy.togglePlay();

      await lazy.dispose();
      await expectLater(pending, completes);

      final mock = _MockPlaybackController(const PlayerSnapshot());
      addTearDown(mock.dispose);
      lazy.attach(mock);
      await lazy.skipNext();

      expect(lazy.isAttached, isFalse);
      expect(mock.calls, isEmpty);
    },
  );
}
