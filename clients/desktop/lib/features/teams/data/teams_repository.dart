import '../../../core/network/ruyi_api_client.dart';

const String kTeamSessionPrefix = 'team_';

class TeamSummary {
  const TeamSummary({
    required this.teamId,
    required this.name,
    required this.ownerSessionId,
    required this.createdAt,
    this.description = '',
  });

  factory TeamSummary.fromJson(Map<String, dynamic> json) => TeamSummary(
    teamId: (json['teamId'] as String?) ?? '',
    name: (json['name'] as String?) ?? '',
    description: (json['description'] as String?) ?? '',
    ownerSessionId: (json['ownerSessionId'] as String?) ?? '',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
  );

  final String teamId;
  final String name;
  final String description;
  final String ownerSessionId;
  final int createdAt;
}

class TeamMember {
  const TeamMember({
    required this.sessionId,
    required this.role,
    required this.joinedAt,
  });

  factory TeamMember.fromJson(Map<String, dynamic> json) => TeamMember(
    sessionId: (json['sessionId'] as String?) ?? '',
    role: (json['role'] as String?) ?? 'member',
    joinedAt: (json['joinedAt'] as num?)?.toInt() ?? 0,
  );

  final String sessionId;
  final String role;
  final int joinedAt;
}

class TeamMessage {
  const TeamMessage({
    required this.seq,
    required this.messageId,
    required this.fromSessionId,
    required this.toSessionId,
    required this.body,
    required this.createdAt,
  });

  factory TeamMessage.fromJson(Map<String, dynamic> json) => TeamMessage(
    seq: (json['seq'] as num?)?.toInt() ?? 0,
    messageId: (json['messageId'] as String?) ?? '',
    fromSessionId: (json['fromSessionId'] as String?) ?? '',
    toSessionId: (json['toSessionId'] as String?) ?? '*',
    body: (json['body'] as String?) ?? '',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
  );

  final int seq;
  final String messageId;
  final String fromSessionId;
  final String toSessionId;
  final String body;
  final int createdAt;
}

class TeamTask {
  const TeamTask({
    required this.taskId,
    required this.title,
    required this.status,
    required this.creatorSessionId,
    required this.createdAt,
    required this.updatedAt,
    this.description = '',
    this.ownerSessionId = '',
    this.summary = '',
  });

  factory TeamTask.fromJson(Map<String, dynamic> json) => TeamTask(
    taskId: (json['taskId'] as String?) ?? '',
    title: (json['title'] as String?) ?? '',
    description: (json['description'] as String?) ?? '',
    status: (json['status'] as String?) ?? 'open',
    creatorSessionId: (json['creatorSessionId'] as String?) ?? '',
    ownerSessionId: (json['ownerSessionId'] as String?) ?? '',
    summary: (json['summary'] as String?) ?? '',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );

  final String taskId;
  final String title;
  final String description;
  final String status;
  final String creatorSessionId;
  final String ownerSessionId;
  final String summary;
  final int createdAt;
  final int updatedAt;
}

class TeamDetail {
  const TeamDetail({
    required this.team,
    required this.members,
    required this.messages,
    required this.tasks,
  });

  factory TeamDetail.fromJson(Map<String, dynamic> json) {
    final rawTeam = json['team'];
    final teamMap = rawTeam is Map
        ? Map<String, dynamic>.from(rawTeam)
        : <String, dynamic>{};
    return TeamDetail(
      team: TeamSummary.fromJson(teamMap),
      members: [
        for (final e in (json['members'] as List?) ?? const [])
          TeamMember.fromJson(Map<String, dynamic>.from(e as Map)),
      ],
      messages: [
        for (final e in (json['messages'] as List?) ?? const [])
          TeamMessage.fromJson(Map<String, dynamic>.from(e as Map)),
      ],
      tasks: [
        for (final e in (json['tasks'] as List?) ?? const [])
          TeamTask.fromJson(Map<String, dynamic>.from(e as Map)),
      ],
    );
  }

