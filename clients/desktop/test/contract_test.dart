import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/features/workbench/data/models/workbench_dtos.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';
import 'package:ruyi_desktop/features/workbench/domain/usecases/event_projector.dart';

Map<String, dynamic> _loadProtocolJson(String relativePath) {
  final file = File('../../protocol/$relativePath');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Expected shared contract file at ${file.path}',
  );
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  group('protocol/events/catalog.json contract', () {
    late Map<String, dynamic> catalog;
    late List<String> eventTypes;
    late List<String> surfaceEventTypes;

    setUpAll(() {
      catalog = _loadProtocolJson('events/catalog.json');
      eventTypes = (catalog['eventTypes'] as List<dynamic>)
          .map((e) => e.toString())
          .toList(growable: false);
      surfaceEventTypes = (catalog['surfaceEventTypes'] as List<dynamic>)
          .map((e) => e.toString())
          .toList(growable: false);
    });

    test('surfaceEventTypes are a non-empty subset of eventTypes', () {
      expect(eventTypes, isNotEmpty);
      expect(surfaceEventTypes, isNotEmpty);
      for (final surfaceType in surfaceEventTypes) {
        expect(
          eventTypes,
          contains(surfaceType),
          reason: 'surfaceEventType "$surfaceType" missing from eventTypes',
        );
      }
    });

    test('WorkbenchDtos.eventFromJson & EventProjector accept every catalog event type', () {
      const projector = EventProjector();
      var lastSeq = -1;
      var turnRunning = false;
      var turn = 0;
      var step = 0;
      var preset = 'build';
      var approvalPolicy = 'ask';
      var activeModel = '';
      String? lastPreSnapId;
      int? lastPreSnapSeq;
      int? stagedRevertSeq;

      for (var i = 0; i < eventTypes.length; i++) {
        final type = eventTypes[i];
        final event = WorkbenchDtos.eventFromJson({
          'seq': i,
          'time': 1700000000000 + i,
          'type': type,
          'data': <String, dynamic>{
            'turn': 1,
            'step': 1,
            'phase': 'pre',
            'snapshotId': 'snap_0',
            'targetSeq': 0,
            'content': 'sample',
            'toolName': 'read',
            'resource': 'README.md',
            'jobId': 'job_1',
            'kind': 'shell',
            'exitCode': 0,
            'key': 'preset',
            'value': 'plan',
            'rule': 'repeat_call',
            'action': 'L1',
            'strategy': 'mechanical',
            'question': 'Continue?',
            'reason': 'completed',
          },
        });

        expect(event.seq, i);
        expect(event.type, type);

        final out = projector.applyBatch(
          events: [event],
          lastSeq: lastSeq,
          turnRunning: turnRunning,
          turn: turn,
          step: step,
          preset: preset,
          approvalPolicy: approvalPolicy,
          activeModel: activeModel,
          lastPreSnapId: lastPreSnapId,
          lastPreSnapSeq: lastPreSnapSeq,
          stagedRevertSeq: stagedRevertSeq,
        );

        lastSeq = event.seq;
        turnRunning = out.turnRunning;
        turn = out.turn;
        step = out.step;
        preset = out.preset;
        approvalPolicy = out.approvalPolicy;
        activeModel = out.activeModel;
        lastPreSnapId = out.lastPreSnapId;
        lastPreSnapSeq = out.lastPreSnapSeq;
        stagedRevertSeq = out.stagedRevertSeq;
      }

      expect(lastSeq, eventTypes.length - 1);
      expect(preset, 'plan');
      expect(lastPreSnapId, 'snap_0');
    });

    test('user-visible surface events project to timeline cards', () {
      const projector = EventProjector();
      final samples = <String, Map<String, dynamic>>{
        'user/message': {'content': 'hello'},
        'assistant/message': {
          'message': {
            'content': [
              {'type': 'text', 'text': 'hi'},
            ],
          },
        },
        'tool/result': {
          'message': {'content': 'ok', 'isError': false},
        },
        'compaction/summary': {'strategy': 'model'},
      };

      for (final entry in samples.entries) {
        expect(surfaceEventTypes, contains(entry.key));
        final out = projector.applyBatch(
          events: [
            EventEntity(seq: 1, time: 1, type: entry.key, data: entry.value),
          ],
          lastSeq: 0,
          turnRunning: true,
          turn: 1,
          step: 1,
          preset: 'build',
          approvalPolicy: 'ask',
          activeModel: '',
          lastPreSnapId: null,
          lastPreSnapSeq: null,
          stagedRevertSeq: null,
        );
        expect(
          out.newCards,
          isNotEmpty,
          reason: 'Expected ${entry.key} to produce at least one timeline card',
        );
      }
    });
  });

  group('protocol/ehabi/methods.json boundary metadata', () {
    test('pins protocolVersion 1 and 16 MiB frame limit', () {
      final ehabi = _loadProtocolJson('ehabi/methods.json');
      expect(ehabi['protocolVersion'], '1');
      expect(ehabi['transport'], 'ndjson-stdio');
      expect(ehabi['maxFrameBytes'], 16 * 1024 * 1024);
      final methods = ehabi['methods'] as Map<String, dynamic>;
      expect(methods.keys, containsAll([
        'ehabi.initialize',
        'log.append',
        'log.read',
        'inbox.claim',
        'llm.call',
        'permission.ask',
        'question.ask',
        'policy.get',
      ]));
    });
  });

  group('WorkbenchDtos contract mapping & defaults', () {
    test('providerFromJson & modelFromJson preserve all fields', () {
      final provider = WorkbenchDtos.providerFromJson({
        'id': 'deepseek',
        'name': 'DeepSeek',
        'baseUrl': 'https://api.deepseek.com',
        'configured': true,
        'authSource': 'auth-file',
        'authOptional': false,
        'modelCount': 2,
      });
      expect(provider.id, 'deepseek');
      expect(provider.configured, isTrue);
      expect(provider.authSource, 'auth-file');
      expect(provider.modelCount, 2);

      final model = WorkbenchDtos.modelFromJson({
        'id': 'deepseek/deepseek-flash',
        'providerId': 'deepseek',
        'modelId': 'deepseek-flash',
        'name': 'DeepSeek Flash',
        'configured': true,
        'contextLimit': 128000,
        'reasoning': true,
        'toolCall': true,
      });
      expect(model.id, 'deepseek/deepseek-flash');
      expect(model.contextLimit, 128000);
      expect(model.reasoning, isTrue);
      expect(model.toolCall, isTrue);
    });

    test('policyFromJson accepts ADR 0007 pol.v2 policyDigest format', () {
      final policy = WorkbenchDtos.policyFromJson({
        'policyDigest': 'pol.v2:ses_1:12',
        'preset': 'build',
        'approval': 'ask',
        'route': 'deepseek/deepseek-flash',
        'savedRules': [
          {'ruleId': 'r_1', 'action': 'shell.exec', 'resource': 'go test *'},
        ],
      });
      expect(policy.policyDigest, 'pol.v2:ses_1:12');
      expect(policy.preset, 'build');
      expect(policy.route, 'deepseek/deepseek-flash');
      expect(policy.savedRules, hasLength(1));
      expect(
        WorkbenchDtos.ruleToJson(policy.savedRules.first),
        {'ruleId': 'r_1', 'action': 'shell.exec', 'resource': 'go test *'},
      );
    });

    test('session, approval, question, snapshot, revert, job, metrics DTOs handle full & minimal payloads', () {
      final session = WorkbenchDtos.sessionFromJson({
        'sessionId': 'ses_1',
        'workspaceRoots': ['/tmp/ws'],
        'createdAt': 100,
        'updatedAt': 200,
        'mode': 'dry-run',
        'title': 'Demo',
      });
      expect(session.mode, 'dry-run');
      expect(session.workspaceRoots, ['/tmp/ws']);

      final approval = WorkbenchDtos.approvalFromJson({
        'approvalId': 'apr_1',
        'toolName': 'shell.exec',
        'action': 'exec',
        'resource': 'rm -rf dist',
        'suggestedRule': {'action': 'shell.exec', 'resource': 'rm -rf *'},
        'createdAt': 123,
      });
      expect(approval.suggestedRule?.resource, 'rm -rf *');

      final question = WorkbenchDtos.questionFromJson({
        'questionId': 'q_1',
        'questions': [
          {
            'header': 'Mode',
            'question': 'Which mode?',
            'options': [
              {'label': 'Safe'},
              'Fast',
            ],
          },
        ],
      });
      expect(question.prompt, 'Mode: Which mode?');
      expect(question.options, ['Safe', 'Fast']);

      final snap = WorkbenchDtos.snapshotFromJson({
        'snapshotId': 'snap_1',
        'sessionId': 'ses_1',
        'turn': 2,
        'step': 3,
        'phase': 'pre',
        'repoOid': 'abc123',
      });
      expect(snap.phase, 'pre');

      final revert = WorkbenchDtos.revertFromJson({
        'sessionId': 'ses_1',
        'targetSeq': 4,
        'snapshotId': 'snap_1',
        'status': 'staged',
        'redoSnapshotId': 'snap_redo',
      });
      expect(revert.redoSnapshotId, 'snap_redo');

      final job = WorkbenchDtos.jobFromJson({
        'jobId': 'job_1',
        'sessionId': 'ses_1',
        'kind': 'pty',
        'status': 'running',
      });
      expect(job.command, 'pty · job_1');

      final jobOut = WorkbenchDtos.jobOutputFromJson({
        'content': 'ok\n',
        'offset': 0,
        'nextOffset': 3,
        'totalBytes': 3,
        'truncated': false,
        'eof': true,
      });
      expect(jobOut.eof, isTrue);

      final metrics = WorkbenchDtos.metricsFromJson({
        'eventCount': 5,
        'toolResults': 1,
        'errors': 0,
        'compactions': 2,
        'seriesStartsTotal': 3,
        'tokens': {'input': 100, 'output': 50, 'cacheRead': 40, 'cacheWrite': 10, 'context': 150},
        'cache': {'hitRate': 0.4, 'cacheReported': true},
        'throughput': {'llmDurationMs': 2000},
        'cost': {'totalUsd': 0.002},
        'quality': {'turns': 1, 'steps': 2},
      });
      expect(metrics.tps, closeTo(25.0, 0.001));
      expect(metrics.contextTokens, 150);
      expect(metrics.cacheWriteTokens, 10);
      expect(metrics.uncachedInputTokens, 50);
      expect(metrics.compactions, 2);
      expect(metrics.seriesStartsTotal, 3);

      // Minimal payloads fall back safely without throwing.
      expect(WorkbenchDtos.sessionFromJson({}).mode, 'real');
      expect(WorkbenchDtos.policyFromJson({}).preset, 'build');
      expect(WorkbenchDtos.metricsFromJson({}).tps, 0.0);
    });
  });
}
