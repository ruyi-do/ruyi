part of 'extensions_settings_pane.dart';

const List<String> kExtensionKinds = <String>['skill', 'hook', 'tool', 'agent'];

const List<String> kExtensionCapabilities = <String>[
  'fs.read',
  'fs.write',
  'shell.exec',
  'lsp.query',
  'mcp.call',
  'question.ask',
];

const List<String> kExtensionHookTools = <String>[
  'write',
  'edit',
  'patch',
  'shell',
  'read',
  'list_dir',
  'glob',
  'grep',
  'skill',
];

const List<String> kExtensionHookEvents = <String>[
  'preTool',
  'postTool',
  'userPromptSubmit',
  'stop',
  'preLLM',
  'postLLM',
];

bool _extensionHookEventUsesTools(String event) =>
    event == 'preTool' || event == 'postTool';

const List<String> kSubagentToolNames = <String>[
  'read',
  'write',
  'edit',
  'patch',
  'shell',
  'lsp',
  'question',
];

const Set<String> kSubagentReadonlyTools = <String>{'read', 'lsp', 'question'};

final RegExp _subagentIdPattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$');

String _subagentErrorMessage(Object error) {
  if (error is RuyiApiException) {
    try {
      final decoded = jsonDecode(error.body);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map &&
            err['message'] is String &&
            (err['message'] as String).isNotEmpty) {
          return err['message'] as String;
        }
        if (decoded['message'] is String &&
            (decoded['message'] as String).isNotEmpty) {
          return decoded['message'] as String;
        }
      }
    } on FormatException {
      // Fall back to the shared error mapper below.
    }
  }
  return humanizeError(error);
}

class ExtensionConfigEntry {
  const ExtensionConfigEntry({
    required this.id,
    required this.name,
    this.version = '0.1.0',
    this.description = '',
    required this.kind,
    this.capabilities = const <String>[],
    this.enabled = true,
    this.editable = true,
    this.maxSteps = 0,
    this.maxJobs = 0,
    this.maxFrameBytes = 0,
    this.event = '',
    this.tools = const <String>[],
    this.command = '',
    this.skillPath = '',
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String kind;
  final List<String> capabilities;
  final bool enabled;
  final bool editable;
  final int maxSteps;
  final int maxJobs;
  final int maxFrameBytes;
  final String event;
  final List<String> tools;
  final String command;
  final String skillPath;

  factory ExtensionConfigEntry.fromJson(Map<String, dynamic> json) {
    final limits = json['limits'];
    final limitMap = limits is Map
        ? limits.map((key, value) => MapEntry(key.toString(), value))
        : const <String, dynamic>{};
    int intValue(Object? value) => value is num ? value.toInt() : 0;
    String stringValue(Object? value) => value is String ? value : '';
    List<String> listValue(Object? value) => value is List
        ? value.map((entry) => entry.toString()).toList(growable: false)
        : const <String>[];

    return ExtensionConfigEntry(
      id: stringValue(json['id']),
      name: stringValue(json['name']),
      version: stringValue(json['version']).isEmpty
          ? '0.1.0'
          : stringValue(json['version']),
      description: stringValue(json['description']),
      kind: stringValue(json['kind']).isEmpty
          ? 'tool'
          : stringValue(json['kind']),
      capabilities: listValue(json['capabilities']),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      editable: json['editable'] is bool ? json['editable'] as bool : true,
      maxSteps: intValue(limitMap['maxSteps']),
      maxJobs: intValue(limitMap['maxJobs']),
      maxFrameBytes: intValue(limitMap['maxFrameBytes']),
      event: stringValue(json['event']),
      tools: listValue(json['tools']),
      command: stringValue(json['command']),
      skillPath: stringValue(json['skillPath']),
    );
  }

  Map<String, dynamic> toJson() {
    final limits = <String, dynamic>{
      if (maxSteps > 0) 'maxSteps': maxSteps,
      if (maxJobs > 0) 'maxJobs': maxJobs,
      if (maxFrameBytes > 0) 'maxFrameBytes': maxFrameBytes,
    };
    return <String, dynamic>{
      'id': id,
      'name': name,
      'version': version,
      if (description.isNotEmpty) 'description': description,
      'kind': kind,
      if (capabilities.isNotEmpty) 'capabilities': capabilities,
      'enabled': enabled,
      if (limits.isNotEmpty) 'limits': limits,
      if (kind == 'hook') 'event': event,
      if (kind == 'hook' && tools.isNotEmpty) 'tools': tools,
      if (kind == 'hook') 'command': command,
      if (kind == 'skill') 'skillPath': skillPath,
    };
  }

  ExtensionConfigEntry copyWith({
    String? id,
    String? name,
    String? version,
    String? description,
    String? kind,
    List<String>? capabilities,
    bool? enabled,
    bool? editable,
    int? maxSteps,
    int? maxJobs,
    int? maxFrameBytes,
    String? event,
    List<String>? tools,
    String? command,
    String? skillPath,
  }) {
    return ExtensionConfigEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      version: version ?? this.version,
      description: description ?? this.description,
      kind: kind ?? this.kind,
      capabilities: capabilities ?? this.capabilities,
      enabled: enabled ?? this.enabled,
      editable: editable ?? this.editable,
      maxSteps: maxSteps ?? this.maxSteps,
      maxJobs: maxJobs ?? this.maxJobs,
      maxFrameBytes: maxFrameBytes ?? this.maxFrameBytes,
      event: event ?? this.event,
      tools: tools ?? this.tools,
      command: command ?? this.command,
      skillPath: skillPath ?? this.skillPath,
    );
  }
}

class SubagentManifestEntry {
  const SubagentManifestEntry({
    required this.id,
    required this.name,
    this.description = '',
    this.model = '',
    this.maxSteps = 0,
    this.readonly = false,
    this.systemPrompt = '',
    this.allowedTools = const <String>[],
    this.editable = false,
  });

  final String id;
  final String name;
  final String description;
  final String model;
  final int maxSteps;
  final bool readonly;
  final String systemPrompt;
  final List<String> allowedTools;
  final bool editable;

  factory SubagentManifestEntry.fromJson(Map<String, dynamic> json) {
    String stringValue(Object? value) => value is String ? value : '';
    final rawTools = json['allowedTools'];
    return SubagentManifestEntry(
      id: stringValue(json['id']),
      name: stringValue(json['name']),
      description: stringValue(json['description']),
      model: stringValue(json['model']),
      maxSteps: json['maxSteps'] is num ? (json['maxSteps'] as num).toInt() : 0,
      readonly: json['readonly'] == true,
      systemPrompt: stringValue(json['systemPrompt']),
      allowedTools: rawTools is List
          ? rawTools.map((entry) => entry.toString()).toList(growable: false)
          : const <String>[],
      editable: json['editable'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      if (description.isNotEmpty) 'description': description,
      if (model.isNotEmpty) 'model': model,
      'maxSteps': maxSteps,
      'readonly': readonly,
      'systemPrompt': systemPrompt,
      if (allowedTools.isNotEmpty) 'allowedTools': allowedTools,
    };
  }
}

