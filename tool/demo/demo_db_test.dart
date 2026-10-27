/// Builds the demo school database the tutorial video is recorded with.
///
///   DEMO_DB=/path/rssms.db DEMO_LICENCE_KEY=... \
///     flutter test tool/demo/demo_db_test.dart
///
/// The result is an ordinary Kontaa database: the app opens it like any other
/// and signs in as alice / "correct horse battery". Lives outside test/ so the
/// normal suite never runs it.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/images/image_tools.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/services/auth/auth_service.dart';
import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/licence_service.dart';
import 'package:kontaa/services/licence/offline_licence.dart';

import '../../test/support/demo_school.dart';

const schoolCode = 'GSK-2026';

/// A made-up signature: a run of loops of varying size and slant, ending in
/// a flourish, drawn with a pen-coloured stroke. Each seed looks different.
Future<String> _signature(int seed) async {
  final random = math.Random(seed);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 460, 170),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final slant = random.nextDouble() * 18 - 4;
  final base = 105.0 + random.nextDouble() * 15;
  final path = ui.Path()..moveTo(24, base - random.nextDouble() * 50);
  var x = 24.0;
  final loops = 4 + random.nextInt(5);
  for (var i = 0; i < loops; i++) {
    final w = 22 + random.nextDouble() * 34;
    final h = 30 + random.nextDouble() * 70;
    path.cubicTo(
      x + w * 0.1 + slant,
      base - h,
      x + w * 0.9 + slant,
      base - h * random.nextDouble(),
      x + w,
      base - random.nextDouble() * 12,
    );
    x += w;
  }
  // The flourish: back under the name, then off to the right.
  path.cubicTo(
    x + 30,
    base + 25,
    60 + random.nextDouble() * 60,
    base + 40,
    40 + random.nextDouble() * 40,
    base + 18,
  );
  path.quadraticBezierTo(x * 0.6, base + 30, x + 40, base + 8);
  final colours = [
    const ui.Color(0xFF1B2A8F),
    const ui.Color(0xFF14286E),
    const ui.Color(0xFF202020),
  ];
  canvas.drawPath(
    path,
    ui.Paint()
      ..color = colours[seed % colours.length]
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 3.4 + random.nextDouble() * 2
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round,
  );
  final image = await recorder.endRecording().toImage(460, 170);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return base64Encode(
    await ImageTools.cleanSignature(png!.buffer.asUint8List()),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('build the demo school database', () async {
    final path = Platform.environment['DEMO_DB'] ?? '';
    final key = Platform.environment['DEMO_LICENCE_KEY'] ?? '';
    if (path.isEmpty) fail('Set DEMO_DB to the database file to create.');

    final file = File(path);
    if (file.existsSync()) file.deleteSync();
    file.parent.createSync(recursive: true);

    final data = AppData(LocalDatabase.atPath(path));
    await data.db.open();

    final auth = AuthService(data);
    final first = await auth.createFirstAdministrator(
      schoolName: 'Groupe Scolaire Kigali',
      fullName: 'Alice Mukamana',
      username: 'alice',
      password: 'correct horse battery',
    );
    expect(first.isSuccess, isTrue, reason: first.message);

    final school = (await data.school.current())!;
    await data.school.save(
      school.copyWith(
        code: schoolCode,
        district: 'Gasabo',
        sector: 'Kimironko',
        phone: '0788 123 456',
        email: 'info@gskigali.rw',
        headTeacherName: 'Alice Mukamana',
        updatedAt: DateTime.now().toUtc(),
      ),
    );

    await seedDemoSchool(data);

    // Everyone has a (made-up) signature and a position for the form.
    final users = await data.users.activeUsers();
    for (final (i, user) in users.indexed) {
      await data.users.setSignature(user.id, await _signature(7 + i * 13));
    }
    final admin = (await data.users.findByUsername('alice'))!;
    await data.users.save(
      admin.copyWith(
        jobTitle: 'Head teacher',
        email: 'alice@gskigali.rw',
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    final diane = await data.users.findByUsername('diane');
    if (diane != null) {
      await data.users.save(
        diane.copyWith(
          jobTitle: 'Workshop Assistant',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }

    // The demo school's crest, if one was made for it.
    final logo = Platform.environment['DEMO_LOGO'] ?? '';
    if (logo.isNotEmpty && File(logo).existsSync()) {
      final current = (await data.school.current())!;
      await data.school.save(
        current.copyWith(logoPath: logo, updatedAt: DateTime.now().toUtc()),
      );
    }

    // A school that syncs: nothing waiting, everything already on the server.
    final db = await data.db.database;
    await db.delete('sync_queue');
    for (final row in await db.rawQuery(
      "SELECT m.name FROM sqlite_master m WHERE m.type = 'table' AND "
      "EXISTS (SELECT 1 FROM pragma_table_info(m.name) p WHERE p.name = 'sync_state')",
    )) {
      await db.update(row['name']! as String, {'sync_state': 'synced'});
    }

    if (key.isNotEmpty) {
      final pem = File('assets/keys/public.pem').readAsStringSync();
      final licences = LicenceService(
        licences: data.licences,
        school: data.school,
        codec: const LicenceCodec(secret: ''),
        offlineCodec: OfflineLicenceCodec(publicKeyPem: pem),
        hmacEnabled: false,
      );
      final result = await licences.activate(key);
      expect(result.succeeded, isTrue, reason: result.toString());
    }

    await data.db.close();
  });
}
