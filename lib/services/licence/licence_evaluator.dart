import '../../domain/enums.dart';
import '../../domain/models/licence.dart';

/// Decides what a licence permits *right now*.
///
/// Deliberately pure — no database, no clock, no I/O — so the whole expiry and
/// grace matrix can be tested by passing a date. [LicenceService] supplies the
/// stored licence and the current time.
class LicenceEvaluator {
  const LicenceEvaluator({this.graceDays = defaultGraceDays});

  /// How long a school may keep working after expiry.
  ///
  /// A school whose licence lapses on a Friday must not be locked out of its
  /// own stock records on Monday morning while the bursar chases a renewal, so
  /// the app keeps working read-write for a fortnight and warns throughout.
  static const int defaultGraceDays = 14;

  /// The expiry date itself counts as licensed, so a licence never dies in the
  /// middle of a working day.
  static const int _expiryDayIsIncluded = 1;

  /// Warn on the dashboard from this many days before expiry.
  static const int warningThresholdDays = 30;

  /// Refuse to write once the grace period has also elapsed.
  final int graceDays;

  /// Evaluates [licence] at [now]. Pass null for a never-activated install.
  ///
  /// Counts in whole **calendar days**, not elapsed hours. A bursar who is told
  /// "you have 13 days left" and finds the app locked the next afternoon would
  /// rightly call it a bug, so the day boundary is what counts.
  LicenceState evaluate(Licence? licence, {required DateTime now}) {
    if (licence == null) return const LicenceState.unlicensed();

    final payload = licence.payload;
    final expiresAt = payload.expiresAt.toUtc();

    // A clock wound back before the issue date would make the day arithmetic
    // run backwards and hand the school a fresh grace period, so evaluation is
    // clamped to the issue date. The licence can still expire on its own date,
    // and a dead motherboard battery never locks a school out of its records.
    final issuedAt = payload.issuedAt.toUtc();
    final utcNow = now.toUtc();
    final staleClock = utcNow.isBefore(issuedAt);
    final instant = staleClock ? issuedAt : utcNow;

    // The expiry day and the `graceDays` whole days after it are all licensed,
    // so grace ends at midnight starting the day after the last grace day.
    final expiryDay = _startOfDay(expiresAt);
    final graceEnds = expiryDay.add(
      Duration(days: graceDays + _expiryDayIsIncluded),
    );

    final today = _startOfDay(instant);
    // `a.difference(b)` is `a - b`, so subtracting the other way round would
    // report every licence as already expired.
    final daysRemaining = expiryDay.difference(today).inDays;
    final clockWarning = staleClock
        ? 'This computer\'s clock is set behind the licence issue date. Set it '
              'right to see the true time remaining. '
        : '';

    // A term under a day is a demo key: the operator chose minutes or seconds,
    // so it must end at that instant instead of surviving to the end of the
    // calendar day, and it gets no renewal grace.
    if (expiresAt.difference(issuedAt) < const Duration(days: 1)) {
      if (!instant.isAfter(expiresAt)) {
        return LicenceState(
          status: LicenseStatus.active,
          daysRemaining: 0,
          graceDaysUsed: 0,
          graceDaysRemaining: 0,
          payload: payload,
          message:
              '$clockWarning${_activeMessage(payload, expiresAt, 0, instant)}',
        );
      }
      return LicenceState(
        status: LicenseStatus.expired,
        daysRemaining: daysRemaining,
        graceDaysUsed: 0,
        graceDaysRemaining: 0,
        payload: payload,
        message:
            'The licence expired on ${_date(expiresAt)} at '
            '${_time(expiresAt)}. Stock records are read-only until the '
            'licence is renewed.',
      );
    }

    // Still inside the expiry day.
    if (!today.isAfter(expiryDay)) {
      return LicenceState(
        status: LicenseStatus.active,
        daysRemaining: daysRemaining,
        graceDaysUsed: 0,
        graceDaysRemaining: graceDays,
        payload: payload,
        message:
            '$clockWarning${_activeMessage(payload, expiresAt, daysRemaining, instant)}',
      );
    }

    if (today.isBefore(graceEnds)) {
      final graceRemaining = graceEnds.difference(today).inDays;
      return LicenceState(
        status: LicenseStatus.inGrace,
        daysRemaining: daysRemaining,
        graceDaysUsed: graceDays - graceRemaining,
        graceDaysRemaining: graceRemaining,
        payload: payload,
        message:
            'The licence expired on ${_date(expiresAt)}. You have '
            '$graceRemaining day${graceRemaining == 1 ? '' : 's'} left to '
            'renew. Please contact your supplier.',
      );
    }

    return LicenceState(
      status: LicenseStatus.expired,
      daysRemaining: daysRemaining,
      graceDaysUsed: graceDays,
      graceDaysRemaining: 0,
      payload: payload,
      message:
          'The licence expired on ${_date(expiresAt)} and the '
          '$graceDays-day grace period has ended. Stock records are '
          'read-only until the licence is renewed.',
    );
  }

