import 'dart:convert';

import '../network/ruyi_api_client.dart';

const _friendlyByCode = <String, String>{
  'UNAUTHORIZED': 'API key was rejected — open Provider Keys to check it.',
  'KERNEL_UNAVAILABLE': 'The Ruyi kernel is not running. Start it or check the host connection.',
  'SESSION_READ_ONLY': 'This session is read-only (dry-run/replay); switch to a real session to make changes.',
  'NOTHING_TO_COMMIT': 'There are no uncommitted changes to commit.',
  'NOTHING_TO_MERGE': 'This worktree has no commits ahead of its base branch.',
  'WORKTREE_DIRTY': 'Commit or stash changes in the worktree before merging or removing it.',
  'MAIN_WORKTREE_DIRTY': 'Commit or stash changes in the main repository before merging.',
  'NOT_ON_BASE_BRANCH': 'Check out the base branch in the main repository before merging.',
  'MERGE_CONFLICT': 'Merging would conflict with the base branch; resolve the conflict in git first.',
  'PATH_DENIED': 'That path is outside the allowed workspace or a sensitive directory.',
  'NOT_A_GIT_REPO': 'This workspace is not a Git repository.',
  'INVALID_MESSAGE': 'The commit message is empty or too long.',
  'NOT_FOUND': 'The requested resource no longer exists.',
};

/// Maps raw API exceptions and error strings to short, human-readable copy.
String humanizeError(Object error) {
  if (error is RuyiApiException) {
    return _fromStatusAndBody(error.statusCode, error.body);
  }
  final raw = error.toString().trim();
  final m = RegExp(r'^RuyiApiException\((\d+)[^)]*\):\s*(.*)$', dotAll: true).firstMatch(raw);
  if (m != null) {
    return _fromStatusAndBody(int.tryParse(m.group(1)!) ?? 0, m.group(2)!);
  }
  return raw;
}

String _fromStatusAndBody(int status, String body) {
  String? code;
  String? message;
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map) {
      final err = decoded['error'];
      if (err is Map) {
        code = err['code'] as String?;
        final m = err['message'];
        if (m is String && m.isNotEmpty) message = m;
      } else {
        code = decoded['code'] as String?;
        final m = decoded['message'];
        if (m is String && m.isNotEmpty) message = m;
      }
    } else if (decoded is String && decoded.trim().isNotEmpty) {
      message = decoded.trim();
    }
  } catch (_) {
    // Body may be non-JSON; fall back to a trimmed raw body below.
  }
  final key = code ??
      (status == 401
          ? 'UNAUTHORIZED'
          : status == 503
              ? 'KERNEL_UNAVAILABLE'
              : 'HTTP_$status');
  final friendly = _friendlyByCode[key];
  if (friendly != null) {
    return message != null && message.isNotEmpty ? '$friendly ($message)' : friendly;
  }
  if (message != null && message.isNotEmpty) return message;
  final trimmed = body.trim();
  return trimmed.isNotEmpty ? trimmed : 'Request failed (HTTP $status)';
}

/// Short suggested next action for a structured error code (UI hint only).
String? errorRecoveryHint(String? code) {
  switch (code) {
    case 'UNAUTHORIZED':
      return 'Open Provider Keys';
    case 'KERNEL_UNAVAILABLE':
      return 'Retry host health check';
    case 'MERGE_CONFLICT':
    case 'MAIN_WORKTREE_DIRTY':
    case 'NOT_ON_BASE_BRANCH':
      return 'Commit in the main repository or resolve git state, then retry';
    case 'WORKTREE_DIRTY':
      return 'Commit changes in the worktree first';
  }
  return null;
}