  final TeamSummary team;
  final List<TeamMember> members;
  final List<TeamMessage> messages;
  final List<TeamTask> tasks;
}

/// Thin repository over host-go /teams endpoints.
class TeamsRepository {
  const TeamsRepository({required this.client});

  final RuyiApiClient client;

  Future<List<TeamSummary>> listTeams() async {
    final res = await client.requestJson('GET', '/teams');
    return [
      for (final e in (res['teams'] as List?) ?? const [])
        TeamSummary.fromJson(Map<String, dynamic>.from(e as Map)),
    ];
  }

  Future<TeamDetail> getTeam(String teamId) async {
    final res = await client.requestJson(
      'GET',
      '/teams/${Uri.encodeComponent(teamId)}',
    );
    return TeamDetail.fromJson(res);
  }

  Future<TeamDetail> createTeam({
    required String name,
    required String ownerSessionId,
    String description = '',
    String teamId = '',
  }) async {
    final body = <String, dynamic>{
      'name': name.trim(),
      'description': description.trim(),
      'ownerSessionId': ownerSessionId.trim(),
      if (teamId.trim().isNotEmpty) 'teamId': teamId.trim(),
    };
    final res = await client.requestJson('POST', '/teams', body: body);
    return TeamDetail.fromJson(res);
  }

  Future<void> addMember({
    required String teamId,
    required String sessionId,
    String role = 'member',
  }) async {
    await client.requestJson(
      'POST',
      '/teams/${Uri.encodeComponent(teamId)}/members',
      body: <String, dynamic>{
        'sessionId': sessionId.trim(),
        'role': role.trim().isEmpty ? 'member' : role.trim(),
      },
    );
  }

  Future<void> sendMessage({
    required String teamId,
    required String fromSessionId,
    required String toSessionId,
    required String body,
  }) async {
    await client.requestJson(
      'POST',
      '/teams/${Uri.encodeComponent(teamId)}/messages',
      body: <String, dynamic>{
        'fromSessionId': fromSessionId,
        'toSessionId': toSessionId,
        'body': body.trim(),
      },
    );
  }

  Future<void> createTask({
    required String teamId,
    required String creatorSessionId,
    required String title,
    String description = '',
  }) async {
    await client.requestJson(
      'POST',
      '/teams/${Uri.encodeComponent(teamId)}/tasks',
      body: <String, dynamic>{
        'creatorSessionId': creatorSessionId,
        'title': title.trim(),
        'description': description.trim(),
      },
    );
  }

  Future<void> claimTask({
    required String teamId,
    required String taskId,
    required String sessionId,
  }) async {
    await client.requestJson(
      'POST',
      '/teams/${Uri.encodeComponent(teamId)}/tasks/${Uri.encodeComponent(taskId)}/claim',
      body: <String, dynamic>{'sessionId': sessionId},
    );
  }

  Future<void> completeTask({
    required String teamId,
    required String taskId,
    required String sessionId,
    String summary = '',
  }) => _finishTask(teamId, taskId, sessionId, summary, complete: true);

  Future<void> failTask({
    required String teamId,
    required String taskId,
    required String sessionId,
    String summary = '',
  }) => _finishTask(teamId, taskId, sessionId, summary, complete: false);

  Future<void> _finishTask(
    String teamId,
    String taskId,
    String sessionId,
    String summary, {
    required bool complete,
  }) async {
    if (complete) {
      await client.requestJson(
        'POST',
        '/teams/${Uri.encodeComponent(teamId)}/tasks/${Uri.encodeComponent(taskId)}/complete',
        body: <String, dynamic>{
          'sessionId': sessionId,
          'summary': summary.trim(),
        },
      );
    } else {
      await client.requestJson(
        'POST',
        '/teams/${Uri.encodeComponent(teamId)}/tasks/${Uri.encodeComponent(taskId)}/fail',
        body: <String, dynamic>{
          'sessionId': sessionId,
          'summary': summary.trim(),
        },
      );
    }
  }
}