  /// Checks the stored licence still matches this installation.
  ///
  /// Run on every start-up: a database copied to another school's computer
  /// carries the original school's licence with it.
  LicenceState validateBinding(
    Licence licence, {
    required String schoolCode,
    required String machineId,
    required DateTime now,
  }) {
    final payload = licence.payload;

    if (schoolCode.isNotEmpty && payload.schoolCode != schoolCode) {
      return LicenceState(
        status: LicenseStatus.invalid,
        daysRemaining: 0,
        graceDaysUsed: 0,
        graceDaysRemaining: 0,
        payload: payload,
        message:
            'This licence was issued to school ${payload.schoolCode}, '
            'but this installation is configured for $schoolCode.',
      );
    }

    if (payload.machineId != null &&
        payload.machineId!.isNotEmpty &&
        payload.machineId != machineId) {
      return LicenceState(
        status: LicenseStatus.invalid,
        daysRemaining: 0,
        graceDaysUsed: 0,
        graceDaysRemaining: 0,
        payload: payload,
        message:
            'This licence is activated on a different computer. '
            'Contact your supplier to move it.',
      );
    }

    return evaluate(licence, now: now);
  }

  /// Whether the plan includes a feature.
  static bool planIncludes(LicencePayload? payload, String feature) =>
      payload?.plan.features.contains(feature) ?? false;

  /// Wording for a licence that is still active.
  ///
  /// A demo key can be issued for a single minute, so the usual "expires in
  /// 0 days" would be both wrong and alarming. Anything under a day is
  /// counted in hours or minutes instead.
  static String _activeMessage(
    LicencePayload payload,
    DateTime expiresAt,
    int daysRemaining,
    DateTime now,
  ) {
    if (payload.isLifetime) {
      return 'Licensed permanently. This key never expires.';
    }

    final exact = expiresAt.difference(now.toUtc());
    if (exact <= const Duration(minutes: 1)) {
      final seconds = exact.inSeconds.clamp(0, 60);
      return 'The licence expires in $seconds second'
          '${seconds == 1 ? '' : 's'}. Renew it now to keep working.';
    }
    if (exact <= const Duration(hours: 1)) {
      final minutes = exact.inMinutes.clamp(0, 60);
      return 'The licence expires in $minutes minute'
          '${minutes == 1 ? '' : 's'}. Renew it now to keep working.';
    }
    if (exact < const Duration(days: 1)) {
      final hours = exact.inHours;
      return 'The licence expires in $hours hour'
          '${hours == 1 ? '' : 's'}. Plan the renewal now.';
    }

    return daysRemaining <= warningThresholdDays
        ? 'The licence expires in $daysRemaining day'
              '${daysRemaining == 1 ? '' : 's'} '
              '(${_date(expiresAt)}). Plan the renewal now.'
        : 'Licensed until ${_date(expiresAt)}.';
  }

  /// Midnight UTC starting the day [value] falls on.
  static DateTime _startOfDay(DateTime value) {
    final utc = value.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
  }

  static String _date(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  static String _time(DateTime value) {
    final local = value.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$hour:$minute:$second';
  }
}
