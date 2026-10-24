import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../../core/errors/exceptions.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import 'realtime_transport.dart';

/// One decoded Server-Sent-Events frame.
class SseFrame {
  const SseFrame({required this.event, required this.data, this.id});

  final String event;
  final String data;
  final String? id;
}

/// Incremental SSE parser.
///
/// PocketBase flushes frames on a boundary that does not always line up with
/// the network chunks dio hands us, so a partial frame has to survive between
/// feeds. Comments and `retry:` lines are legal and ignored; `data:` lines
/// accumulate until the blank line that ends the frame.
class SseFrameDecoder {
  final _buffer = <int>[];
  final _data = <String>[];
  String? _event;
  String? _id;

  List<SseFrame> feed(List<int> chunk) {
    _buffer.addAll(chunk);
    final frames = <SseFrame>[];
    int newline;
    while ((newline = _indexOfLineBreak()) != -1) {
      final line = utf8.decode(
        _buffer.sublist(0, newline),
        allowMalformed: true,
      );
      _buffer.removeRange(0, newline + 1);
      frames.addAll(_consumeLine(line));
    }
    return frames;
  }

  /// Position of the next `\n`, swallowing a preceding `\r` for CRLF servers.
  int _indexOfLineBreak() {
    for (var i = 0; i < _buffer.length; i++) {
      if (_buffer[i] == 10) return i;
    }
    return -1;
  }

  List<SseFrame> _consumeLine(String line) {
    final text = line.endsWith('\r')
        ? line.substring(0, line.length - 1)
        : line;
    // A CRLF server ends a frame with a lone "\r" line, which still terminates.
    if (text.isEmpty) return _flush();
    if (text.startsWith(':')) return const []; // comment / keep-alive
    final colon = text.indexOf(':');
    if (colon == -1) return const [];
    final field = text.substring(0, colon);
    var value = text.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        _event = value;
      case 'data':
        _data.add(value);
      case 'id':
        _id = value;
      case 'retry':
        break;
    }
    return const [];
  }

  List<SseFrame> _flush() {
    if (_data.isEmpty) {
      _event = null;
      _id = null;
      return const [];
    }
    final frame = SseFrame(
      event: _event ?? 'message',
      data: _data.join('\n'),
      id: _id,
    );
    _data.clear();
    _event = null;
    _id = null;
    return [frame];
  }
}

/// Turns a frame into a change notification, or null when it is not one.
///
/// PocketBase 0.23+ names the frame after the subscribed topic and puts
/// `{action, record}` in the data; older builds used `collection/recordId` as
/// the event name with the record itself as data. Both shapes are accepted, and
/// the payload is dropped either way — it is a signal, never the source.
RealtimeEvent? realtimeEventFromFrame(SseFrame frame) {
  final name = frame.event;
  if (name.isEmpty || name.startsWith('PB_')) return null;

  final segments = name.split('/');
  final collection = segments.first;
  String? recordId = segments.length > 1 ? segments[1] : null;
  String? action;

  final decoded = _tryJson(frame.data);
  if (decoded is Map) {
    final candidate = decoded['action'];
    if (candidate is String) action = candidate;
    final record = decoded['record'];
    if (recordId == null && record is Map && record['id'] is String) {
      recordId = record['id'] as String;
    }
    if (recordId == null && decoded['id'] is String) {
      recordId = decoded['id'] as String;
    }
  } else {
    return null;
  }

  return RealtimeEvent(
    collection: collection,
    recordId: recordId,
    action: action,
  );
}

Object? _tryJson(String source) {
  try {
    return jsonDecode(source);
  } on FormatException {
    return null;
  }
}

/// Raised when the server closes the stream cleanly: a reconnect is due.
class _StreamClosed implements Exception {
  const _StreamClosed();
}

/// PocketBase SSE client built on the app's existing dio instance.
///
/// The endpoint is `GET /api/realtime` (handshake + event stream) and
/// `POST /api/realtime` (`{clientId, topics}` subscription). PocketBase sends no
/// keep-alive bytes, so a silent connection is assumed dead: an idle watchdog
/// cuts it and the normal backoff reconnects. Subscriptions are bound to the
/// connection, so every reconnect re-subscribes.
class PocketBaseRealtime implements RealtimeTransport {
  PocketBaseRealtime({
    required DioClient client,
    this.realtimePath = '/api/realtime',
    this.idleTimeout = const Duration(seconds: 45),
    this.handshakeTimeout = const Duration(seconds: 5),
    this.minBackoff = const Duration(seconds: 2),
    this.maxBackoff = const Duration(minutes: 2),
    this.giveUpAfterFailures = 5,
    Random? random,
  }) : _dio = client.dio,
       _random = random ?? Random();

  final Dio _dio;
  final Random _random;

  final String realtimePath;
  final Duration idleTimeout;
  final Duration handshakeTimeout;
  final Duration minBackoff;
  final Duration maxBackoff;
  final int giveUpAfterFailures;

  final _events = StreamController<RealtimeEvent>.broadcast();
  final _statusChanges = StreamController<RealtimeStatus>.broadcast();

  RealtimeStatus _status = RealtimeStatus.idle;
  List<String> _topics = const [];
  String? _token;
  String? _clientId;
  CancelToken? _cancel;
  Timer? _watchdog;
  Timer? _backoff;
  bool _running = false;
  int _failures = 0;
  final Set<String> _warnedShapes = {};

  @override
  RealtimeStatus get status => _status;

  @override
  Stream<RealtimeEvent> get events => _events.stream;

  @override
  Stream<RealtimeStatus> get statusChanges => _statusChanges.stream;

  @override
  Future<void> start({required List<String> topics, String? authToken}) async {
    _topics = List.of(topics);
    _token = authToken;
    _running = true;
    _failures = 0;
    await _teardownConnection();
    await _connect();
  }

