import '../../domain/entities/workbench_entities.dart';

class WorkbenchDtos {
  static ProviderEntity providerFromJson(Map<String, dynamic> json) {
    return ProviderEntity(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      baseUrl: (json['baseUrl'] as String?) ?? '',
      configured: (json['configured'] as bool?) ?? false,
      authSource: (json['authSource'] as String?) ?? 'none',
      authOptional: (json['authOptional'] as bool?) ?? false,
      modelCount: (json['modelCount'] as num?)?.toInt() ?? 0,
      protocol: (json['protocol'] as String?) ?? '',
      thinkingFormat: (json['thinkingFormat'] as String?) ?? 'none',
      source: (json['source'] as String?) ?? 'builtin',
    );
  }

  static ModelEntity modelFromJson(Map<String, dynamic> json) {
    return ModelEntity(
      id: (json['id'] as String?) ?? '',
      providerId: (json['providerId'] as String?) ?? '',
      modelId: (json['modelId'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      configured: (json['configured'] as bool?) ?? false,
      contextLimit: (json['contextLimit'] as num?)?.toInt() ?? 0,
      reasoning: (json['reasoning'] as bool?) ?? false,
      toolCall: (json['toolCall'] as bool?) ?? false,
    );
  }

  static SessionEntity sessionFromJson(Map<String, dynamic> json) {
    final rootsRaw = json['workspaceRoots'] as List<dynamic>? ?? const [];
    return SessionEntity(
      sessionId: (json['sessionId'] as String?) ?? '',
      workspaceRoots: rootsRaw.map((e) => e.toString()).toList(growable: false),
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      mode: (json['mode'] as String?) ?? 'real',
      title: (json['title'] as String?) ?? '',
      parentId: json['parentId'] as String?,
      archivedAt: (json['archivedAt'] as num?)?.toInt(),
    );
  }

  static WorktreeStatusEntity worktreeStatusFromJson(Map<String, dynamic> json) {
    return WorktreeStatusEntity(
      sessionId: (json['sessionId'] as String?) ?? '',
      exists: json['exists'] == true,
      path: (json['path'] as String?) ?? '',
      repoRoot: (json['repoRoot'] as String?) ?? '',
      branch: (json['branch'] as String?) ?? '',
      baseBranch: (json['baseBranch'] as String?) ?? '',
      dirty: json['dirty'] == true,
      changedCount: (json['changedCount'] as num?)?.toInt() ?? 0,
      ahead: (json['ahead'] as num?)?.toInt() ?? 0,
      behind: (json['behind'] as num?)?.toInt() ?? 0,
    );
  }

  static SessionSummaryEntity sessionSummaryFromJson(Map<String, dynamic> json) {
    return SessionSummaryEntity(
      sessionId: (json['sessionId'] as String?) ?? '',
      turnRunning: json['turnRunning'] == true,
      pendingApprovals: (json['pendingApprovals'] as num?)?.toInt() ?? 0,
      pendingQuestions: (json['pendingQuestions'] as num?)?.toInt() ?? 0,
      lastSeq: (json['lastSeq'] as num?)?.toInt() ?? -1,
      lastError: json['lastError'] as String?,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      title: json['title'] is String ? json['title'] as String : null,
      mode: json['mode'] is String ? json['mode'] as String : null,
      archivedAt: (json['archivedAt'] as num?)?.toInt(),
    );
  }

  static SkillEntity skillFromJson(Map<String, dynamic> json) =>
      SkillEntity.fromJson(json);

  static EventEntity eventFromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    return EventEntity(
      seq: (json['seq'] as num?)?.toInt() ?? -1,
      time: (json['time'] as num?)?.toInt() ?? 0,
      type: (json['type'] as String?) ?? '',
      data: rawData is Map<String, dynamic>
          ? rawData
          : rawData is Map
              ? Map<String, dynamic>.from(rawData)
              : const <String, dynamic>{},
    );
  }

  static RuleEntity ruleFromJson(Map<String, dynamic> json) {
    return RuleEntity(
      ruleId: json['ruleId'] as String?,
      action: (json['action'] as String?) ?? '',
      resource: (json['resource'] as String?) ?? '',
    );
  }

  static Map<String, dynamic> ruleToJson(RuleEntity rule) => <String, dynamic>{
        'ruleId': ?rule.ruleId,
        'action': rule.action,
        'resource': rule.resource,
      };

  static ApprovalEntity approvalFromJson(Map<String, dynamic> json) {
    final rawRule = json['suggestedRule'];
    return ApprovalEntity(
      approvalId: (json['approvalId'] as String?) ?? '',
      toolName: (json['toolName'] as String?) ?? '',
      action: (json['action'] as String?) ?? '',
      resource: (json['resource'] as String?) ?? '',
      callId: json['callId'] as String?,
      reason: json['reason'] as String?,
      suggestedRule: rawRule is Map
          ? ruleFromJson(Map<String, dynamic>.from(rawRule))
          : null,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    );
  }

  static QuestionEntity questionFromJson(Map<String, dynamic> json) {
    Map<String, dynamic> firstQuestion = json;
    final nested = json['questions'];
    final extraPrompts = <String>[];
    if (nested is List && nested.isNotEmpty && nested.first is Map) {
      firstQuestion = Map<String, dynamic>.from(nested.first as Map);
      if (nested.length > 1) {
        for (var i = 1; i < nested.length; i++) {
          final item = nested[i];
          if (item is Map) {
            final h = (item['header'] as String?)?.trim() ?? '';
            final b = (item['prompt'] as String?)?.trim() ??
                (item['question'] as String?)?.trim() ??
                '';
            final line = h.isNotEmpty && b.isNotEmpty
                ? '$h: $b'
                : (b.isNotEmpty ? b : h);
            if (line.isNotEmpty) extraPrompts.add('${i + 1}. $line');
          }
        }
      }
    }

    final header = (firstQuestion['header'] as String?)?.trim() ?? '';
    final body = (firstQuestion['prompt'] as String?) ??
        (firstQuestion['question'] as String?) ??
        (json['prompt'] as String?) ??
        (json['question'] as String?) ??
        '';
    final primary = header.isNotEmpty && body.isNotEmpty
        ? '$header: $body'
        : (body.isNotEmpty ? body : header);
    final prompt = extraPrompts.isEmpty
        ? primary
        : [
            if (primary.isNotEmpty) '1. $primary',
            ...extraPrompts,
          ].join('\n');

    final rawOpts = (firstQuestion['options'] as List<dynamic>?) ??
        (json['options'] as List<dynamic>?) ??
        const [];
    final options = <String>[];
    for (final opt in rawOpts) {
      if (opt is String) {
        if (opt.trim().isNotEmpty) options.add(opt.trim());
      } else if (opt is Map) {
        final label = (opt['label'] as String?) ??
            (opt['text'] as String?) ??
            (opt['value'] as String?) ??
            '';
        if (label.trim().isNotEmpty) options.add(label.trim());
      } else {
        final s = opt.toString().trim();
        if (s.isNotEmpty) options.add(s);
      }
    }

    return QuestionEntity(
      questionId: (json['questionId'] as String?) ?? '',
      prompt: prompt,
      options: options,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    );
  }

  static PolicyEntity policyFromJson(Map<String, dynamic> json) {
    final rawRules = json['savedRules'] as List<dynamic>? ??
        json['rules'] as List<dynamic>? ??
        const [];
    return PolicyEntity(
      policyDigest: (json['policyDigest'] as String?) ?? '',
      preset: (json['preset'] as String?) ?? 'build',
      approval: (json['approval'] as String?) ?? 'ask',
      route: (json['route'] as String?) ?? '',
      savedRules: rawRules
          .whereType<Map<Object?, Object?>>()
          .map((e) => ruleFromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
    );
  }

  static SnapshotEntity snapshotFromJson(Map<String, dynamic> json) {
    return SnapshotEntity(
      snapshotId: (json['snapshotId'] as String?) ?? '',
      sessionId: (json['sessionId'] as String?) ?? '',
      turn: (json['turn'] as num?)?.toInt() ?? 0,
      step: (json['step'] as num?)?.toInt() ?? 0,
      phase: (json['phase'] as String?) ?? '',
      repoOid: (json['repoOid'] as String?) ?? '',
    );
  }

  static SnapshotDiffEntity snapshotDiffFromJson(Map<String, dynamic> json) {
    final rawPaths = json['paths'] as List<dynamic>? ?? const [];
    return SnapshotDiffEntity(
      fromSnapshotId: (json['fromSnapshotId'] as String?) ?? '',
      toSnapshotId: (json['toSnapshotId'] as String?) ?? '',
      paths: rawPaths.map((e) => e.toString()).toList(growable: false),
      diff: (json['diff'] as String?) ?? '',
      truncated: (json['truncated'] as bool?) ?? false,
    );
  }

  static RevertEntity revertFromJson(Map<String, dynamic> json) {
    return RevertEntity(
      sessionId: (json['sessionId'] as String?) ?? '',
      targetSeq: (json['targetSeq'] as num?)?.toInt() ?? 0,
      snapshotId: (json['snapshotId'] as String?) ?? '',
      status: (json['status'] as String?) ?? '',
      redoSnapshotId: json['redoSnapshotId'] as String?,
    );
  }

  static JobEntity jobFromJson(Map<String, dynamic> json) {
    final jobId = (json['jobId'] as String?) ?? '';
    final kind = (json['kind'] as String?) ?? '';
    final rawCmd = (json['command'] as String?)?.trim() ?? '';
    final label = rawCmd.isNotEmpty
        ? rawCmd
        : (kind.isNotEmpty && jobId.isNotEmpty
            ? '$kind · $jobId'
            : (kind.isNotEmpty ? kind : jobId));
    return JobEntity(
      jobId: jobId,
      sessionId: (json['sessionId'] as String?) ?? '',
      command: label,
      status: (json['status'] as String?) ?? '',
      exitCode: (json['exitCode'] as num?)?.toInt(),
    );
  }

  static JobOutputEntity jobOutputFromJson(Map<String, dynamic> json) {
    return JobOutputEntity(
      content: (json['content'] as String?) ?? '',
      offset: (json['offset'] as num?)?.toInt() ?? 0,
      nextOffset: (json['nextOffset'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      truncated: (json['truncated'] as bool?) ?? false,
      eof: (json['eof'] as bool?) ?? false,
    );
  }

  static MetricsEntity metricsFromJson(Map<String, dynamic> json) {
    final quality = json['quality'] as Map? ?? const {};
    final tokens = json['tokens'] as Map? ?? const {};
    final cache = json['cache'] as Map? ?? const {};
    final throughput = json['throughput'] as Map? ?? const {};
    final cost = json['cost'] as Map? ?? const {};
    final inputTokens = (tokens['input'] as num?)?.toInt() ??
        (cache['inputTokens'] as num?)?.toInt() ??
        (json['inputTokens'] as num?)?.toInt() ??
        0;
    final outputTokens = (tokens['output'] as num?)?.toInt() ??
        (cache['outputTokens'] as num?)?.toInt() ??
        (json['outputTokens'] as num?)?.toInt() ??
        0;
    final contextTokens = (tokens['context'] as num?)?.toInt() ??
        (json['contextTokens'] as num?)?.toInt() ??
        0;
    final llmDurationMs = (throughput['llmDurationMs'] as num?)?.toInt() ??
        (json['llmDurationMs'] as num?)?.toInt() ??
        0;
    var tps = (throughput['tps'] as num?)?.toDouble() ??
        (json['tps'] as num?)?.toDouble() ??
        0.0;
    if (tps <= 0 && llmDurationMs > 0 && outputTokens > 0) {
      tps = outputTokens / (llmDurationMs / 1000.0);
    }
    final cacheWriteTokens = (tokens['cacheWrite'] as num?)?.toInt() ??
        (cache['cacheWriteTokens'] as num?)?.toInt() ??
        0;
    final cacheReadTokens = (tokens['cacheRead'] as num?)?.toInt() ??
        (cache['cacheReadTokens'] as num?)?.toInt() ??
        0;
    var seriesStartsTotal = (json['seriesStartsTotal'] as num?)?.toInt() ??
        (cache['seriesStartsTotal'] as num?)?.toInt() ??
        0;
    if (seriesStartsTotal == 0) {
      final byReason = json['seriesStartsByReason'];
      if (byReason is Map) {
        for (final value in byReason.values) {
          if (value is num) seriesStartsTotal += value.toInt();
        }
      }
    }
    final rawUncached = inputTokens - cacheReadTokens - cacheWriteTokens;
    final uncachedInputTokens = (cache['uncachedInputTokens'] as num?)?.toInt() ??
        (rawUncached < 0 ? 0 : rawUncached);
    return MetricsEntity(
      turns: (quality['turns'] as num?)?.toInt() ?? (json['turns'] as num?)?.toInt() ?? 0,
      steps: (quality['steps'] as num?)?.toInt() ?? (json['steps'] as num?)?.toInt() ?? 0,
      eventCount: (json['eventCount'] as num?)?.toInt() ?? 0,
      toolResults: (json['toolResults'] as num?)?.toInt() ?? 0,
      errors: (json['errors'] as num?)?.toInt() ?? 0,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheReadTokens: cacheReadTokens,
      cacheHitRate: (cache['hitRate'] as num?)?.toDouble() ??
          (json['cacheHitRate'] as num?)?.toDouble() ??
          0.0,
      cacheReported: (cache['cacheReported'] as bool?) ?? true,
      cacheWriteTokens: cacheWriteTokens,
      uncachedInputTokens: uncachedInputTokens,
      compactions: (json['compactions'] as num?)?.toInt() ??
          (cache['compactions'] as num?)?.toInt() ??
          0,
      seriesStartsTotal: seriesStartsTotal,
      totalCostUsd: (cost['totalUsd'] as num?)?.toDouble() ??
          (json['totalCostUsd'] as num?)?.toDouble() ??
          0.0,
      contextTokens: contextTokens,
      llmDurationMs: llmDurationMs,
      tps: tps,
    );
  }
}
