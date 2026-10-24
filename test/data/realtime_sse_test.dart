import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/remote/pocketbase_realtime.dart';

/// Framing is the fragile half of hand-rolled SSE: PocketBase flushes a frame
/// on its own schedule, so a test that feeds one whole frame at a time would
/// pass against a broken parser.
void main() {
  group('SseFrameDecoder', () {
    test('decodes a frame split across chunks', () {
      final decoder = SseFrameDecoder();
      expect(decoder.feed(utf8.encode('event: items\nda')), isEmpty);
      final frames = [
        ...decoder.feed(utf8.encode('ta: {"action":"create"}')),
        ...decoder.feed(utf8.encode('\n\n')),
      ];
      expect(frames, hasLength(1));
      expect(frames.single.event, 'items');
      expect(frames.single.data, '{"action":"create"}');
    });

    test('keeps several frames from one chunk in order', () {
      final decoder = SseFrameDecoder();
      final frames = decoder.feed(
        utf8.encode('event: items\ndata: 1\n\nevent: users\ndata: 2\n\n'),
      );
      expect(frames.map((f) => f.event), ['items', 'users']);
      expect(frames.map((f) => f.data), ['1', '2']);
    });

    test('accepts CRLF framing', () {
      final decoder = SseFrameDecoder();
      final frames = decoder.feed(
        utf8.encode('event: items\r\ndata: {"action":"update"}\r\n\r\n'),
      );
      expect(frames.single.data, '{"action":"update"}');
    });

    test('joins multiple data lines and ignores comments and retry', () {
      final decoder = SseFrameDecoder();
      final frames = decoder.feed(
        utf8.encode(
          ': keep-alive\nretry: 3000\nevent: items\ndata: {"a":\ndata: 1}\n\n',
        ),
      );
      expect(frames.single.data, '{"a":\n1}');
    });

    test('defaults an unnamed frame to message', () {
      final decoder = SseFrameDecoder();
      final frames = decoder.feed(utf8.encode('data: ping\n\n'));
      expect(frames.single.event, 'message');
    });

    test('a lone blank line produces no frame', () {
      final decoder = SseFrameDecoder();
      expect(decoder.feed(utf8.encode('\n\n\n')), isEmpty);
    });
  });

  group('realtimeEventFromFrame', () {
    test('reads the 0.23+ topic shape', () {
      final event = realtimeEventFromFrame(
        const SseFrame(
          event: 'items/pb_01ab',
          data: '{"action":"update","record":{"id":"pb_01ab","name":"Rulers"}}',
        ),
      );
      expect(event?.collection, 'items');
      expect(event?.recordId, 'pb_01ab');
      expect(event?.action, 'update');
    });

    test('reads the record id out of the payload when the topic has none', () {
      final event = realtimeEventFromFrame(
        const SseFrame(
          event: 'items',
          data: '{"action":"create","record":{"id":"pb_02cd"}}',
        ),
      );
      expect(event?.recordId, 'pb_02cd');
      expect(event?.action, 'create');
    });

    test('reads the legacy collection/recordId shape', () {
      final event = realtimeEventFromFrame(
        const SseFrame(event: 'items/pb_03ef', data: '{"id":"pb_03ef"}'),
      );
      expect(event?.collection, 'items');
      expect(event?.recordId, 'pb_03ef');
    });

    test('never turns a PocketBase handshake frame into a change', () {
      expect(
        realtimeEventFromFrame(
          const SseFrame(event: 'PB_CONNECT', data: '{"clientId":"c1"}'),
        ),
        isNull,
      );
    });

    test('drops a frame whose payload is not JSON', () {
      expect(
        realtimeEventFromFrame(const SseFrame(event: 'items', data: 'plain')),
        isNull,
      );
    });
  });
}
