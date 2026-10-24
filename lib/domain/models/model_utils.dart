/// Defensive readers used by every `fromMap`/`fromJson` in the domain layer.
///
/// Rows arrive from SQLite (typed), from MySQL over HTTP (JSON) and from
/// fixtures in tests, so each accessor tolerates nulls, string-encoded numbers
/// and timestamps in either ISO-8601 or millisecond form instead of throwing.
library;

import 'dart:convert';

String readString(
  Map<String, Object?> map,
  String key, {
  String fallback = '',
}) {
  final value = map[key];
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

String? readStringOrNull(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  final text = value is String ? value : value.toString();
  return text.isEmpty ? null : text;
}

int readInt(Map<String, Object?> map, String key, {int fallback = 0}) {
  final value = map[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

int? readIntOrNull(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

double readDouble(Map<String, Object?> map, String key, {double fallback = 0}) {
  final value = map[key];
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

bool readBool(Map<String, Object?> map, String key, {bool fallback = false}) {
  final value = map[key];
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalised = value.toLowerCase();
    if (normalised == '1' || normalised == 'true' || normalised == 'yes') {
      return true;
    }
    if (normalised == '0' || normalised == 'false' || normalised == 'no') {
      return false;
    }
  }
  return fallback;
}

/// Accepts ISO-8601 text, epoch milliseconds (int) or epoch seconds.
DateTime readDateTime(
  Map<String, Object?> map,
  String key, {
  DateTime? fallback,
}) {
  final parsed = readDateTimeOrNull(map, key);
  return parsed ?? fallback ?? DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? readDateTimeOrNull(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is int) return _fromEpoch(value);
  if (value is num) return _fromEpoch(value.toInt());
  if (value is String) {
    if (value.isEmpty) return null;
    final iso = DateTime.tryParse(value);
    if (iso != null) return iso;
    final epoch = int.tryParse(value);
    if (epoch != null) return _fromEpoch(epoch);
  }
  return null;
}

DateTime _fromEpoch(int value) {
  // Anything that looks like seconds rather than milliseconds is scaled up.
  return value.abs() < 100000000000
      ? DateTime.fromMillisecondsSinceEpoch(value * 1000)
      : DateTime.fromMillisecondsSinceEpoch(value);
}

/// Decodes a JSON column that holds a list of strings.
List<String> readStringList(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return const [];
  if (value is List) return value.map((e) => e.toString()).toList();
  if (value is String && value.isNotEmpty) {
    final decoded = _tryDecode(value);
    if (decoded is List) return decoded.map((e) => e.toString()).toList();
    return value
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return const [];
}

/// Decodes a JSON object column, returning an empty map when absent/invalid.
Map<String, Object?> readMap(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  if (value is String && value.isNotEmpty) {
    final decoded = _tryDecode(value);
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  }
  return const {};
}

Object? _tryDecode(String value) {
  try {
    return jsonDecode(value);
  } on FormatException {
    return null;
  }
}

/// Encodes a value for storage in a JSON/TEXT column, or null when empty.
String? encodeJson(Object? value) {
  if (value == null) return null;
  if (value is Map && value.isEmpty) return null;
  if (value is List && value.isEmpty) return null;
  return jsonEncode(value);
}

/// ISO-8601 UTC timestamp, the format used in every `TEXT` timestamp column.
String encodeDateTime(DateTime value) => value.toUtc().toIso8601String();

/// Same as [encodeDateTime] but tolerates null.
String? encodeDateTimeOrNull(DateTime? value) =>
    value == null ? null : encodeDateTime(value);
