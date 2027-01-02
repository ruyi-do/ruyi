import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/utils/app_logger.dart';

void main() {
  setUp(AppLogger.clear);

  test('records entries with formatted level, scope, message, and error', () {
    AppLogger.warn('settings.health', 'blobs unavailable', error: StateError('boom'));
    final entries = AppLogger.recent();
    expect(entries, hasLength(1));
    expect(entries.single.level, AppLogLevel.warn);
    expect(entries.single.scope, 'settings.health');
    expect(entries.single.format(), contains('[WARN][settings.health] blobs unavailable | Bad state: boom'));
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
}