  @override
  Future<void> replaceTopics(List<String> topics) async {
    _topics = List.of(topics);
    if (_clientId != null) {
      await _subscribe();
    } else {
      await start(topics: topics, authToken: _token);
    }
  }

  @override
  Future<void> stop() async {
    _running = false;
    await _teardownConnection();
    _setStatus(RealtimeStatus.stopped);
  }

  @override
  Future<void> dispose() async {
    _running = false;
    await _teardownConnection();
    await _events.close();
    await _statusChanges.close();
  }

  Future<void> _teardownConnection() async {
    _watchdog?.cancel();
    _watchdog = null;
    _backoff?.cancel();
    _backoff = null;
    final cancel = _cancel;
    _cancel = null;
    _clientId = null;
    if (cancel != null && !cancel.isCancelled) {
      cancel.cancel('realtime connection replaced');
    }
  }

  void _setStatus(RealtimeStatus value) {
    if (_status == value) return;
    _status = value;
    if (!_statusChanges.isClosed) _statusChanges.add(value);
  }

  /// Re-arms the watchdog: short while the handshake is pending, longer once
  /// the stream is live, where silence means the connection died.
  void _armWatchdog() {
    _watchdog?.cancel();
    final limit = _clientId == null ? handshakeTimeout : idleTimeout;
    _watchdog = Timer(limit, () {
      _cancel?.cancel('realtime stream silent');
    });
  }

  Future<void> _connect() async {
    if (!_running || _events.isClosed) return;
    _setStatus(RealtimeStatus.connecting);
    final cancel = CancelToken();
    _cancel = cancel;
    try {
      final response = await _dio.get<ResponseBody>(
        realtimePath,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: Duration.zero,
          sendTimeout: Duration.zero,
          headers: {
            'Accept': 'text/event-stream',
            'Cache-Control': 'no-cache',
            if (_token != null && _token!.isNotEmpty)
              'Authorization': 'Bearer $_token',
          },
        ),
        cancelToken: cancel,
      );

      final code = response.statusCode ?? 0;
      if (code != 200) {
        throw ServerException('Realtime endpoint refused ($code).', code);
      }

      final stream = response.data?.stream;
      if (stream == null) {
        throw const ServerException('Realtime endpoint sent no stream.');
      }

      _armWatchdog();
      final decoder = SseFrameDecoder();
      await for (final chunk in stream) {
        _armWatchdog();
        for (final frame in decoder.feed(chunk)) {
          await _handleFrame(frame);
        }
      }
      throw const _StreamClosed();
    } on Object catch (error) {
      if (!_running) return;
      _onFailure(error);
    }
  }

  Future<void> _handleFrame(SseFrame frame) async {
    if (frame.event == 'PB_CONNECT') {
      final decoded = _tryJson(frame.data);
      final id = decoded is Map ? decoded['clientId'] : null;
      if (id is String && id.isNotEmpty) {
        _clientId = id;
        _failures = 0;
        _setStatus(RealtimeStatus.connected);
        await _subscribe();
        return;
      }
      AppLogger.warning('Realtime handshake carried no client id');
      return;
    }

    if (_clientId == null) return; // nothing to attribute it to yet
    final event = realtimeEventFromFrame(frame);
    if (event == null) {
      final shape = frame.event.isEmpty ? '<empty>' : frame.event;
      if (_warnedShapes.add(shape)) {
        AppLogger.warning('Ignoring unrecognized realtime frame "$shape"');
      }
      return;
    }
    if (!_events.isClosed) _events.add(event);
  }

  /// Subscriptions live on the connection, so this runs after every handshake
  /// and whenever the topic list changes.
  Future<void> _subscribe() async {
    final clientId = _clientId;
    if (clientId == null || _topics.isEmpty) return;
    try {
      final response = await _dio.post<dynamic>(
        realtimePath,
        data: {'clientId': clientId, 'topics': _topics},
        options: Options(
          headers: {
            if (_token != null && _token!.isNotEmpty)
              'Authorization': 'Bearer $_token',
          },
        ),
      );
      final code = response.statusCode ?? 0;
      if (code >= 400) {
        AppLogger.warning('Realtime subscription refused ($code)');
      }
    } on Object catch (error) {
      AppLogger.warning('Realtime subscription failed: $error');
      // The connection is unusable without its subscription; force a reconnect.
      _cancel?.cancel('subscription failed');
    }
  }

  void _onFailure(Object error) {
    _clientId = null;
    if (error is _StreamClosed) {
      AppLogger.debug('Realtime stream closed by the server');
    } else if (error is DioException && CancelToken.isCancel(error)) {
      // Our own teardown or watchdog: reconnect through the backoff path.
      AppLogger.debug('Realtime connection reset');
    } else {
      AppLogger.warning('Realtime connection failed: $error');
    }
    if (!_running) {
      _setStatus(RealtimeStatus.stopped);
      return;
    }
    _failures++;
    _setStatus(
      _failures >= giveUpAfterFailures
          ? RealtimeStatus.offline
          : RealtimeStatus.retrying,
    );
    final delay = _backoffDelay();
    _backoff?.cancel();
    _backoff = Timer(delay, _connect);
  }

  /// Exponential backoff with ±20% jitter so a fleet of school clients does
  /// not reconnect in lockstep after an outage.
  Duration _backoffDelay() {
    final exponent = (_failures - 1).clamp(0, 10);
    final baseMs = minBackoff.inMilliseconds * (1 << exponent);
    final capped = min(baseMs, maxBackoff.inMilliseconds).toDouble();
    final jittered = capped * (0.8 + _random.nextDouble() * 0.4);
    return Duration(milliseconds: jittered.round());
  }
}
