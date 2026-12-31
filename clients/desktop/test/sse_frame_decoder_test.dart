import 'package:flutter_test/flutter_test.dart';
import 'package:ruyi_desktop/core/network/sse_frame_decoder.dart';

void main() {
  group('SseFrameDecoder', () {
    test('ignores comments and joins multiline data into one named frame', () {
      final decoder = SseFrameDecoder();

      expect(decoder.decodeLine(': keep-alive'), isNull);
      expect(decoder.decodeLine('id: 42'), isNull);
      expect(decoder.decodeLine('event: session.event'), isNull);
      expect(decoder.decodeLine('data: {"seq":1,'), isNull);
      expect(decoder.decodeLine('data: "type":"turn/start"}'), isNull);

      final frame = decoder.decodeLine('');

      expect(frame?.event, 'session.event');
      expect(frame?.data, '{"seq":1,\n"type":"turn/start"}');
    });

    test('removes only one leading space from data fields', () {
      final decoder = SseFrameDecoder();

      decoder.decodeLine('data:  preserved');
      final frame = decoder.decodeLine('');

      expect(frame?.event, isEmpty);
      expect(frame?.data, ' preserved');
    });

    test('resets the event name on an empty dispatch line', () {
      final decoder = SseFrameDecoder();

      decoder.decodeLine('event: first');
      expect(decoder.decodeLine(''), isNull);
      decoder.decodeLine('data: {}');

      expect(decoder.decodeLine('')?.event, isEmpty);
    });

    test('finish flushes a trailing frame without a blank line', () {
      final decoder = SseFrameDecoder();
      decoder.decodeLine('event: summary.snapshot');
      decoder.decodeLine('data: {"summaries":[]}');

      final frame = decoder.finish();

      expect(frame?.event, 'summary.snapshot');
      expect(frame?.data, '{"summaries":[]}');
      expect(decoder.finish(), isNull);
    });

    test('strips trailing CR and keeps unspaced data values intact', () {
      final decoder = SseFrameDecoder();
      expect(decoder.decodeLine('event: ping\r'), isNull);
      expect(decoder.decodeLine('data:ok\r'), isNull);

      final frame = decoder.decodeLine('\r');

      expect(frame?.event, 'ping');
      expect(frame?.data, 'ok');
    });
  });
}
