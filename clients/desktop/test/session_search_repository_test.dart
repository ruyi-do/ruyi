import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/network/ruyi_api_client_manager.dart';
import 'package:ruyi_desktop/features/workbench/data/repositories/workbench_repository_impl.dart';
import 'package:ruyi_desktop/features/workbench/domain/entities/workbench_entities.dart';

void main() {
  test('searchSessionMessages calls /sessions/search and parses hits', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final requests = <Uri>[];
    server.listen((req) async {
      requests.add(req.uri);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'query': req.uri.queryParameters['q'],
        'count': 2,
        'hasMore': true,
        'nextOffset': 2,
        'results': [
          {
            'sessionId': 'ses_a',
            'sessionTitle': 'Deploy notes',
            'seq': 7,
            'type': 'assistant/message',
            'role': 'assistant',
            'snippet': '…deploy the service…',
          },
          {
            'sessionId': 'ses_b',
            'sessionTitle': '',
            'seq': 0,
            'type': 'tool/result',
            'snippet': 'tool deploy output',
          },
          {'sessionId': '', 'snippet': 'dropped because sessionId is empty'},
          'not-a-map',
        ],
      }));
      await req.response.close();
    });

    final manager = RuyiApiClientManager();
    manager.configure(
      baseUrl: 'http://${server.address.address}:${server.port}',
      token: 'tok',
    );
    final repo = WorkbenchRepositoryImpl(apiManager: manager);

    final hits = await repo.searchSessionMessages('fix 登录 bug', limit: 8);

    expect(requests, hasLength(1));
    expect(requests.single.path, '/sessions/search');
    expect(requests.single.queryParameters['q'], 'fix 登录 bug');
    expect(requests.single.queryParameters['limit'], '8');
    expect(requests.single.queryParameters['offset'], '0');
    expect(hits, hasLength(2));
    expect(
      hits[0],
      const SessionSearchHitEntity(
        sessionId: 'ses_a',
        sessionTitle: 'Deploy notes',
        seq: 7,
        type: 'assistant/message',
        snippet: '…deploy the service…',
      ),
    );
    expect(hits[1].sessionId, 'ses_b');
    expect(hits[1].sessionTitle, '');
    expect(hits[1].seq, 0);
    expect(hits[1].type, 'tool/result');
    expect(hits[1].snippet, 'tool deploy output');
  });

  test('searchSessionMessagesPage forwards filter and offset metadata', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final requests = <Uri>[];
    server.listen((req) async {
      requests.add(req.uri);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'query': 'deploy',
        'count': 1,
        'hasMore': true,
        'nextOffset': 41,
        'results': [
          {
            'sessionId': 'ses_tool',
            'sessionTitle': 'Deploy notes',
            'seq': 9,
            'type': 'tool/result',
            'snippet': 'deploy output',
          },
        ],
      }));
      await req.response.close();
    });

    final manager = RuyiApiClientManager();
    manager.configure(
      baseUrl: 'http://${server.address.address}:${server.port}',
      token: 'tok',
    );
    final repo = WorkbenchRepositoryImpl(apiManager: manager);

    final page = await repo.searchSessionMessagesPage(
      'deploy',
      limit: 20,
      offset: 20,
      type: 'tool',
    );

    expect(requests.single.queryParameters['q'], 'deploy');
    expect(requests.single.queryParameters['limit'], '20');
    expect(requests.single.queryParameters['offset'], '20');
    expect(requests.single.queryParameters['type'], 'tool');
    expect(page.hasMore, isTrue);
    expect(page.nextOffset, 41);
    expect(page.hits, hasLength(1));
    expect(page.hits.single.sessionId, 'ses_tool');
  });

  test('empty query returns no hits without an HTTP request', () async {
    // No client configured: requireClient() would throw if the method tried to call the host.
    final repo = WorkbenchRepositoryImpl(apiManager: RuyiApiClientManager());
    expect(await repo.searchSessionMessages('   '), isEmpty);
  });
}
