import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/rbac/permissions.dart';

/// The server seed and the Flutter app each carry a copy of the permission
/// catalogue. If they drift, the app shows a button the API rejects — the worst
/// kind of bug, because it only appears once someone clicks it.
///
/// These tests read the SQL migration and compare it with
/// [Permissions.defaultMatrix] so drift fails the build instead of production.
void main() {
  final seedFile = File('database/migrations/002_seed_rbac.sql');

  late final String seed;

  setUpAll(() {
    expect(
      seedFile.existsSync(),
      isTrue,
      reason:
          'Run tests from the package root: ${seedFile.path} was not found.',
    );
    seed = seedFile.readAsStringSync();
  });

  /// Codes listed in the `INSERT INTO permissions` statement.
  Set<String> permissionCodesFromSeed() {
    final block = _statement(seed, 'INSERT INTO permissions');
    // Each row starts with ('module.action', ...)
    return RegExp(r"\('([a-z]+\.[a-z]+)'").allMatches(block).groupValues(1);
  }

  /// Explicit role_permissions grants, keyed by role id.
  Map<String, Set<String>> explicitGrantsFromSeed() {
    final result = <String, Set<String>>{};
    // dotAll so the capture spans the multi-line VALUES list.
    for (final match in RegExp(
      r'INSERT INTO role_permissions \(role_id, permission_code\) VALUES(.*?)ON DUPLICATE',
      dotAll: true,
    ).allMatches(seed)) {
      final body = match.group(1)!;
      for (final grant in RegExp(
        r"\('(role_[a-z_]+)', '([a-z]+\.[a-z]+)'\)",
      ).allMatches(body)) {
        result
            .putIfAbsent(grant.group(1)!, () => <String>{})
            .add(grant.group(2)!);
      }
    }
    return result;
  }

  /// Roles whose grants are built with `SELECT ... FROM permissions`, i.e. all.
  Set<String> rolesGrantedEverything() {
    final result = <String>{};
    for (final match in RegExp(
      r"SELECT '(role_[a-z_]+)', code FROM permissions",
    ).allMatches(seed)) {
      result.add(match.group(1)!);
    }
    return result;
  }

  group('permission catalogue', () {
    test('the SQL seed defines exactly the app catalogue', () {
      expect(
        permissionCodesFromSeed(),
        Permissions.allCodes,
        reason:
            'database/migrations/002_seed_rbac.sql and '
            'lib/domain/rbac/permissions.dart have drifted apart.',
      );
    });

    test('every permission code is module.action and unique', () {
      expect(
        Permissions.allCodes.length,
        Permissions.byModule.values.fold<int>(
          0,
          (sum, list) => sum + list.length,
        ),
      );
      for (final code in Permissions.allCodes) {
        final parts = code.split('.');
        expect(parts, hasLength(2), reason: '$code is not module.action');
      }
    });
  });

  group('built-in roles', () {
    test('the seed defines exactly the roles the app knows about', () {
      final seeded = RegExp(
        r"\('(role_[a-z_]+)',\s+NULL, '([a-z_]+)'",
      ).allMatches(seed).map((m) => m.group(2)!).toSet();

      expect(seeded, UserRoleCode.values.map((r) => r.storageKey).toSet());
    });

    test('super_admin and school_admin are granted the whole catalogue', () {
      final all = rolesGrantedEverything();
      expect(all, contains('role_${UserRoleCode.superAdmin.storageKey}'));
      expect(all, contains('role_${UserRoleCode.schoolAdmin.storageKey}'));

      for (final code in UserRoleCode.values) {
        final expected = Permissions.defaultMatrix[code]!;
        if (all.contains('role_${code.storageKey}')) {
          expect(
            expected,
            Permissions.allCodes,
            reason:
                '${code.label} is granted everything in SQL, so the Dart '
                'matrix must also list every code.',
          );
        }
      }
    });

    test('explicitly granted roles match the Dart matrix exactly', () {
      final grants = explicitGrantsFromSeed();
      expect(grants, isNotEmpty);

      for (final entry in grants.entries) {
        final code = UserRoleCode.values.firstWhere(
          (r) => 'role_${r.storageKey}' == entry.key,
        );
        expect(
          entry.value,
          Permissions.defaultMatrix[code],
          reason: 'SQL grants for ${entry.key} differ from the Dart matrix.',
        );
      }
    });

    test('every role keeps a way in: nothing is granted an empty bundle', () {
      for (final code in UserRoleCode.values) {
        expect(
          Permissions.defaultMatrix[code],
          isNotEmpty,
          reason: '${code.label} would be able to do nothing at all.',
        );
      }
    });
  });

  group('least privilege', () {
    test('a storekeeper cannot approve requisitions or manage users', () {
      final storekeeper = Permissions.defaultMatrix[UserRoleCode.storekeeper]!;
      expect(storekeeper, isNot(contains('requisitions.approve')));
      expect(storekeeper, isNot(contains('users.manage')));
      expect(storekeeper, isNot(contains('stock.approve')));
      // ...but must be able to do the job.
      expect(storekeeper, contains('stock.create'));
      expect(storekeeper, contains('requisitions.fulfil'));
    });

    test('a department head cannot touch stock or inventory records', () {
      final head = Permissions.defaultMatrix[UserRoleCode.departmentHead]!;
      expect(head, contains('requisitions.create'));
      expect(head, isNot(contains('stock.create')));
      expect(head, isNot(contains('inventory.create')));
      expect(head, isNot(contains('inventory.delete')));
    });

    test('only administrators and auditors may read the audit trail', () {
      final allowed = UserRoleCode.values
          .where((r) => Permissions.defaultMatrix[r]!.contains('audit.view'))
          .toSet();

      expect(allowed, {
        UserRoleCode.superAdmin,
        UserRoleCode.schoolAdmin,
        UserRoleCode.auditor,
      });
    });

    test('a viewer is read-only', () {
      final viewer = Permissions.defaultMatrix[UserRoleCode.viewer]!;
      for (final code in viewer) {
        expect(
          code.split('.').last,
          'view',
          reason: 'a viewer must not be able to $code',
        );
      }
    });

    test('a storekeeper cannot activate a licence', () {
      expect(
        Permissions.defaultMatrix[UserRoleCode.storekeeper],
        isNot(contains('licence.activate')),
      );
    });
  });

  group('lookups', () {
    test('byCode resolves every catalogue entry and rejects unknown ones', () {
      for (final code in Permissions.allCodes) {
        expect(Permissions.byCode(code), isNotNull);
        expect(Permissions.byCode(code)!.code, code);
      }
      expect(Permissions.byCode('stock.fly'), isNull);
    });

    test('roleHas agrees with the matrix', () {
      expect(
        Permissions.roleHas(UserRoleCode.storekeeper, 'stock.create'),
        isTrue,
      );
      expect(Permissions.roleHas(UserRoleCode.viewer, 'stock.create'), isFalse);
    });
  });
}

/// Extracts one statement, from its keyword to the terminating semicolon.
String _statement(String sql, String keyword) {
  final start = sql.indexOf(keyword);
  expect(start, isNonNegative, reason: '"$keyword" not found in the seed file');
  final end = sql.indexOf(';', start);
  return sql.substring(start, end == -1 ? sql.length : end);
}

extension on Iterable<RegExpMatch> {
  /// Convenience accessor: group [index] of every match.
  Set<String> groupValues(int index) => map((m) => m.group(index)!).toSet();
}
