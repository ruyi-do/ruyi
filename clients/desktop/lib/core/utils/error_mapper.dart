import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../network/ruyi_api_client.dart';

/// Logs an intentionally caught best-effort error in debug builds only.
void logIgnoredError(String scope, Object error, [StackTrace? stackTrace]) {
  if (kDebugMode) {
    debugPrint('[ruyi:$scope] ignored error: $error');
    if (stackTrace != null) {
      debugPrint('$stackTrace');
    }
  }
}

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

const _friendlyByCodeZh = <String, String>{
  'UNAUTHORIZED': 'API Key 被拒绝，请打开 Provider Keys 检查。',
  'KERNEL_UNAVAILABLE': 'Ruyi 内核未运行，请启动内核或检查宿主连接。',
  'SESSION_READ_ONLY': '当前会话为只读模式（dry-run/replay），请切换到 real 会话后再修改。',
  'NOTHING_TO_COMMIT': '当前没有可提交的变更。',
  'NOTHING_TO_MERGE': '该工作树相对基线分支没有新的提交。',
  'WORKTREE_DIRTY': '合并或移除前，请先提交或暂存工作树中的改动。',
  'MAIN_WORKTREE_DIRTY': '合并前，请先提交或暂存主仓库中的改动。',
  'NOT_ON_BASE_BRANCH': '合并前，请在主仓库切换到基线分支。',
  'MERGE_CONFLICT': '合并将与基线分支冲突，请先在 git 中解决冲突。',
  'PATH_DENIED': '该路径位于工作区之外或属于敏感目录。',
  'NOT_A_GIT_REPO': '当前工作区不是 Git 仓库。',
  'INVALID_MESSAGE': '提交信息为空或过长。',
  'NOT_FOUND': '请求的资源已不存在。',
};

/// Maps raw API exceptions and error strings to short, human-readable copy.
String humanizeError(Object error, {bool zh = false}) {
  if (error is RuyiApiException) {
    return _fromStatusAndBody(error.statusCode, error.body, zh: zh);
  }
  final raw = error.toString().trim();
  final m = RegExp(r'^RuyiApiException\((\d+)[^)]*\):\s*(.*)$', dotAll: true).firstMatch(raw);
  if (m != null) {
    return _fromStatusAndBody(int.tryParse(m.group(1)!) ?? 0, m.group(2)!, zh: zh);
  }
  return raw;
}

String _fromStatusAndBody(int status, String body, {bool zh = false}) {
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
  } on FormatException {
    // Body may be non-JSON; fall back to a trimmed raw body below.
  }
  final key = code ??
      (status == 401
          ? 'UNAUTHORIZED'
          : status == 503
              ? 'KERNEL_UNAVAILABLE'
              : 'HTTP_$status');
  final table = zh ? _friendlyByCodeZh : _friendlyByCode;
  final friendly = table[key];
  if (friendly != null) {
    return message != null && message.isNotEmpty ? '$friendly ($message)' : friendly;
  }
  if (message != null && message.isNotEmpty) return message;
  final trimmed = body.trim();
  return trimmed.isNotEmpty
      ? trimmed
      : (zh ? '请求失败（HTTP $status）' : 'Request failed (HTTP $status)');
}

/// Short suggested next action for a structured error code (UI hint only).
String? errorRecoveryHint(String? code, {bool zh = false}) {
  switch (code) {
    case 'UNAUTHORIZED':
      return zh ? '打开 Provider Keys' : 'Open Provider Keys';
    case 'KERNEL_UNAVAILABLE':
      return zh ? '重试宿主健康检查' : 'Retry host health check';
    case 'MERGE_CONFLICT':
    case 'MAIN_WORKTREE_DIRTY':
    case 'NOT_ON_BASE_BRANCH':
      return zh
          ? '先在主仓库提交或解决 git 状态后重试'
          : 'Commit in the main repository or resolve git state, then retry';
    case 'WORKTREE_DIRTY':
      return zh ? '先提交工作树中的改动' : 'Commit changes in the worktree first';
  }
  return null;
}