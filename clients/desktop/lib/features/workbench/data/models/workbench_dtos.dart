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
      parentId: json['parentId'] as String?,
      archivedAt: (json['archivedAt'] as num?)?.toInt(),
    );
  }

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
    final rawOpts = json['options'] as List<dynamic>? ?? const [];
    return QuestionEntity(
      questionId: (json['questionId'] as String?) ?? '',
      prompt: (json['prompt'] as String?) ?? (json['question'] as String?) ?? '',
      options: rawOpts.map((e) => e.toString()).toList(growable: false),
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
          .whereType<Map>()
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
    return JobEntity(
      jobId: (json['jobId'] as String?) ?? '',
      sessionId: (json['sessionId'] as String?) ?? '',
      command: (json['command'] as String?) ?? '',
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
    final cost = json['cost'] as Map? ?? const {};
    return MetricsEntity(
      turns: (quality['turns'] as num?)?.toInt() ?? (json['turns'] as num?)?.toInt() ?? 0,
      steps: (quality['steps'] as num?)?.toInt() ?? (json['steps'] as num?)?.toInt() ?? 0,
      eventCount: (json['eventCount'] as num?)?.toInt() ?? 0,
      toolResults: (json['toolResults'] as num?)?.toInt() ?? 0,
      errors: (json['errors'] as num?)?.toInt() ?? 0,
      inputTokens: (tokens['input'] as num?)?.toInt() ??
          (cache['inputTokens'] as num?)?.toInt() ??
          (json['inputTokens'] as num?)?.toInt() ??
          0,
      outputTokens: (tokens['output'] as num?)?.toInt() ??
          (cache['outputTokens'] as num?)?.toInt() ??
          (json['outputTokens'] as num?)?.toInt() ??
          0,
      cacheReadTokens: (tokens['cacheRead'] as num?)?.toInt() ??
          (cache['cacheReadTokens'] as num?)?.toInt() ??
          0,
      cacheHitRate: (cache['hitRate'] as num?)?.toDouble() ??
          (json['cacheHitRate'] as num?)?.toDouble() ??
          0.0,
      totalCostUsd: (cost['totalUsd'] as num?)?.toDouble() ??
          (json['totalCostUsd'] as num?)?.toDouble() ??
          0.0,
    );
  }
}
