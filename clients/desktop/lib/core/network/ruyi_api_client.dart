import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

Map<String, dynamic> _decodeJsonMap(String text) {
  final decoded = jsonDecode(text);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  return <String, dynamic>{};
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
  })  : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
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
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri).timeout(timeout);
    if (body != null) {
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    }
    if (clientToken != null && clientToken!.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clientToken');
    }
    if (body != null) {
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close().timeout(timeout);
    final text = await utf8.decodeStream(res).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RuyiApiException(res.statusCode, path, text);
    }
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
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri).timeout(timeout);
    if (clientToken != null && clientToken!.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clientToken');
    }
    final res = await req.close().timeout(timeout);
    final text = await utf8.decodeStream(res).timeout(timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RuyiApiException(res.statusCode, path, text);
    }
    return text;
  }

  /// Fetches raw bytes (e.g. GET /blobs/{hash} for attachment thumbnails).
  Future<Uint8List> requestBytes(
    String method,
    String path, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final req = await _http.openUrl(method, uri).timeout(timeout);
    if (clientToken != null && clientToken!.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clientToken');
    }
    final res = await req.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RuyiApiException(res.statusCode, path, utf8.decode(builder.takeBytes()));
    }
    return builder.takeBytes();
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
  ) =>
      requestJson('PUT', '/providers/${Uri.encodeComponent(id)}', body: body);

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
    StreamSubscription<String>? lineSub;
    var cancelled = false;
    var lastSeq = afterSeq;

    Future<void> start() async {
      try {
        final uri = Uri.parse(
          '$baseUrl/sessions/${Uri.encodeComponent(sessionId)}/stream?after=$lastSeq',
        );
        final req = await _http.getUrl(uri).timeout(connectTimeout);
        activeReq = req;
        req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        if (lastSeq >= 0) {
          req.headers.set('Last-Event-ID', '$lastSeq');
        }
        if (clientToken != null && clientToken!.isNotEmpty) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clientToken');
        }
        final res = await req.close().timeout(connectTimeout);
        if (res.statusCode < 200 || res.statusCode >= 300) {
          final body = await utf8.decodeStream(res).timeout(connectTimeout);
          throw RuyiApiException(res.statusCode, uri.path, body);
        }
        if (cancelled) {
          activeReq?.abort();
          return;
        }

        final dataLines = <String>[];
        var currentEvent = '';
        void flushFrame() {
          final eventName = currentEvent;
          currentEvent = '';
          if (dataLines.isEmpty) return;
          final payload = dataLines.join('\n');
          dataLines.clear();
          if (payload.trim().isEmpty) return;
          final dynamic decoded;
          try {
            decoded = jsonDecode(payload);
          } catch (_) {
            // Skip malformed frames rather than killing the live SSE stream.
            return;
          }
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            if (eventName == 'stream.delta') {
              if (!controller.isClosed) {
                controller.add(<String, dynamic>{
                  'seq': -1,
                  'time': 0,
                  'type': 'stream.delta',
                  'data': map,
                });
              }
              return;
            }
            final seq = (map['seq'] as num?)?.toInt() ?? -1;
            if (seq > lastSeq) {
              lastSeq = seq;
              if (!controller.isClosed) {
                controller.add(map);
              }
            }
          }
        }

        lineSub = res
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          (line) {
            if (line.isEmpty) {
              flushFrame();
              return;
            }
            if (line.startsWith(':')) return;
            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
              return;
            }
            if (line.startsWith('data:')) {
              var rest = line.substring(5);
              if (rest.startsWith(' ')) rest = rest.substring(1);
              dataLines.add(rest);
            }
          },
          onError: (Object err, StackTrace st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(err, st);
            }
          },
          onDone: () {
            flushFrame();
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
        await lineSub?.cancel();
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
    late StreamController<({String event, Map<String, dynamic> data})> controller;
    HttpClientRequest? activeReq;
    StreamSubscription<String>? lineSub;
    var cancelled = false;

    Future<void> start() async {
      try {
        final uri = Uri.parse('$baseUrl$pathAndQuery');
        final req = await _http.getUrl(uri).timeout(connectTimeout);
        activeReq = req;
        req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
        if (clientToken != null && clientToken!.isNotEmpty) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clientToken');
        }
        final res = await req.close().timeout(connectTimeout);
        if (res.statusCode < 200 || res.statusCode >= 300) {
          final body = await utf8.decodeStream(res).timeout(connectTimeout);
          throw RuyiApiException(res.statusCode, uri.path, body);
        }
        if (cancelled) {
          activeReq?.abort();
          return;
        }
        final dataLines = <String>[];
        var currentEvent = '';
        void flushFrame() {
          final eventName = currentEvent;
          currentEvent = '';
          if (dataLines.isEmpty) return;
          final payload = dataLines.join('\n');
          dataLines.clear();
          if (payload.trim().isEmpty) return;
          try {
            final decoded = jsonDecode(payload);
            if (decoded is Map && !controller.isClosed) {
              controller.add((
                event: eventName,
                data: Map<String, dynamic>.from(decoded),
              ));
            }
          } catch (_) {}
        }

        lineSub = res
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          (line) {
            if (line.isEmpty) {
              flushFrame();
              return;
            }
            if (line.startsWith(':')) return;
            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
              return;
            }
            if (line.startsWith('data:')) {
              var rest = line.substring(5);
              if (rest.startsWith(' ')) rest = rest.substring(1);
              dataLines.add(rest);
            }
          },
          onError: (Object err, StackTrace st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(err, st);
            }
          },
          onDone: () {
            flushFrame();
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
        await lineSub?.cancel();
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
}
