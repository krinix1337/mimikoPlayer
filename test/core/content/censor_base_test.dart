import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/core/content/censor_base.dart';

class _StreamAdapter implements HttpClientAdapter {
  _StreamAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

void main() {
  test('список цензуры разбирается в id → ссылку', () {
    final map = CensorBase.parseList(
      '{"tracks":{"88057589":"https://example/88057589","123":"https://example/123"}}',
    );
    expect(map, hasLength(2));
    expect(map['88057589'], 'https://example/88057589');
  });

  test('битые записи не попадают в карту', () {
    final map = CensorBase.parseList(
      '{"tracks":{"1":null,"2":42,"3":"","4":"https://example/4"}}',
    );
    expect(map, {'4': 'https://example/4'});
    expect(CensorBase.parseList('[]'), isEmpty);
    expect(CensorBase.parseList('{}'), isEmpty);
  });

  test('небезопасные ссылки из списка отбрасываются', () {
    final map = CensorBase.parseList(
      '{"tracks":{'
      '"1":"javascript:alert(1)",'
      '"2":"file:///etc/passwd",'
      '"3":"http://example/3",'
      '"4":"https://example/4"'
      '}}',
    );
    expect(map, {'4': 'https://example/4'});
  });

  test('BUG-20: _probe отбрасывает JSON/XML/HTML ответы и не вычитывает лишнее при 200 OK', () async {
    expect(
      CensorBase.isValidAudioProbe(
        utf8.encode('{"error":"not found"}${' ' * 200}'),
        contentType: 'application/json',
      ),
      isFalse,
    );
    expect(
      CensorBase.isValidAudioProbe(
        utf8.encode('<?xml version="1.0"?><Error/>${' ' * 200}'),
        contentType: 'application/octet-stream',
      ),
      isFalse,
    );
    expect(
      CensorBase.isValidAudioProbe(
        List<int>.filled(512, 0x49),
        contentType: 'audio/mpeg',
      ),
      isTrue,
    );

    final jsonDio = Dio()
      ..httpClientAdapter = _StreamAdapter(
        (_) => ResponseBody.fromString(
          '{"error":"bad"}${' ' * 200}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
    expect(
      await CensorBase.instance.probeForTesting(
        'https://example.test/track.mp3',
        dio: jsonDio,
      ),
      isFalse,
    );
  });
}
