import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One school's local database on this computer.
class Workspace {
  const Workspace({
    required this.id,
    required this.fileName,
    this.schoolId = '',
    this.schoolName = '',
    this.accounts = const {},
  });

  /// `default` for the original database, else derived from the school.
  final String id;
  final String fileName;

  /// The cloud school this database belongs to, once known.
  final String schoolId;
  final String schoolName;

  /// Usernames and emails (lower-case) that have signed in here.
  final Set<String> accounts;

  bool get isDefault => id == WorkspaceRegistry.defaultId;

  Workspace copyWith({
    String? schoolId,
    String? schoolName,
    Set<String>? accounts,
  }) => Workspace(
    id: id,
    fileName: fileName,
    schoolId: schoolId ?? this.schoolId,
    schoolName: schoolName ?? this.schoolName,
    accounts: accounts ?? this.accounts,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'file': fileName,
    'schoolId': schoolId,
    'schoolName': schoolName,
    'accounts': accounts.toList()..sort(),
  };

  static Workspace? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id']?.toString() ?? '';
    final file = json['file']?.toString() ?? '';
    if (id.isEmpty || file.isEmpty) return null;
    return Workspace(
      id: id,
      fileName: file,
      schoolId: json['schoolId']?.toString() ?? '',
      schoolName: json['schoolName']?.toString() ?? '',
      accounts: {
        if (json['accounts'] is List)
          for (final a in json['accounts'] as List) a.toString().toLowerCase(),
      },
    );
  }
}

/// Which local database belongs to which school on this computer.
///
/// Each school gets its own SQLite file, so two schools sharing a computer
/// never see, sync or overwrite each other's records, and each keeps its own
/// licence. The registry is a small JSON file next to the databases, read
/// before any database is opened.
class WorkspaceRegistry {
  WorkspaceRegistry(this.file);

  final File file;

  static const String defaultId = 'default';
  static const String defaultFile = 'rssms.db';

  static Future<WorkspaceRegistry> forApplication() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return WorkspaceRegistry(File(p.join(directory.path, 'workspaces.json')));
  }

  String? _active;
  Map<String, Workspace>? _items;

  Future<void> _load() async {
    if (_items != null) return;
    final items = <String, Workspace>{
      defaultId: const Workspace(id: defaultId, fileName: defaultFile),
    };
    var active = defaultId;
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map) {
          for (final raw in (json['items'] as List? ?? const [])) {
            final ws = Workspace.fromJson(raw);
            if (ws != null) items[ws.id] = ws;
          }
          final saved = json['active']?.toString();
          if (saved != null && items.containsKey(saved)) active = saved;
        }
      }
    } on Object {
      // A damaged registry falls back to the original database.
    }
    _items = items;
    _active = active;
  }

  Future<void> _save() async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'active': _active,
        'items': [for (final ws in _items!.values) ws.toJson()],
      }),
      flush: true,
    );
    await temp.rename(file.path);
  }

  Future<Workspace> active() async {
    await _load();
    return _items![_active]!;
  }

  Future<List<Workspace>> all() async {
    await _load();
    return _items!.values.toList();
  }

  Future<Workspace?> byId(String id) async {
    await _load();
    return _items![id];
  }

  Future<Workspace?> forSchool(String schoolId) async {
    if (schoolId.isEmpty) return null;
    await _load();
    for (final ws in _items!.values) {
      if (ws.schoolId == schoolId) return ws;
    }
    return null;
  }

  /// The database an account last signed in to, for offline sign-in.
  Future<Workspace?> forAccount(String handle) async {
    final key = handle.trim().toLowerCase();
    if (key.isEmpty) return null;
    await _load();
    for (final ws in _items!.values) {
      if (ws.accounts.contains(key)) return ws;
    }
    return null;
  }

  /// The database for [schoolId], created (as an entry) when it is new.
  Future<Workspace> ensureForSchool(String schoolId, String schoolName) async {
    final existing = await forSchool(schoolId);
    if (existing != null) return existing;
    final safe = schoolId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final id = 'school-$safe';
    final ws = Workspace(
      id: id,
      fileName: 'rssms-$id.db',
      schoolId: schoolId,
      schoolName: schoolName,
    );
    _items![id] = ws;
    await _save();
    return ws;
  }

  Future<void> setActive(String id) async {
    await _load();
    if (!_items!.containsKey(id)) {
      throw ArgumentError('Unknown workspace $id');
    }
    _active = id;
    await _save();
  }

  /// Records that [handles] signed in to workspace [id] (and, the first time,
  /// which school it belongs to).
  Future<void> recordAccount(
    String id, {
    required Iterable<String> handles,
    String? schoolId,
    String? schoolName,
  }) async {
    await _load();
    final ws = _items![id];
    if (ws == null) return;
    // An account belongs to one database: drop it from any other.
    final keys = {
      for (final h in handles)
        if (h.trim().isNotEmpty) h.trim().toLowerCase(),
    };
    for (final other in _items!.values.toList()) {
      if (other.id == id) continue;
      final remaining = other.accounts.difference(keys);
      if (remaining.length != other.accounts.length) {
        _items![other.id] = other.copyWith(accounts: remaining);
      }
    }
    _items![id] = ws.copyWith(
      accounts: {...ws.accounts, ...keys},
      schoolId: ws.schoolId.isEmpty ? schoolId : null,
      schoolName: (schoolName != null && schoolName.isNotEmpty)
          ? schoolName
          : null,
    );
    await _save();
  }

  /// Drops a workspace nobody ever signed in to (a sign-in that was abandoned
  /// after switching). The default workspace is never removed.
  Future<void> discardIfUnused(String id, Directory databases) async {
    await _load();
    final ws = _items![id];
    if (ws == null || ws.isDefault || ws.accounts.isNotEmpty) return;
    _items!.remove(id);
    if (_active == id) _active = defaultId;
    await _save();
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File(p.join(databases.path, '${ws.fileName}$suffix'));
      if (await f.exists()) await f.delete();
    }
  }
}
