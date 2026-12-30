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

  test('humanizeError and errorRecoveryHint support zh locale', () {
    const err = RuyiApiException(
      401,
      '/sessions/ses/prompt',
      '{"error":{"code":"UNAUTHORIZED"}}',
    );
    expect(humanizeError(err, zh: true), contains('API Key 被拒绝'));
    expect(errorRecoveryHint('UNAUTHORIZED', zh: true), '打开 Provider Keys');
    expect(errorRecoveryHint('WORKTREE_DIRTY', zh: true), '先提交工作树中的改动');
  });
}