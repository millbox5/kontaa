/// The state of the realtime connection, surfaced to the UI verbatim.
enum RealtimeStatus {
  /// Not started: signed out, mock transport, or the school switched it off.
  idle,

  /// A connection attempt is in flight.
  connecting,

  /// Connected and subscribed; remote changes will arrive.
  connected,

  /// Disconnected and waiting out the backoff window before retrying.
  retrying,

  /// Given up for now. Retries continue at the longest interval.
  offline,

  /// Stopped deliberately (sign-out, teardown).
  stopped;

  bool get isLive => this == RealtimeStatus.connected;
}

/// One server-side change notification.
///
/// The payload is deliberately absent: events are only a hint that something
/// changed. Data still arrives through the ordered pull, which is what keeps
/// foreign keys and conflict handling correct.
class RealtimeEvent {
  const RealtimeEvent({required this.collection, this.recordId, this.action});

  final String collection;
  final String? recordId;
  final String? action;
}

/// Pushes remote change notifications to the app.
///
/// Deliberately tiny: this is a signal source, not a data source. Implementing
/// it against PocketBase's SSE endpoint needs two HTTP calls, so no client SDK
/// is pulled in — a second HTTP stack and a second token source would be pure
/// overhead here.
abstract class RealtimeTransport {
  Stream<RealtimeEvent> get events;

  RealtimeStatus get status;
  Stream<RealtimeStatus> get statusChanges;

  /// Connects and subscribes to [topics]. Safe to call when already started:
  /// the existing connection is replaced.
  Future<void> start({required List<String> topics, String? authToken});

  /// Swaps the subscription without dropping the connection.
  Future<void> replaceTopics(List<String> topics);

  /// Disconnects and stops retrying.
  Future<void> stop();

  Future<void> dispose();
}

/// A transport that never emits anything.
///
/// Used whenever realtime is not applicable (mock sync, tests, web builds) so
/// the rest of the code has one code path instead of a null check.
class NoopRealtimeTransport implements RealtimeTransport {
  const NoopRealtimeTransport();

  @override
  Stream<RealtimeEvent> get events => const Stream<RealtimeEvent>.empty();

  @override
  RealtimeStatus get status => RealtimeStatus.idle;

  @override
  Stream<RealtimeStatus> get statusChanges =>
      const Stream<RealtimeStatus>.empty();

  @override
  Future<void> start({required List<String> topics, String? authToken}) async {}

  @override
  Future<void> replaceTopics(List<String> topics) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}
