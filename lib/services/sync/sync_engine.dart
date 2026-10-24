import 'dart:io';

import '../../core/config/constants.dart';
import '../../core/errors/exceptions.dart';
import '../../core/logging/app_logger.dart';
import '../../data/local/dao/school_dao.dart';
import '../../data/local/dao/sync_dao.dart';
import '../../data/local/sync_outbox.dart';
import '../../data/local/sync_target.dart';
import '../../data/remote/sync_api.dart';
import '../../domain/enums.dart';
import '../../domain/models/model_utils.dart';
import '../../domain/models/sync.dart';

/// Drives a synchronisation run: push the outbox, then pull what changed.
///
/// Design rules this class exists to enforce:
///
///  * **Nothing is lost on failure.** A record only leaves the outbox once the
///    server has explicitly accepted it. A network drop mid-batch means the
///    rest stays queued and is retried with backoff.
///  * **Pushes are ordered.** Master data goes before transactions, so the
///    server never receives a movement referencing an item it has not seen.
///  * **One run at a time.** A second run while the first is in flight returns
///    immediately rather than double-sending records.
///  * **The app never blocks on the network.** Every failure path returns a
///    result; none throws into the UI.
class SyncEngine {
  SyncEngine({
    required this.outbox,
    required this.syncDao,
    required this.school,
    required this.targets,
    required this.transport,
    this.batchSize = AppConstants.syncBatchSize,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SyncOutbox outbox;
  final SyncDao syncDao;
  final SchoolDao school;
  final SyncTargetRegistry targets;

  /// The HTTP surface. An interface rather than `SyncApi` so the engine can be
  /// tested without a server.
  final SyncTransport transport;

  /// How many records are pushed per request.
  final int batchSize;

  final DateTime Function() _clock;

  bool _isRunning = false;

  bool get isRunning => _isRunning;

  ServerHealth? _lastServer;

  /// Reachability learned from real sync traffic, or the last explicit check.
  /// Starts as [ServerHealth.unknown] until something actually reaches the
  /// server, so no UI ever claims "offline" before the first check.
  ServerHealth get lastServerHealth =>
      _lastServer ?? const ServerHealth.unknown();

  /// Human-readable device name for the admin panel's sync devices list.
  static String get _deviceLabel {
    try {
      final name = Platform.localHostname.trim();
      return name.isEmpty ? 'Kontaa device' : name;
    } catch (_) {
      return 'Kontaa device';
    }
  }

  /// One explicit, bounded server check. Feeds [lastServerHealth].
  Future<ServerHealth> checkServer() async {
    final server = await transport.health();
    _lastServer = server;
    return server;
  }

  /// Everything the Sync Health screen needs, in one query batch.
  ///
  /// Never touches the network: pass [server] or rely on [lastServerHealth],
  /// so the panel renders instantly from SQLite even when the server is down.
  Future<SyncHealth> health({ServerHealth? server}) async {
    final counts = await outbox.counts();
    final conflicts = await syncDao.openConflictCount();
    final status = server ?? lastServerHealth;

    final unsynced = counts.unsynced;
    final String message;
    if (!status.checked) {
      message = unsynced == 0
          ? 'The server has not been contacted yet. Everything recorded here '
                'is saved on this computer.'
          : 'Not connected yet, with $unsynced change'
                '${unsynced == 1 ? '' : 's'} saved on this device.';
    } else if (!status.reachable) {
      message = unsynced == 0
          ? 'Working offline. Everything recorded here is saved on this '
                'computer and will sync when the server is reachable.'
          : 'Working offline with $unsynced change'
                '${unsynced == 1 ? '' : 's'} waiting to sync.';
    } else if (counts.failed > 0) {
      message =
          '${counts.failed} change${counts.failed == 1 ? '' : 's'} could '
          'not be sent. Review the details below.';
    } else if (conflicts > 0) {
      message =
          '$conflicts record${conflicts == 1 ? '' : 's'} changed on the '
          'server as well as here. Choose which version to keep.';
    } else if (counts.pending > 0) {
      message =
          '${counts.pending} change${counts.pending == 1 ? '' : 's'} '
          'waiting to sync.';
    } else {
      message = 'Everything is synced.';
    }

    final state = status.checked && !status.reachable
        ? SyncState.failed
        : (counts.failed > 0 || conflicts > 0
              ? SyncState.conflict
              : (counts.pending > 0 ? SyncState.pending : SyncState.synced));

    return SyncHealth(
      state: state,
      pendingCount: counts.pending + counts.syncing,
      failedCount: counts.failed,
      conflictCount: conflicts,
      syncedCount: counts.synced,
      lastSuccessAt: await syncDao.lastSuccessAt(),
      lastAttemptAt: await syncDao.lastAttemptAt(),
      isOnline: status.reachable,
      isRunning: _isRunning,
      serverUrl: transport.describeServer(),
      serverVersion: await syncDao.serverVersion(),
      message: message,
      failures: await outbox.recentFailures(),
    );
  }

  /// Runs one full synchronisation.
  Future<SyncRunResult> run() async {
    if (_isRunning) {
      return const SyncRunResult.skipped('A sync is already running.');
    }
    _isRunning = true;
    final startedAt = _clock();
    final stopwatch = Stopwatch()..start();

    try {
      // An item left in `syncing` can only mean the last run died mid-flight.
      await outbox.resetInFlight();

      final pushResult = await _push();
      final pulled = await _pull();

      await syncDao.recordRun(
        attemptedAt: startedAt,
        succeededAt: pushResult.error == null ? _clock() : null,
      );

      stopwatch.stop();
      return SyncRunResult(
        pushed: pushResult.accepted,
        pulled: pulled,
        failed: pushResult.failed,
        conflicts: pushResult.conflicts,
        duration: stopwatch.elapsed,
        error: pushResult.error,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'Sync run failed unexpectedly',
        error: error,
        stackTrace: stackTrace,
      );
      stopwatch.stop();
      return SyncRunResult(
        pushed: 0,
        pulled: 0,
        failed: 0,
        conflicts: 0,
        duration: stopwatch.elapsed,
        error: error.toString(),
      );
    } finally {
      _isRunning = false;
    }
  }

  /// Downloads and applies everything the server has changed since the last
  /// cursor, without pushing.
  ///
  /// Used by the realtime layer and right after sign-in. Shares the
  /// single-flight gate with [run]: returns 0 when a full sync is already in
  /// progress rather than racing it for the cursor.
  Future<int> pullNow() async {
    if (_isRunning) return 0;
    _isRunning = true;
    try {
      return await _pull();
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'Pull failed unexpectedly',
        error: error,
        stackTrace: stackTrace,
      );
      return 0;
    } finally {
      _isRunning = false;
    }
  }

  // -------------------------------------------------------------------- push

  Future<_PushOutcome> _push() async {
    var accepted = 0, failed = 0, conflicts = 0;

    // Loop so a large backlog drains over several batches in one run, while
    // still sending small requests that survive a flaky connection.
    while (true) {
      final batch = await outbox.nextBatch(limit: batchSize);
      if (batch.isEmpty) break;

      final identity = await school.installIdentity();
      await outbox.markInFlight(batch);

      final List<PushResult> results;
      try {
        results = await transport.push(
          installId: identity.installId,
          machineId: identity.machineId,
          deviceLabel: _deviceLabel,
          items: batch,
        );
      } on AppException catch (error) {
        // Keep everything queued and count one attempt against each record, so
        // the backoff grows instead of hammering a struggling server.
        _lastServer = ServerHealth.unreachable(error.message);
        for (final item in batch) {
          await outbox.markFailed(item.id, error.message);
        }
        AppLogger.warning('Sync push failed: ${error.message}');
        return _PushOutcome(
          accepted: accepted,
          failed: failed + batch.length,
          conflicts: conflicts,
          error: error.message,
        );
      }
      _lastServer = const ServerHealth(reachable: true);

      final byRecord = <String, PushResult>{
        for (final result in results)
          '${result.entity}:${result.entityId}': result,
      };

      for (final item in batch) {
        final result = byRecord['${item.entity}:${item.entityId}'];
        if (result == null) {
          // The server did not mention this record, so it was not stored.
          await outbox.markFailed(
            item.id,
            'The server did not confirm this record.',
          );
          failed++;
          continue;
        }

        final target = targets[item.entity];
        switch (result.outcome) {
          case PushOutcome.accepted:
            if (target != null) {
              await target.markSynced(item.entityId, remoteId: result.remoteId);
            }
            await outbox.markSynced(item.id);
            accepted++;

          case PushOutcome.rejected:
            final reason = result.reason ?? 'The server rejected this record.';
            await outbox.markFailed(item.id, reason);
            failed++;

          case PushOutcome.conflict:
            await syncDao.recordConflict(
              SyncConflict(
                entity: item.entity,
                entityId: item.entityId,
                localUpdatedAt: item.queuedAt,
                remoteUpdatedAt: result.serverUpdatedAt ?? _clock().toUtc(),
                localPayload: item.payload,
                remotePayload: result.remotePayload ?? const {},
              ),
            );
            await outbox.markConflict(
              item.id,
              result.reason ?? 'The server has a newer version of this record.',
            );
            conflicts++;
        }
      }

      // A short batch means the backlog is drained.
      if (batch.length < batchSize) break;
    }

    return _PushOutcome(
      accepted: accepted,
      failed: failed,
      conflicts: conflicts,
    );
  }

  // -------------------------------------------------------------------- pull

  /// Pages through everything the server has changed since the last cursor.
  ///
  /// Returns the number of records applied locally.
  Future<int> _pull() async {
    final identity = await school.installIdentity();
    var cursor = await syncDao.lastPullCursor();
    var applied = 0;

    while (true) {
      final PullPage page;
      try {
        page = await transport.pull(
          installId: identity.installId,
          machineId: identity.machineId,
          deviceLabel: _deviceLabel,
          since: cursor,
          entities: targets.pullEntities,
        );
      } on AppException catch (error) {
        // A failed pull is harmless: the cursor has not moved, so the next run
        // asks for the same window again.
        _lastServer = ServerHealth.unreachable(error.message);
        AppLogger.warning('Sync pull failed: ${error.message}');
        return applied;
      }
      _lastServer = const ServerHealth(reachable: true);

      applied += await _applyPage(page);

      if (page.serverVersion != null) {
        await syncDao.recordRun(
          attemptedAt: _clock(),
          serverVersion: page.serverVersion,
        );
      }

      // A public field does not promote to non-null, so bind it to a local.
      final pageCursor = page.cursor;
      if (pageCursor != null) {
        cursor = pageCursor;
        await syncDao.setPullCursor(pageCursor);
      }

      if (!page.hasMore || page.totalRecords == 0) break;
    }

    return applied;
  }

  /// Applies one pulled page, resolving last-write-wins in favour of whichever
  /// side has the newer timestamp — unless the local copy has an unsent edit,
  /// in which case a human decides.
  Future<int> _applyPage(PullPage page) async {
    var applied = 0;

    // Apply parents before children: a page is a flat map, and an item that
    // lands before its category would violate a foreign key.
    final orderedEntities = page.records.keys.toList()
      ..sort((a, b) {
        final order = targets.pullApplyOrder;
        final ia = order.indexOf(a);
        final ib = order.indexOf(b);
        return (ia < 0 ? order.length : ia).compareTo(
          ib < 0 ? order.length : ib,
        );
      });

    for (final entityKey in orderedEntities) {
      final target = targets[entityKey];
      if (target == null) {
        // An entity this build does not know about: ignore it rather than
        // crashing on a server that is ahead of the client.
        AppLogger.debug('Ignoring unknown entity "$entityKey" from server');
        continue;
      }

      for (final record in page.records[entityKey] ?? const []) {
        final row = _flatRecord(record);
        final id = readString(row, 'id');
        if (id.isEmpty) continue;

        final remoteUpdatedAt = readDateTimeOrNull(row, 'updated_at');
        final localState = await target.localState(id);
        final queued = await outbox.forRecord(entityKey, id);

        final localIsNewer =
            localState != null &&
            remoteUpdatedAt != null &&
            localState.updatedAt.isAfter(remoteUpdatedAt);

        if (queued != null && localIsNewer) {
          // Both sides moved and ours is newer: keep ours and flag it, rather
          // than silently discarding a storekeeper's work.
          await syncDao.recordConflict(
            SyncConflict(
              entity: entityKey,
              entityId: id,
              localUpdatedAt: localState.updatedAt,
              remoteUpdatedAt: remoteUpdatedAt,
              localPayload: queued.payload,
              remotePayload: row,
            ),
          );
          await outbox.markConflict(
            queued.id,
            'This record was also changed on the server.',
          );
          continue;
        }

        try {
          await target.applyRemote(row);
        } catch (error, stackTrace) {
          // One bad record (a missing parent, a constraint the server does
          // not model) must never fail the whole run: skip it, log it, and
          // keep applying the rest of the page.
          AppLogger.warning('Skipping $entityKey $id from pull: $error');
          AppLogger.debug('Pull skip detail: $error $stackTrace');
          continue;
        }
        // The server's copy now wins, so any queued local change is obsolete.
        if (queued != null) {
          await outbox.discardFor(entityKey, id);
        }
        applied++;
      }
    }

    return applied;
  }

  /// A pulled record arrives wrapped in the queue envelope the server stores
  /// it in — `{entity, id, operation, queuedAt, payload}`. Unwrap the inner
  /// payload so callers always see a flat entity row; a flat row (as produced
  /// by older servers and by tests) is returned unchanged.
  Map<String, Object?> _flatRecord(Map<String, Object?> record) {
    final payload = record['payload'];
    if (payload is! Map) return record;
    final flat = payload.map((key, value) => MapEntry(key.toString(), value));
    flat.putIfAbsent('id', () => record['id']);
    return flat;
  }

  // -------------------------------------------------------- conflict handling

  /// Resolves a conflicted record in favour of one side.
  ///
  /// `local` re-queues the local payload, overwriting the server on the next
  /// run. `remote` adopts the server's copy and drops the local change.
  Future<void> resolveConflict(
    SyncConflict conflict, {
    required bool keepLocal,
  }) async {
    final target = targets[conflict.entity];
    if (target == null) {
      throw StateError('Unknown entity "${conflict.entity}"');
    }

    if (keepLocal) {
      // Put the record back in the queue; the push phase will overwrite the
      // server's copy with ours.
      await target.applyRemote({
        ...conflict.localPayload,
        'sync_state': SyncState.pending.storageKey,
      });
      await syncDao.resolveConflict(
        conflict.entity,
        conflict.entityId,
        'local',
      );
      return;
    }

    await target.applyRemote(conflict.remotePayload);
    await outbox.discardFor(conflict.entity, conflict.entityId);
    await syncDao.resolveConflict(conflict.entity, conflict.entityId, 'remote');
  }

  /// Sends everything that previously failed back through the queue.
  Future<int> retryFailed() => outbox.retryAllFailed();

  /// Drops one record's queued change without touching the server.
  Future<void> discardChange(String entity, String entityId) async {
    await outbox.discardFor(entity, entityId);
    await syncDao.resolveConflict(entity, entityId, 'discarded');
  }
}

class _PushOutcome {
  const _PushOutcome({
    required this.accepted,
    required this.failed,
    required this.conflicts,
    this.error,
  });

  final int accepted;
  final int failed;
  final int conflicts;
  final String? error;
}
