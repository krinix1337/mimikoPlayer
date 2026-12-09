import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/features/updates/release_notes.dart';

void main() {
  testWidgets('Markdown показывает заголовки, списки и жирный текст', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReleaseNotes(
            '## Что нового\n\n'
            '### Источники\n'
            '- **SoundCloud**: поиск и поток.\n'
            '- Второй пункт.\n\n'
            '`flutter analyze` и обычный текст.',
          ),
        ),
      ),
    );

    // «Что нового» уже в шапке страницы — дубль из тела не рисуется.
    expect(find.text('Что нового', findRichText: true), findsNothing);
    expect(find.text('Источники', findRichText: true), findsOneWidget);
    // Пункты списка — по строке на каждый, маркер рисуется точкой, не «•».
    expect(find.text('•'), findsNothing);
    expect(
      find.textContaining('Второй пункт', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('SoundCloud', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('**', findRichText: true), findsNothing);
  });

  testWidgets('BUG-20: одинаковые картинки в разных секциях имеют разные Hero-теги', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReleaseNotes(
              '## Первая\n\n![one](https://example.com/banner.png)\n\n'
              '## Вторая\n\n![two](https://example.com/banner.png)\n',
            ),
          ),
        ),
      ),
    );

    final heroes = tester.widgetList<Hero>(find.byType(Hero)).toList();
    expect(heroes, hasLength(2));
    expect(heroes.map((h) => h.tag).toSet(), hasLength(2));
  });

  testWidgets('секции заметок рендерят иконочные бейджи и чек-индикаторы', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReleaseNotes(
              '## Производительность и GPU\n'
              '- Быстрее запуск.\n\n'
              '## Волна и очередь\n'
              '1. Первый шаг.',
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
    expect(find.byIcon(Icons.waves_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  test('releaseImageSource добавляет токен только для своего репозитория', () {
    final own = releaseImageSource(
      'https://github.com/krinix1337/mimikoPlayer/blob/main/docs/banner.png',
      'secret-token',
    );
    expect(
      own.url,
      'https://api.github.com/repos/krinix1337/mimikoPlayer/contents/docs/banner.png?ref=main',
    );
    expect(own.headers['Authorization'], 'Bearer secret-token');

    final foreignUrl =
        'https://github.com/other/repo/blob/main/docs/banner.png';
    final foreign = releaseImageSource(foreignUrl, 'secret-token');
    expect(foreign.url, foreignUrl);
    expect(foreign.headers, isEmpty);
  });
}
