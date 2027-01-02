import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'sse_frame_decoder.dart';

Map<String, dynamic>? _toJsonObject(Object? decoded) {
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  return null;
}

Map<String, dynamic> _decodeJsonMap(String text) {
  return _toJsonObject(jsonDecode(text)) ?? <String, dynamic>{};
}

Map<String, dynamic>? _tryDecodeJsonObject(String text) {
  try {
    return _toJsonObject(jsonDecode(text));
  } catch (_) {
    return null;
  }
}

class RuyiApiException implements Exception {
  const RuyiApiException(this.statusCode, this.path, this.body);

  final int statusCode;
  final String path;
  final String body;

  @override
  String toString() => 'RuyiApiException($statusCode, $path): $body';
}

/// Low-level HTTP + SSE transport client over host-go's 39 routes.
class RuyiApiClient {
  RuyiApiClient({
    required String baseUrl,
    this.clientToken,
    HttpClient? httpClient,
  }) : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
       _http = httpClient ?? HttpClient();

  final String baseUrl;
  final String? clientToken;
  final HttpClient _http;
  bool _closed = false;
  static const int _isolateDecodeThreshold = 64 * 1024;

  void close() {
    if (_closed) return;
    _closed = true;
    _http.close(force: true);
  }

  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final req = await _openRequest(method, path, body: body, timeout: timeout);
    final res = await req.close().timeout(timeout);
    final text = await _readText(res, timeout);
    _throwForErrorStatus(res.statusCode, path, text);
    if (text.trim().isEmpty) return <String, dynamic>{};
    if (text.length >= _isolateDecodeThreshold) {
      return await Isolate.run(() => _decodeJsonMap(text));
    }
    return _decodeJsonMap(text);
  }

  Future<String> requestText(
    String method,
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final req = await _openRequest(method, path, timeout: timeout);
    final res = await req.close().timeout(timeout);
    final text = await _readText(res, timeout);
    _throwForErrorStatus(res.statusCode, path, text);
    return text;
  }

  /// Fetches raw bytes (e.g. GET /blobs/{hash} for attachment thumbnails).
  Future<Uint8List> requestBytes(
    String method,
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final req = await _openRequest(method, path, timeout: timeout);
    final res = await req.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    if (!_isSuccess(res.statusCode)) {
      throw RuyiApiException(
        res.statusCode,
        path,
        utf8.decode(builder.takeBytes()),
      );
    }
    return builder.takeBytes();
  }

  Future<HttpClientRequest> _openRequest(
    String method,
    String path, {
    Object? body,
    required Duration timeout,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri).timeout(timeout);
    _applyAuthentication(req.headers);
    if (body != null) {
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      req.add(utf8.encode(jsonEncode(body)));
    }
    return req;
  }

  Future<String> _readText(HttpClientResponse response, Duration timeout) =>
      utf8.decodeStream(response).timeout(timeout);

  void _applyAuthentication(HttpHeaders headers) {
    final token = clientToken;
    if (token != null && token.isNotEmpty) {
      headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
  }

  static bool _isSuccess(int statusCode) =>
      statusCode >= 200 && statusCode < 300;

  static void _throwForErrorStatus(int statusCode, String path, String body) {
    if (!_isSuccess(statusCode)) {
      throw RuyiApiException(statusCode, path, body);
    }
  }

  Future<Map<String, dynamic>> health() =>
      requestJson('GET', '/health', timeout: const Duration(seconds: 3));

  Future<Map<String, dynamic>> reloadProviders() =>
      requestJson('POST', '/providers/reload');

  Future<Map<String, dynamic>> providersHealth() =>
      requestJson('GET', '/providers/health');

  Future<Map<String, dynamic>> testProvider(Map<String, dynamic> body) =>
      requestJson('POST', '/providers/test', body: body);

  Future<Map<String, dynamic>> upsertProvider(
    String id,
    Map<String, dynamic> body,
  ) => requestJson('PUT', '/providers/${Uri.encodeComponent(id)}', body: body);

  Future<Map<String, dynamic>> deleteProvider(String id) =>
      requestJson('DELETE', '/providers/${Uri.encodeComponent(id)}');

  /// Opens an SSE subscription starting strictly after [afterSeq].
  Stream<Map<String, dynamic>> subscribeRaw(
    String sessionId, {
    int afterSeq = -1,
    Duration connectTimeout = const Duration(seconds: 10),
  }) {
    late StreamController<Map<String, dynamic>> controller;
    HttpClientRequest? activeReq;
    StreamSubscription<SseFrame>? lineSub;
    var cancelled = false;
    var lastSeq = afterSeq;

    Future<void> start() async {
      try {
        final connection = await _openSseConnection(
          '/sessions/${Uri.encodeComponent(sessionId)}/stream?after=$lastSeq',
          connectTimeout: connectTimeout,
          lastEventId: lastSeq >= 0 ? '$lastSeq' : null,
          onRequest: (request) => activeReq = request,
        );
        if (cancelled) {
          activeReq?.abort();
          return;
        }

        lineSub = _decodeFrames(connection.response).listen(
          (frame) {
            final map = _tryDecodeJsonObject(frame.data);
            if (map == null || controller.isClosed) return;

            if (frame.event == 'stream.delta') {
              controller.add(<String, dynamic>{
                'seq': -1,
                'time': 0,
                'type': 'stream.delta',
                'data': map,
              });
              return;
            }
            final seq = (map['seq'] as num?)?.toInt() ?? -1;
            if (seq > lastSeq) {
              lastSeq = seq;
              controller.add(map);
            }
          },
          onError: (Object err, StackTrace st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(err, st);
            }
          },
          onDone: () {
            if (!controller.isClosed) {
              controller.close();
            }
          },
          cancelOnError: true,
        );
      } catch (err, st) {
        if (!cancelled && !controller.isClosed) {
          controller.addError(err, st);
          await controller.close();
        }
      }
    }

    controller = StreamController<Map<String, dynamic>>(
      onListen: start,
      onCancel: () async {
        cancelled = true;
        final sub = lineSub;
        lineSub = null;
        try {
          await sub?.cancel();
        } on Object {
          // Socket teardown (e.g. HttpClient.close(force: true)) can surface
          // an HttpException from the cancelled frame subscription.
        }
        activeReq?.abort();
      },
    );
    return controller.stream;
  }

  /// Opens a raw SSE stream for any host path returning text/event-stream.
  Stream<({String event, Map<String, dynamic> data})> subscribeSse(
    String pathAndQuery, {
    Duration connectTimeout = const Duration(seconds: 10),
  }) {
    late StreamController<({String event, Map<String, dynamic> data})>
    controller;
    HttpClientRequest? activeReq;
    StreamSubscription<SseFrame>? lineSub;
    var cancelled = false;

    Future<void> start() async {
      try {
        final connection = await _openSseConnection(
          pathAndQuery,
          connectTimeout: connectTimeout,
          onRequest: (request) => activeReq = request,
        );
        if (cancelled) {
          activeReq?.abort();
          return;
        }

        lineSub = _decodeFrames(connection.response).listen(
          (frame) {
            final data = _tryDecodeJsonObject(frame.data);
            if (data != null && !controller.isClosed) {
              controller.add((event: frame.event, data: data));
            }
          },
          onError: (Object err, StackTrace st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(err, st);
            }
          },
          onDone: () {
            if (!controller.isClosed) {
              controller.close();
            }
          },
          cancelOnError: true,
        );
      } catch (err, st) {
        if (!cancelled && !controller.isClosed) {
          controller.addError(err, st);
          await controller.close();
        }
      }
    }

    controller = StreamController<({String event, Map<String, dynamic> data})>(
      onListen: start,
      onCancel: () async {
        cancelled = true;
        final sub = lineSub;
        lineSub = null;
        try {
          await sub?.cancel();
        } on Object {
          // Socket teardown (e.g. HttpClient.close(force: true)) can surface
          // an HttpException from the cancelled frame subscription.
        }
        activeReq?.abort();
      },
    );
    return controller.stream;
  }

  /// Opens the lightweight cross-session summary SSE stream.
  Stream<({String event, Map<String, dynamic> data})> subscribeSummariesRaw({
    Duration connectTimeout = const Duration(seconds: 10),
  }) =>
      subscribeSse('/sessions/summary/stream', connectTimeout: connectTimeout);

  Future<_SseConnection> _openSseConnection(
    String pathAndQuery, {
    required Duration connectTimeout,
    required void Function(HttpClientRequest request) onRequest,
    String? lastEventId,
  }) async {
    final uri = Uri.parse('$baseUrl$pathAndQuery');
    final request = await _http.getUrl(uri).timeout(connectTimeout);
    onRequest(request);
    request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
    if (lastEventId != null) {
      request.headers.set('Last-Event-ID', lastEventId);
    }
    _applyAuthentication(request.headers);

    final response = await request.close().timeout(connectTimeout);
    if (!_isSuccess(response.statusCode)) {
      final body = await _readText(response, connectTimeout);
      throw RuyiApiException(response.statusCode, uri.path, body);
    }
    return _SseConnection(response);
  }

  static Stream<SseFrame> _decodeFrames(HttpClientResponse response) async* {
    final decoder = SseFrameDecoder();
    await for (final line
        in response.transform(utf8.decoder).transform(const LineSplitter())) {
      final frame = decoder.decodeLine(line);
      if (frame != null) yield frame;
    }
    final finalFrame = decoder.finish();
    if (finalFrame != null) yield finalFrame;
  }
}

class _SseConnection {
  const _SseConnection(this.response);

  final HttpClientResponse response;
}
