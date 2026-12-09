import 'dart:convert';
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
import '../auth/auth_tokens.dart';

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

  static const String _scopeKey = 'sync.user_scope_code';

  bool _isRunning = false;

  bool get isRunning => _isRunning;

  ServerHealth? _lastServer;

  /// Reachability learned from real sync traffic, or the last explicit check.
  /// Starts as [ServerHealth.unknown] until something actually reaches the
  /// server, so no UI ever claims "offline" before the first check.
  ServerHealth get lastServerHealth =>
      _lastServer ?? const ServerHealth.unknown();

  /// Human-readable device name for the admin panel's sync devices list.
  ///
  /// A phone's hostname is always "localhost", which tells the admin nothing.
  static String get _deviceLabel {
    if (Platform.isAndroid) return 'Android phone';
    if (Platform.isIOS) return 'iPhone';
    try {
      final name = Platform.localHostname.trim();
      return name.isEmpty || name == 'localhost' ? 'Kontaa device' : name;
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
    } else if (status.sessionExpired) {
      message =
          'Signed in on this device, but the server no longer accepts this '
          'session. Sign in again to resume syncing. Nothing recorded here is '
          'lost.';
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

    final state = status.sessionExpired || (status.checked && !status.reachable)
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
        // A pull that was refused for want of a session still failed the run,
        // even when there was nothing to push and no push error to report.
        error:
            pushResult.error ??
            (_lastServer?.sessionExpired == true ? _lastServer!.message : null),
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

    // A child whose parent never reached the server can exhaust its retries
    // while the parent still looks synced locally — the state a database
    // restored from an older backend is in. Give those pairs another chance
    // before the batch is built.
    await _resurrectStuckDependents();

    // Loop so a large backlog drains over several batches in one run, while
    // still sending small requests that survive a flaky connection.
    while (true) {
      final batch = await outbox.nextBatch(limit: batchSize);
      if (batch.isEmpty) break;

      final identity = await school.installIdentity();
      final schoolCode = await _currentSchoolCode();
      await _ensureUserScope(schoolCode);
      await outbox.markInFlight(batch);

      final List<PushResult> results;
      try {
        results = await transport.push(
          installId: identity.installId,
          machineId: identity.machineId,
          deviceLabel: _deviceLabel,
          schoolCode: schoolCode,
          items: batch,
        );
      } on AppException catch (error) {
        if (_isSessionRefusal(error)) {
          // Nothing was stored, so nothing should be counted as a failed
          // attempt: send the batch back to the pending pool and let a fresh
          // sign-in deliver it.
          await outbox.resetInFlight();
          _lastServer = await _refusedSessionHealth(error);
          AppLogger.warning('Sync push refused: ${error.message}');
          return _PushOutcome(
            accepted: accepted,
            failed: failed,
            conflicts: conflicts,
            error: error.message,
          );
        }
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
            if (_isMissingParent(reason) && await _queueMissingParents(item)) {
              // The record itself was never judged: keep its retry budget and
              // send it again once its parent has landed.
              await outbox.resetForRetry(item.id);
            } else {
              await outbox.markFailed(item.id, reason);
              failed++;
            }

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

  /// Parent records each synced entity points at.
  ///
  /// The server rejects a child whose parent it has never seen, so the engine
  /// has to know which columns to follow when that happens.
  static const Map<String, List<(String, String)>> _dependencies = {
    'items': [('categories', 'category_id'), ('suppliers', 'supplier_id')],
    'requisition_lines': [
      ('requisitions', 'requisition_id'),
      ('items', 'item_id'),
    ],
    'stock_take_lines': [
      ('stock_takes', 'stock_take_id'),
      ('items', 'item_id'),
    ],
    'stock_movements': [
      ('items', 'item_id'),
      ('stores', 'store_id'),
      ('stores', 'destination_store_id'),
      ('suppliers', 'supplier_id'),
      ('requisitions', 'requisition_id'),
    ],
  };

  static bool _isMissingParent(String reason) =>
      reason.toLowerCase().contains('has not reached the server yet');

  /// Retries dependents whose sent parent is still sitting locally.
  Future<void> _resurrectStuckDependents() async {
    for (final item in await outbox.stuckItems()) {
      if (!_isMissingParent(item.lastError ?? '')) continue;
      if (await _queueMissingParents(item)) {
        await outbox.resetForRetry(item.id);
      }
    }
  }

  /// Queues the local parents a rejected record is waiting for.
  ///
  /// Returns true when at least one parent was newly queued, meaning the
  /// rejection was a dependency gap rather than a bad record. A parent already
  /// in the outbox is left untouched: it has its own retry schedule, and
  /// re-queueing it on every child failure would reset that schedule forever
  /// (and spin if the parent is itself invalid).
  Future<bool> _queueMissingParents(SyncQueueItem item) async {
    final dependencies = _dependencies[item.entity];
    if (dependencies == null) return false;

    var queued = false;
    final seen = <String>{};
    for (final (entity, column) in dependencies) {
      final value = item.payload[column];
      if (value is! String) continue;
      final parentId = value.trim();
      if (parentId.isEmpty || !seen.add('$entity:$parentId')) continue;
      if (await outbox.forRecord(entity, parentId) != null) continue;
      final target = targets[entity];
      if (target == null) continue;
      if (await target.enqueueForSync(parentId)) queued = true;
    }
    return queued;
  }

  /// True when the server said the caller is not signed in.
  ///
  /// A 401/403 is not a network problem: retrying with the same token can
  /// never succeed, so it must not be reported as "working offline".
  static bool _isSessionRefusal(Object error) =>
      error is ServerException && (error.code == 401 || error.code == 403);

  /// Drops a token the server has already refused.
  ///
  /// The local account stays signed in — the app is offline-first and needs no
  /// server for that — but sync must stop presenting a credential that is
  /// known to be dead. Keeping it is what made every run answer 401 while the
  /// app still looked signed in.
  ///
  /// A 403 is different: the sign-in is valid but the account or its school
  /// has been blocked by an operator. The token is kept so the access guard
  /// can keep asking the server, and lift its lock screen by itself the
  /// moment access is restored.
  Future<ServerHealth> _refusedSessionHealth(Object error) async {
    if (error is ServerException && error.code == 403) {
      return ServerHealth(reachable: true, message: error.message);
    }
    final String? token;
    try {
      token = await school.setting(AuthStorageKeys.token);
    } on Object {
      return const ServerHealth.sessionExpired();
    }
    final hadToken = token != null && token.trim().isNotEmpty;
    await _forgetRejectedSession();
    return hadToken
        ? const ServerHealth.sessionExpired()
        : const ServerHealth.notSignedIn();
  }

  Future<void> _forgetRejectedSession() async {
    try {
      await school.removeSetting(AuthStorageKeys.token);
    } on Object catch (error) {
      AppLogger.warning('Could not clear the refused cloud session: $error');
    }
  }

  Future<String> _currentSchoolCode() async {
    final current = await school.current();
    return current?.code.trim() ?? '';
  }

  /// The cloud is shared for inventory but not for accounts. The first time a
  /// school code is seen, drop accounts that were pulled in from other schools
  /// and rewind the cursor so the scoped pull rebuilds this school's staff.
  Future<void> _ensureUserScope(String schoolCode) async {
    if (schoolCode.isEmpty) return;
    final previous = await syncDao.meta(_scopeKey);
    if (previous == schoolCode) return;

    final email = await school.setting(AuthStorageKeys.email) ?? '';
    final removed = await syncDao.prunePulledUsers(keepEmail: email);
    if (removed > 0) {
      await syncDao.clearPullCursor();
      AppLogger.info(
        'Scoped users to $schoolCode; removed $removed account(s) from other '
        'schools',
      );
    }
    await syncDao.putMeta(_scopeKey, schoolCode);
  }

  // -------------------------------------------------------------------- pull

  /// Meta key holding pulled rows that could not be applied yet (their parent
  /// had not arrived), so the next pull can try them again.
  static const String _deferredKey = 'sync.deferred_pull';

  /// Set once this build has re-downloaded the whole school. Builds before it
  /// dropped any pulled row whose parent arrived later, so a device that
  /// synced with one of them may be missing records without knowing it.
  static const String _fullRepullKey = 'sync.full_repull_v1';

  /// Most rows kept waiting for a parent between runs.
  static const int _maxDeferred = 5000;

  /// Starts the next pull from the very beginning, then runs a full sync.
  ///
  /// Applying a row is idempotent, so this only costs bandwidth: it repairs a
  /// device that is missing records for any reason.
  Future<SyncRunResult> redownloadEverything() async {
    if (_isRunning) {
      return const SyncRunResult.skipped('A sync is already running.');
    }
    await syncDao.clearPullCursor();
    await syncDao.putMeta(_fullRepullKey, _clock().toUtc().toIso8601String());
    return run();
  }

  /// Pages through everything the server has changed since the last cursor.
  ///
  /// Returns the number of records applied locally.
  Future<int> _pull() async {
    final identity = await school.installIdentity();
    final schoolCode = await _currentSchoolCode();
    await _ensureUserScope(schoolCode);
    await _repullOnceAfterUpgrade();
    var cursor = await syncDao.lastPullCursor();
    var applied = 0;
    // Pulling from the very start lists everything the server holds, which
    // is the one moment this device can spot records it wrongly thinks are
    // there (marked synced against an older server, or lost in a reset).
    final seen = cursor == null ? <String, Set<String>>{} : null;

    // Rows waiting for a parent, from earlier runs and from this one. A row
    // that arrives before what it points at is held here rather than dropped:
    // the cursor moves on, so a dropped row would never be pulled again.
    final waiting = await _loadDeferred();

    while (true) {
      final PullPage page;
      try {
        page = await transport.pull(
          installId: identity.installId,
          machineId: identity.machineId,
          deviceLabel: _deviceLabel,
          schoolCode: schoolCode,
          since: cursor,
          entities: targets.pullEntities,
        );
      } on AppException catch (error) {
        if (_isSessionRefusal(error)) {
          _lastServer = await _refusedSessionHealth(error);
          AppLogger.warning('Sync pull refused: ${error.message}');
          await _saveDeferred(waiting);
          return applied;
        }
        // A failed pull is harmless: the cursor has not moved, so the next run
        // asks for the same window again.
        _lastServer = ServerHealth.unreachable(error.message);
        AppLogger.warning('Sync pull failed: ${error.message}');
        await _saveDeferred(waiting);
        return applied;
      }
      _lastServer = const ServerHealth(reachable: true);

      if (seen != null) {
        for (final entry in page.records.entries) {
          final ids = seen.putIfAbsent(entry.key, () => <String>{});
          for (final record in entry.value) {
            final id = readString(_flatRecord(record), 'id');
            if (id.isNotEmpty) ids.add(id);
          }
        }
      }
      applied += await _applyPage(page, waiting);
      // This page may have brought the parents earlier rows were waiting for.
      applied += await _retryWaiting(waiting);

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

    applied += await _retryWaiting(waiting);
    await _saveDeferred(waiting);
    if (seen != null) await _requeueMissingOnServer(seen);
    if (waiting.isNotEmpty) {
      AppLogger.info(
        '${waiting.length} pulled record(s) are waiting for a parent that has '
        'not arrived yet; they will be applied on a later sync.',
      );
    }
    return applied;
  }

  /// Entities the reconciliation below leaves alone: accounts and roles follow
  /// their own rules (a device may hold accounts it must not upload).
  static const Set<String> _noReconcile = {'users', 'roles'};

  /// Queues for upload the records this device holds as synced but the server
  /// did not send in a complete pull from the start.
  ///
  /// Only entities the server sent at least one row of are checked: an empty
  /// answer can mean "not yours to see" (staff accounts are not sent stock
  /// movements), and pushing those would only be refused.
  Future<void> _requeueMissingOnServer(Map<String, Set<String>> seen) async {
    var queued = 0;
    for (final entity in targets.pullEntities) {
      if (_noReconcile.contains(entity)) continue;
      final onServer = seen[entity];
      if (onServer == null || onServer.isEmpty) continue;
      final target = targets[entity];
      if (target == null) continue;
      for (final id in await target.syncedIds()) {
        if (onServer.contains(id)) continue;
        if (await outbox.forRecord(entity, id) != null) continue;
        if (await target.enqueueForSync(id)) queued++;
      }
    }
    if (queued > 0) {
      AppLogger.info(
        'Re-sending $queued record(s) the server does not have yet',
      );
    }
  }

  /// Rewinds the cursor once for devices upgraded from a build that dropped
  /// rows pulled ahead of their parents.
  Future<void> _repullOnceAfterUpgrade() async {
    if (await syncDao.meta(_fullRepullKey) != null) return;
    await syncDao.clearPullCursor();
    await syncDao.putMeta(_fullRepullKey, _clock().toUtc().toIso8601String());
    AppLogger.info('Re-downloading the whole school once after an upgrade');
  }

  /// Applies one pulled page. Rows that cannot be applied yet go to [waiting].
  Future<int> _applyPage(
    PullPage page,
    Map<String, _DeferredRow> waiting,
  ) async {
    var applied = 0;

    // Apply parents before children: a page is a flat map, and an item that
    // lands before its category would violate a foreign key.
    for (final entityKey in _ordered(page.records.keys)) {
      if (targets[entityKey] == null) {
        // An entity this build does not know about: ignore it rather than
        // crashing on a server that is ahead of the client.
        AppLogger.debug('Ignoring unknown entity "$entityKey" from server');
        continue;
      }

      for (final record in page.records[entityKey] ?? const []) {
        final row = _flatRecord(record);
        final id = readString(row, 'id');
        if (id.isEmpty) continue;
        final key = '$entityKey:$id';
        // A fresher copy of a row that was waiting replaces it.
        waiting.remove(key);
        switch (await _applyRow(entityKey, id, row)) {
          case _Applied.yes:
            applied++;
          case _Applied.skipped:
            break;
          case _Applied.failed:
            waiting[key] = _DeferredRow(entityKey, row);
        }
      }
    }

    return applied;
  }

  /// Tries the waiting rows again, parents first, until a pass applies none.
  Future<int> _retryWaiting(Map<String, _DeferredRow> waiting) async {
    var applied = 0;
    while (waiting.isNotEmpty) {
      var progress = 0;
      final entries = waiting.entries.toList()
        ..sort((a, b) {
          final order = _orderIndex(a.value.entity);
          return order.compareTo(_orderIndex(b.value.entity));
        });
      for (final entry in entries) {
        final row = entry.value.row;
        final id = readString(row, 'id');
        final result = await _applyRow(
          entry.value.entity,
          id,
          row,
          onlyIfNewer: true,
        );
        if (result == _Applied.failed) continue;
        waiting.remove(entry.key);
        if (result == _Applied.yes) {
          applied++;
          progress++;
        }
      }
      if (progress == 0) break;
    }
    return applied;
  }

  /// Applies one row, resolving last-write-wins in favour of whichever side
  /// has the newer timestamp — unless the local copy has an unsent edit, in
  /// which case a human decides.
  ///
  /// [onlyIfNewer] is set for rows replayed from the waiting list: by then the
  /// device may hold a fresher copy, which an old row must not overwrite.
  Future<_Applied> _applyRow(
    String entityKey,
    String id,
    Map<String, Object?> row, {
    bool onlyIfNewer = false,
  }) async {
    final target = targets[entityKey];
    if (target == null) return _Applied.skipped;

    final remoteUpdatedAt = readDateTimeOrNull(row, 'updated_at');
    final localState = await target.localState(id);
    final queued = await outbox.forRecord(entityKey, id);

    final localIsNewer =
        localState != null &&
        remoteUpdatedAt != null &&
        localState.updatedAt.isAfter(remoteUpdatedAt);

    if (onlyIfNewer && localState != null && remoteUpdatedAt != null) {
      if (!remoteUpdatedAt.isAfter(localState.updatedAt)) {
        return _Applied.skipped;
      }
    }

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
      return _Applied.skipped;
    }

    try {
      await target.applyRemote(row);
    } catch (error, stackTrace) {
      // Usually a parent that has not arrived yet. One bad record must never
      // fail the whole run: hold it back and keep applying the rest.
      AppLogger.debug('Holding back $entityKey $id: $error $stackTrace');
      return _Applied.failed;
    }
    // The server's copy now wins, so any queued local change is obsolete.
    if (queued != null) {
      await outbox.discardFor(entityKey, id);
    }
    return _Applied.yes;
  }

  int _orderIndex(String entity) {
    final order = targets.pullApplyOrder;
    final index = order.indexOf(entity);
    return index < 0 ? order.length : index;
  }

  List<String> _ordered(Iterable<String> entities) =>
      entities.toList()
        ..sort((a, b) => _orderIndex(a).compareTo(_orderIndex(b)));

  Future<Map<String, _DeferredRow>> _loadDeferred() async {
    final raw = await syncDao.meta(_deferredKey);
    final waiting = <String, _DeferredRow>{};
    if (raw == null || raw.isEmpty) return waiting;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return waiting;
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final entity = entry['entity']?.toString() ?? '';
        final row = entry['row'];
        if (entity.isEmpty || row is! Map) continue;
        final flat = row.map((k, v) => MapEntry(k.toString(), v as Object?));
        final id = readString(flat, 'id');
        if (id.isEmpty) continue;
        waiting['$entity:$id'] = _DeferredRow(entity, flat);
      }
    } on FormatException {
      AppLogger.warning('Dropping an unreadable list of waiting pulled rows');
    }
    return waiting;
  }

  Future<void> _saveDeferred(Map<String, _DeferredRow> waiting) async {
    final rows = waiting.values.toList();
    if (rows.length > _maxDeferred) {
      AppLogger.warning(
        '${rows.length - _maxDeferred} waiting pulled row(s) dropped; use '
        '"Download everything again" to recover them.',
      );
    }
    final kept = rows.take(_maxDeferred).toList();
    await syncDao.putMeta(
      _deferredKey,
      kept.isEmpty
          ? ''
          : jsonEncode([
              for (final row in kept) {'entity': row.entity, 'row': row.row},
            ]),
    );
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

enum _Applied { yes, skipped, failed }

class _DeferredRow {
  const _DeferredRow(this.entity, this.row);

  final String entity;
  final Map<String, Object?> row;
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
