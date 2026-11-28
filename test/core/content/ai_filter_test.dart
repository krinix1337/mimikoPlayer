import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:phoneyandex/core/content/ai_filter.dart';

void main() {
  test('явные пометки ИИ в названии и исполнителе ловятся', () {
    expect(AiFilter.matches('Song', ['D-Dolls [Ai_MUSIC]']), isTrue);
    expect(AiFilter.matches('Track (AI cover)', ['Someone']), isTrue);
    expect(AiFilter.matches('Новая песня', ['Нейросеть']), isTrue);
    expect(AiFilter.matches('Ремикс', ['Suno']), isTrue);
    expect(AiFilter.matches('Трек', ['Udio']), isTrue);
  });

  test('обычные имена не считаются ИИ', () {
    expect(AiFilter.matches('Aiden', ['Aiden Yoo']), isFalse);
    expect(AiFilter.matches('Rain', ['Rain']), isFalse);
    expect(AiFilter.matches('Песня', ['Король и Шут']), isFalse);
    expect(AiFilter.matches('Sunday', ['Sundays']), isFalse);
  });

  test('список Slopless разбирается в набор id и переживает битый JSON', () {
    final ids = AiFilter.instance.parse(
      '{"timestamp":"2026-10-22","artists":[544,"123",42.0,null]}',
    );
    expect(ids, containsAll([544, 123, 42]));
    expect(ids.length, 3);
    expect(AiFilter.instance.parse('{not-valid-json'), isEmpty);
  });

  test('BUG-20: isAiRow проверяет всех соавторов, переданных в allArtists', () {
    expect(
      AiFilter.instance.isAiRow(
        'Обычное название',
        'Обычный артист',
        const [],
        allArtists: const ['Обычный артист', 'Suno'],
      ),
      isTrue,
    );
  });

  test('ensureLoaded разбирает большой кэш в фоновом изоляте без блокировки', () async {
    final temp = Directory.systemTemp.createTempSync('ai_filter_iso_');
    final file = File(p.join(temp.path, 'slopless_artists.json'));
    final ids = List<int>.generate(25000, (i) => 9500000 + i);
    await file.writeAsString(jsonEncode({'artists': ids}));

    final prevOverride = AiFilter.instance.cacheFileOverride;
    addTearDown(() async {
      AiFilter.instance.cacheFileOverride = prevOverride;
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    AiFilter.instance.cacheFileOverride = () async => file;
    await AiFilter.instance.ensureLoaded(force: true);

    expect(AiFilter.instance.artistsCount, 25000);
    expect(AiFilter.instance.isAiArtistId('9500000'), isTrue);
    expect(AiFilter.instance.isAiArtistId('9524999'), isTrue);
    expect(AiFilter.instance.isAiArtistId('9999999'), isFalse);
  });
}
