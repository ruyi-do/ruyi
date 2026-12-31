import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/paths/ruyi_paths.dart';

class ReviewComment {
  const ReviewComment({
    required this.id,
    required this.path,
    this.line,
    required this.body,
    required this.createdAt,
  });

  final String id;
  final String path;
  final int? line;
  final String body;
  final int createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'path': path,
        if (line != null) 'line': line,
        'body': body,
        'createdAt': createdAt,
      };

  static ReviewComment? fromJson(Map<String, dynamic> raw) {
    final id = (raw['id'] as String?) ?? '';
    final path = (raw['path'] as String?) ?? '';
    final body = (raw['body'] as String?) ?? '';
    if (id.isEmpty || path.isEmpty || body.isEmpty) return null;
    return ReviewComment(
      id: id,
      path: path,
      line: (raw['line'] as num?)?.toInt(),
      body: body,
      createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Persists local review comments per session under `~/.ruyi/review_comments.json`.
class ReviewCommentsStore {
  const ReviewCommentsStore({this.filePath});

  final String? filePath;

  String get resolvedFilePath =>
      filePath ?? p.join(RuyiPaths.ruyiHome(), 'review_comments.json');

  Future<Map<String, dynamic>> _readDoc() async {
    final file = File(resolvedFilePath);
    if (!file.existsSync()) {
      return <String, dynamic>{'version': 1, 'sessions': <String, dynamic>{}};
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        final doc = Map<String, dynamic>.from(decoded);
        final sessions = doc['sessions'];
        doc['sessions'] = sessions is Map
            ? Map<String, dynamic>.from(sessions)
            : <String, dynamic>{};
        return doc;
      }
    } catch (_) {
      // Corrupt file falls back to empty store rather than crashing the diff pane.
    }
    return <String, dynamic>{'version': 1, 'sessions': <String, dynamic>{}};
  }

  Future<void> _writeDoc(Map<String, dynamic> doc) async {
    final file = File(resolvedFilePath);
    await file.parent.create(recursive: true);
    final nonce = DateTime.now().microsecondsSinceEpoch;
    final tmp = File('${file.path}.tmp-$pid-$nonce');
    try {
      await tmp.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(doc)}\n',
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {
      if (tmp.existsSync()) {
        await tmp.delete();
      }
      rethrow;
    }
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {
      // Best-effort POSIX permission tightening (unsupported on Windows).
    }
  }

  List<ReviewComment> _commentsFromDoc(Map<String, dynamic> doc, String sessionId) {
    final sessions = doc['sessions'] as Map<String, dynamic>;
    final raw = sessions[sessionId];
    if (raw is! List) return const <ReviewComment>[];
    final out = <ReviewComment>[];
    for (final item in raw) {
      if (item is Map) {
        final parsed = ReviewComment.fromJson(Map<String, dynamic>.from(item));
        if (parsed != null) out.add(parsed);
      }
    }
    out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return out;
  }

  Future<List<ReviewComment>> list(String sessionId) async {
    if (sessionId.isEmpty) return const <ReviewComment>[];
    final doc = await _readDoc();
    return _commentsFromDoc(doc, sessionId);
  }

  Future<ReviewComment> add(
    String sessionId, {
    required String path,
    int? line,
    required String body,
  }) async {
    final trimmedBody = body.trim();
    if (trimmedBody.isEmpty) {
      throw ArgumentError.value(body, 'body', 'must not be empty');
    }
    final doc = await _readDoc();
    final sessions = doc['sessions'] as Map<String, dynamic>;
    final existing = <dynamic>[
      for (final c in _commentsFromDoc(doc, sessionId)) c.toJson(),
    ];
    final now = DateTime.now();
    final comment = ReviewComment(
      id: 'rev_${now.microsecondsSinceEpoch}',
      path: path,
      line: line,
      body: trimmedBody,
      createdAt: now.millisecondsSinceEpoch,
    );
    existing.add(comment.toJson());
    sessions[sessionId] = existing;
    await _writeDoc(doc);
    return comment;
  }

  Future<void> remove(String sessionId, String commentId) async {
    final doc = await _readDoc();
    final sessions = doc['sessions'] as Map<String, dynamic>;
    final existing = _commentsFromDoc(doc, sessionId)
        .where((c) => c.id != commentId)
        .map((c) => c.toJson())
        .toList(growable: false);
    if (existing.isEmpty) {
      sessions.remove(sessionId);
    } else {
      sessions[sessionId] = existing;
    }
    await _writeDoc(doc);
  }
}
