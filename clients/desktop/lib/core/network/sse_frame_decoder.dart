class SseFrame {
  const SseFrame({required this.event, required this.data});

  final String event;
  final String data;
}

/// Decodes server-sent event lines into complete frames.
class SseFrameDecoder {
  final List<String> _dataLines = <String>[];
  String _event = '';

  SseFrame? decodeLine(String line) {
    if (line.endsWith('\r')) {
      line = line.substring(0, line.length - 1);
    }
    if (line.isEmpty) return _flush();
    if (line.startsWith(':')) return null;
    if (line.startsWith('event:')) {
      _event = line.substring(6).trim();
      return null;
    }
    if (line.startsWith('data:')) {
      _dataLines.add(_stripLeadingSpace(line.substring(5)));
    }
    return null;
  }

  SseFrame? finish() => _flush();

  SseFrame? _flush() {
    final event = _event;
    _event = '';
    if (_dataLines.isEmpty) return null;

    final data = _dataLines.join('\n');
    _dataLines.clear();
    return SseFrame(event: event, data: data);
  }

  static String _stripLeadingSpace(String value) =>
      value.startsWith(' ') ? value.substring(1) : value;
}
