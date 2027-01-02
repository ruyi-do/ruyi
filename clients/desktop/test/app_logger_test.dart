import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/utils/app_logger.dart';

void main() {
  setUp(AppLogger.clear);

  test('records entries with formatted level, scope, message, and error', () {
    AppLogger.warn(
      'settings.health',
      'blobs unavailable',
      error: StateError('boom'),
    );
    final entries = AppLogger.recent();
    expect(entries, hasLength(1));
    expect(entries.single.level, AppLogLevel.warn);
    expect(entries.single.scope, 'settings.health');
    expect(
      entries.single.format(),
      contains('[WARN][settings.health] blobs unavailable | Bad state: boom'),
    );
  });

  test('caps in-memory buffer at maxEntries keeping newest entries', () {
    for (var i = 0; i < AppLogger.maxEntries + 15; i++) {
      AppLogger.info('test', 'msg $i');
    }
    final entries = AppLogger.recent();
    expect(entries, hasLength(AppLogger.maxEntries));
    expect(entries.first.message, 'msg 15');
    expect(entries.last.message, 'msg ${AppLogger.maxEntries + 14}');
  });

  test('dump joins formatted lines and clear empties buffer', () {
    AppLogger.debug('a', 'first');
    AppLogger.error('b', 'second');
    final dumped = AppLogger.dump();
    expect(dumped, contains('[DEBUG][a] first'));
    expect(dumped, contains('[ERROR][b] second'));
    AppLogger.clear();
    expect(AppLogger.recent(), isEmpty);
  });

  test(
    'redactSecrets masks bearer, basic/token auth, quoted spaces, CLI token, key-value, JSON and sk- keys',
    () {
      final raw = [
        'Authorization: Bearer sk-abcdef1234567890',
        'Authorization: Basic dXNlcjpwYXNz',
        'Authorization: Token xyz987654',
        '--token 0123456789abcdef',
        'api_key=sk-live1234567890ab',
        '{"token": "super-secret-value"}',
        "password='my secret pass'",
        'secret="another secret value"',
      ].join('\n');
      final redacted = AppLogger.redactSecrets(raw);
      expect(redacted, isNot(contains('sk-abcdef1234567890')));
      expect(redacted, isNot(contains('dXNlcjpwYXNz')));
      expect(redacted, isNot(contains('xyz987654')));
      expect(redacted, isNot(contains('0123456789abcdef')));
      expect(redacted, isNot(contains('sk-live1234567890ab')));
      expect(redacted, isNot(contains('super-secret')));
      expect(redacted, isNot(contains('my secret pass')));
      expect(redacted, isNot(contains('secret pass')));
      expect(redacted, isNot(contains('another secret value')));
      expect(redacted, contains('Authorization: ***'));
      expect(redacted, contains('password=***'));
      expect(redacted, contains('secret=***'));
    },
  );

  test('dump maxLines keeps newest entries with secrets redacted', () {
    AppLogger.info('test', 'old entry');
    AppLogger.info('test', 'token=tok_secret_123456');
    AppLogger.warn(
      'test',
      'newest entry',
      error: StateError('api_key=sk-1234567890abcdef'),
    );
    final out = AppLogger.dump(maxLines: 2);
    expect(out, isNot(contains('old entry')));
    expect(out, contains('newest entry'));
    expect(out, isNot(contains('tok_secret_123456')));
    expect(out, isNot(contains('sk-1234567890abcdef')));
  });
}
