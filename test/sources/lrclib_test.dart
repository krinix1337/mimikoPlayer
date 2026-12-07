import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/sources/lyrics/lrclib.dart';

void main() {
  test('LRC: метки времени и текст строки', () {
    final lyrics = LrcLib.parse({
      'syncedLyrics': '''
[00:12.30]Первая строка
[00:16.80]Вторая строка
[01:02.50]Припев''',
      'plainLyrics': 'Первая строка\nВторая строка\nПрипев',
    });

    expect(lyrics.synced, isTrue);
    expect(lyrics.lines.length, 3);
    expect(
      lyrics.lines.first.start,
      const Duration(seconds: 12, milliseconds: 300),
    );
    expect(
      lyrics.lines[1].start,
      const Duration(seconds: 16, milliseconds: 800),
    );
    expect(lyrics.lines.last.text, 'Припев');
  });

  test('LRC: конец строки = начало следующей, у последней — запас', () {
    final lyrics = LrcLib.parse({
      'syncedLyrics': '[00:10.00]раз\n[00:14.00]два',
    });

    expect(lyrics.lines.first.end, const Duration(seconds: 14));
    expect(
      lyrics.lines.last.end - lyrics.lines.last.start,
      const Duration(seconds: 6),
    );
  });

  test(
    'LRC: несколько меток на одной строке дают отдельную строку на каждую',
    () {
      final lyrics = LrcLib.parse({
        'syncedLyrics': '[00:10.00][00:40.00]повтор припева',
      });

      expect(lyrics.lines.length, 2);
      expect(lyrics.lines.first.start, const Duration(seconds: 10));
      expect(lyrics.lines.last.start, const Duration(seconds: 40));
      expect(
        lyrics.lines.every((line) => line.text == 'повтор припева'),
        isTrue,
      );
    },
  );

  test('активная строка и прогресс внутри неё', () {
    final lyrics = LrcLib.parse({
      'syncedLyrics': '[00:10.00]раз\n[00:20.00]два',
    });

    expect(lyrics.lineAt(const Duration(seconds: 5)), 0);
    expect(lyrics.lineAt(const Duration(seconds: 11)), 0);
    expect(lyrics.lineAt(const Duration(seconds: 25)), 1);
    expect(lyrics.lines.first.progressAt(const Duration(seconds: 15)), 0.5);
    expect(lyrics.lines.first.progressAt(const Duration(seconds: 9)), 0);
  });

  test(
    'без таймкодов остаётся обычный текст, и он не считается синхронным',
    () {
      final lyrics = LrcLib.parse({
        'plainLyrics': 'просто\nтекст\nбез времени',
      });

      expect(lyrics.synced, isFalse);
      expect(lyrics.lines.length, 3);
      expect(lyrics.lineAt(Duration.zero), -1);
    },
  );

  test('пустой ответ — пустой результат, а не исключение', () {
    expect(LrcLib.parse(null).isEmpty, isTrue);
    expect(LrcLib.parse({'syncedLyrics': '   '}).isEmpty, isTrue);
  });

  test('поиск LRCLIB добирает таймкоды при расхождении длительности', () {
    final data = [
      {'duration': 135.0, 'syncedLyrics': '[00:10.00]близкая версия'},
      {'duration': 210.0, 'syncedLyrics': '[00:10.00]чужая версия'},
    ];

    final lyrics = LrcLib.pickSearchResult(data, const Duration(seconds: 134));

    expect(lyrics.synced, isTrue);
    expect(lyrics.lines.first.text, 'близкая версия');
  });

  test('вариант с чужой длительностью не даёт таймкодов', () {
    final data = [
      {'duration': 210.0, 'syncedLyrics': '[00:10.00]чужая версия'},
    ];

    expect(
      LrcLib.pickSearchResult(data, const Duration(seconds: 134)).synced,
      isFalse,
    );
  });

  test(
    'BUG-19: inline/closing метки, одинаковые метки, паузы и проверка артиста/instrumental в search',
    () {
      // Встроенные и закрывающие метки не отрезают текст.
      final inline = LrcLib.parse({
        'syncedLyrics': '[00:10.00]Первая часть [00:12.00]вторая[00:14.00]',
      });
      expect(inline.lines.single.text, 'Первая часть вторая');
      expect(inline.lines.single.end, const Duration(seconds: 14));

      // Одинаковые метки не дают строку нулевой длины.
      final same = LrcLib.parse({
        'syncedLyrics': '[00:10.00]Оригинал\n[00:10.00]Перевод\n[00:15.00]Дальше',
      });
      expect(same.lines[0].end, const Duration(seconds: 15));
      expect(same.lines[1].end, const Duration(seconds: 15));

      // Пустая инструментальная пауза сохраняется, чтобы lineAt не забегал вперёд.
      final paused = LrcLib.parse({
        'syncedLyrics': '[00:10.00]Куплет\n[00:20.00]\n[01:00.00]Припев',
      });
      expect(paused.lines, hasLength(3));
      expect(paused.lines[1].text, '');
      expect(paused.lineAt(const Duration(seconds: 40)), 1);

      // pickSearchResult отсеивает instrumental и несовпадающее название/артиста.
      final searchData = [
        {
          'trackName': 'Believer',
          'artistName': 'Imagine Dragons',
          'instrumental': true,
          'duration': 204.0,
          'syncedLyrics': '[00:05.00]inst',
        },
        {
          'trackName': 'Believer',
          'artistName': 'Wrong Band',
          'duration': 204.0,
          'syncedLyrics': '[00:05.00]чужой',
        },
        {
          'trackName': 'Believer',
          'artistName': 'Imagine Dragons',
          'duration': 204.0,
          'syncedLyrics': '[00:05.00]правильный',
        },
      ];
      final picked = LrcLib.pickSearchResult(
        searchData,
        const Duration(seconds: 204),
        title: 'Believer',
        artist: 'Imagine Dragons',
      );
      expect(picked.lines.single.text, 'правильный');
    },
  );

  test('LRC [offset:+/-ms] сдвигает тайминги строк и не уходит в минус', () {
    final early = LrcLib.parse({
      'syncedLyrics': '[offset:+500]\n[00:00.20]Вступление\n[00:10.00]Куплет',
    });
    expect(early.lines[0].start, Duration.zero);
    expect(
      early.lines[1].start,
      const Duration(seconds: 9, milliseconds: 500),
    );

    final late = LrcLib.parse({
      'syncedLyrics': '[offset:-750]\n[00:10.00]Строка',
    });
    expect(
      late.lines.single.start,
      const Duration(seconds: 10, milliseconds: 750),
    );
  });
}
