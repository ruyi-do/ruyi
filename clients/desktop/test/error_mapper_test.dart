import 'package:flutter_test/flutter_test.dart';

import 'package:ruyi_desktop/core/network/ruyi_api_client.dart';
import 'package:ruyi_desktop/core/utils/error_mapper.dart';

void main() {
  test('maps structured API error code to human copy', () {
    const err = RuyiApiException(
      409,
      '/sessions/ses/git/commit',
      '{"error":{"code":"MERGE_CONFLICT","message":"contents conflict"}}',
    );
    final text = humanizeError(err);
    expect(text, contains('conflict with the base branch'));
    expect(text, contains('contents conflict'));
    expect(errorRecoveryHint('MERGE_CONFLICT'), isNotNull);
  });

  test('strips RuyiApiException wrapper for string errors', () {
    const raw = 'RuyiApiException(401, /sessions): {"error":{"code":"UNAUTHORIZED","message":"bad key"}}';
    final text = humanizeError(raw);
    expect(text, contains('API key was rejected'));
    expect(text, isNot(contains('RuyiApiException')));
  });

  test('falls back to plain message for unknown errors', () {
    expect(humanizeError(Exception('plain failure')), 'Exception: plain failure');
    expect(humanizeError('just a message'), 'just a message');
  });
}