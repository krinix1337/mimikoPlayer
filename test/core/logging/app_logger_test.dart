import 'package:flutter_test/flutter_test.dart';
import 'package:phoneyandex/core/logging/app_logger.dart';
import 'package:phoneyandex/features/downloads/download_service.dart';

void main() {
  test('AppLogger.sanitize маскирует OAuth, Bearer и query-токены', () {
    const raw =
        'GET https://api.example/x?access_token=abc123&refresh_token=xyz999 '
        'Authorization: OAuth y0_AgAAAA123456 Bearer gh_secret_token_999 '
        'client_secret=supersecret token=tok123';
    final clean = AppLogger.sanitize(raw);

    expect(clean, isNot(contains('abc123')));
    expect(clean, isNot(contains('xyz999')));
    expect(clean, isNot(contains('y0_AgAAAA123456')));
    expect(clean, isNot(contains('gh_secret_token_999')));
    expect(clean, isNot(contains('supersecret')));
    expect(clean, isNot(contains('tok123')));
    expect(clean, contains('OAuth [REDACTED]'));
    expect(clean, contains('Bearer [REDACTED]'));
    expect(clean, contains('access_token=[REDACTED]'));
    expect(clean, contains('refresh_token=[REDACTED]'));
    expect(clean, contains('client_secret=[REDACTED]'));
    expect(clean, contains('token=[REDACTED]'));
  });

  test('AppLogger не сохраняет сырые токены в кольцевом буфере', () {
    AppLogger.instance.clear();
    AppLogger.instance.warn('auth failed: Bearer secret_token_value_123');

    expect(AppLogger.instance.lines, hasLength(1));
    expect(AppLogger.instance.lines.single, isNot(contains('secret_token_value_123')));
    expect(AppLogger.instance.lines.single, contains('Bearer [REDACTED]'));
    AppLogger.instance.clear();
  });

  test('DownloadService.isAllowedHlsUri разрешает только HTTPS и loopback HTTP', () {
    expect(
      DownloadService.isAllowedHlsUri(Uri.parse('https://cdn.example/a.m3u8')),
      isTrue,
    );
    expect(
      DownloadService.isAllowedHlsUri(Uri.parse('http://127.0.0.1:8080/a.ts')),
      isTrue,
    );
    expect(
      DownloadService.isAllowedHlsUri(Uri.parse('http://evil.example/a.ts')),
      isFalse,
    );
    expect(
      DownloadService.isAllowedHlsUri(Uri.parse('file:///etc/passwd')),
      isFalse,
    );
  });
}
