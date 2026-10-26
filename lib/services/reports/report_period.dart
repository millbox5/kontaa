import 'dart:convert';

import 'package:intl/intl.dart';

/// One school term, as the school entered it.
class SchoolTerm {
  const SchoolTerm({
    required this.name,
    required this.start,
    required this.end,
  });

  final String name;

  /// Local dates, inclusive.
  final DateTime start;
  final DateTime end;

  bool contains(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    return !d.isBefore(start) && !d.isAfter(end);
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'start': DateFormat('yyyy-MM-dd').format(start),
    'end': DateFormat('yyyy-MM-dd').format(end),
  };

  static SchoolTerm? fromJson(Object? json) {
    if (json is! Map) return null;
    final start = DateTime.tryParse(json['start']?.toString() ?? '');
    final end = DateTime.tryParse(json['end']?.toString() ?? '');
    if (start == null || end == null || end.isBefore(start)) return null;
    return SchoolTerm(
      name: json['name']?.toString() ?? 'Term',
      start: start,
      end: end,
    );
  }

  /// Settings key the terms are stored under.
  static const settingsKey = 'school_terms';

  static List<SchoolTerm> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final entry in list) ?SchoolTerm.fromJson(entry)]
        ..sort((a, b) => a.start.compareTo(b.start));
    } on FormatException {
      return const [];
    }
  }

  static String encodeList(List<SchoolTerm> terms) =>
      jsonEncode([for (final t in terms) t.toJson()]);
}

/// The time ranges a report can cover.
enum PeriodKind {
  allTime('All time'),
  thisTerm('This term'),
  thisYear('This year'),
  last30Days('Last 30 days'),
  custom('Custom range');

  const PeriodKind(this.label);
  final String label;
}

/// A resolved time range. A null bound means "no limit on that side".
class ReportPeriod {
  const ReportPeriod({
    required this.kind,
    required this.label,
    this.from,
    this.to,
  });

  final PeriodKind kind;

  /// Shown on screen and printed on every export, e.g. "Term 1 · 9 Sep – 20
  /// Dec 2026".
  final String label;

  /// Inclusive start, UTC.
  final DateTime? from;

  /// Inclusive end, UTC.
  final DateTime? to;

  /// ISO bounds for SQL, with open ends turned into the widest values.
  String get fromIso => (from ?? DateTime.utc(1970)).toIso8601String();
  String get toIso => (to ?? DateTime.utc(9999)).toIso8601String();

  /// Builds the period for [kind], given the school's terms.
  ///
  /// * This term: the term that contains today, else the latest that ended.
  /// * This year: from the first to the last term of the academic year that
  ///   contains today; the calendar year when no terms are set.
  static ReportPeriod resolve(
    PeriodKind kind, {
    required List<SchoolTerm> terms,
    DateTime? customFrom,
    DateTime? customTo,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final day = DateFormat('d MMM yyyy');
    String range(DateTime a, DateTime b) =>
        '${day.format(a)} – ${day.format(b)}';

    switch (kind) {
      case PeriodKind.allTime:
        return const ReportPeriod(kind: PeriodKind.allTime, label: 'All time');
      case PeriodKind.last30Days:
        final start = DateTime(
          today.year,
          today.month,
          today.day,
        ).subtract(const Duration(days: 29));
        return ReportPeriod(
          kind: kind,
          label: 'Last 30 days · ${range(start, today)}',
          from: start.toUtc(),
          to: _endOfDay(today).toUtc(),
        );
      case PeriodKind.custom:
        final start = customFrom ?? DateTime(today.year, today.month, 1);
        final end = customTo ?? today;
        return ReportPeriod(
          kind: kind,
          label: range(start, end),
          from: DateTime(start.year, start.month, start.day).toUtc(),
          to: _endOfDay(end).toUtc(),
        );
      case PeriodKind.thisTerm:
        final term = _currentTerm(terms, today);
        if (term == null) {
          // No terms set: the last three months stand in for a term.
          final start = DateTime(today.year, today.month - 2, 1);
          return ReportPeriod(
            kind: kind,
            label: 'This term (no term dates set) · ${range(start, today)}',
            from: start.toUtc(),
            to: _endOfDay(today).toUtc(),
          );
        }
        return ReportPeriod(
          kind: kind,
          label: '${term.name} · ${range(term.start, term.end)}',
          from: term.start.toUtc(),
          to: _endOfDay(term.end).toUtc(),
        );
      case PeriodKind.thisYear:
        final year = _academicYear(terms, today);
        if (year == null) {
          final start = DateTime(today.year);
          final end = DateTime(today.year, 12, 31);
          return ReportPeriod(
            kind: kind,
            label: '${today.year} · ${range(start, end)}',
            from: start.toUtc(),
            to: _endOfDay(end).toUtc(),
          );
        }
        return ReportPeriod(
          kind: kind,
          label: 'Academic year · ${range(year.$1, year.$2)}',
          from: year.$1.toUtc(),
          to: _endOfDay(year.$2).toUtc(),
        );
    }
  }

  static DateTime _endOfDay(DateTime d) =>
      DateTime(d.year, d.month, d.day, 23, 59, 59, 999);

  static SchoolTerm? _currentTerm(List<SchoolTerm> terms, DateTime today) {
    for (final term in terms) {
      if (term.contains(today)) return term;
    }
    final past = terms.where((t) => t.end.isBefore(today)).toList();
    return past.isEmpty ? null : past.last;
  }

  /// Terms belong to one academic year when they follow each other with gaps
  /// of under four months. Returns the first start and last end of the year
  /// holding today (or the latest year before it).
  static (DateTime, DateTime)? _academicYear(
    List<SchoolTerm> terms,
    DateTime today,
  ) {
    if (terms.isEmpty) return null;
    final years = <List<SchoolTerm>>[];
    for (final term in terms) {
      if (years.isEmpty ||
          term.start.difference(years.last.last.end).inDays > 120) {
        years.add([term]);
      } else {
        years.last.add(term);
      }
    }
    final t = DateTime(today.year, today.month, today.day);
    for (final year in years.reversed) {
      if (!t.isBefore(year.first.start)) {
        return (year.first.start, year.last.end);
      }
    }
    return (years.first.first.start, years.first.last.end);
  }
}
