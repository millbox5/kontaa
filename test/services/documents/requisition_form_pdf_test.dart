import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/images/image_tools.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/domain/rwanda.dart';
import 'package:kontaa/services/documents/requisition_form.dart';
import 'package:kontaa/services/documents/requisition_form_pdf.dart';

/// The printed requisition form follows the school's paper one. Set
/// KONTAA_FORM_OUT to a file path to keep a sample PDF for a visual check.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final builder = RequisitionFormPdf(
    loadAsset: (asset) async => File(asset).readAsBytes(),
  );

  School school({String? logoPath}) => School(
    id: 'school',
    name: 'Busasamana Technical Secondary School',
    code: 'BTSS',
    type: SchoolType.secondary,
    district: 'Nyanza',
    sector: 'Busasamana',
    cell: '',
    village: '',
    phone: '0788970917',
    email: 'busasamanatvet@gmail.com',
    headTeacherName: '',
    academicYear: '2025-2026',
    currency: 'RWF',
    logoPath: logoPath,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  Future<Uint8List> signature() async {
    // A pen stroke on off-white paper, as a phone photo would give.
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 400, 200),
      ui.Paint()..color = const ui.Color(0xFFF2F0EA),
    );
    final path = ui.Path()
      ..moveTo(40, 150)
      ..cubicTo(120, 20, 200, 180, 360, 60);
    canvas.drawPath(
      path,
      ui.Paint()
        ..color = const ui.Color(0xFF1A2A8C)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    final image = await recorder.endRecording().toImage(400, 200);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return ImageTools.cleanSignature(data!.buffer.asUint8List());
  }

  RequisitionForm form({Uint8List? sig, int lines = 3}) => RequisitionForm(
    school: school(),
    voucherNo: 'REQ-2026-AB12-0007',
    date: DateTime(2026, 5, 28),
    trade: 'WOT',
    lines: [
      for (var i = 0; i < lines; i++)
        RequisitionFormLine(
          item: i == 0 ? 'Mèche de machine' : 'Item ${i + 1}',
          quantityRequisitioned: '4',
          quantityReceived: i == 0 ? '4' : null,
          observation: i == 0 ? 'Received' : '',
        ),
    ],
    requester: RequisitionFormSigner(
      label: 'Requested by',
      title: 'Workshop Assistant',
      name: 'Rwabuyanga Cyrille',
      signature: sig,
      signedAt: DateTime(2026, 5, 28),
    ),
    signers: [
      RequisitionFormSigner(
        label: 'Verified by',
        title: 'Head of Department/Sector',
        name: 'Niyomugabo Alphonse',
        signature: sig,
        signedAt: DateTime(2026, 5, 28),
      ),
      RequisitionFormSigner(
        label: 'Verified by',
        title: 'Logistics officer',
        name: 'Hilarie Mukeshimana',
        signature: sig,
      ),
      const RequisitionFormSigner(
        label: 'Approved by',
        name: 'Mvumvaneza Elise',
      ),
      const RequisitionFormSigner(
        label: 'Checked by',
        title: 'DHT in charge of studies',
        name: 'Mukunzwa Gilbert',
        rejected: true,
      ),
    ],
  );

  test('a cleaned signature has a transparent background', () async {
    final png = await signature();
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    final pixels = (await image.toByteData())!.buffer.asUint8List();
    // The top-left corner was paper: now fully transparent.
    expect(pixels[3], 0);
    // Something is opaque: the ink survived.
    var ink = 0;
    for (var i = 3; i < pixels.length; i += 4) {
      if (pixels[i] > 200) ink++;
    }
    expect(ink, greaterThan(50));
    expect(image.width, lessThanOrEqualTo(640));
  });

  test('a blank page is not taken for a signature', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 200, 100),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    final image = await recorder.endRecording().toImage(200, 100);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    expect(
      () => ImageTools.cleanSignature(data!.buffer.asUint8List()),
      throwsFormatException,
    );
  });

  test('the form prints as one A4 page with the letterhead', () async {
    final bytes = await builder.build(form(sig: await signature()));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(_pages(bytes), 1);
    final out = Platform.environment['KONTAA_FORM_OUT'];
    if (out != null && out.isNotEmpty) await File(out).writeAsBytes(bytes);
  });

  test('a long request adds rows and pages instead of overflowing', () async {
    final bytes = await builder.build(form(lines: 60));
    expect(_pages(bytes), greaterThan(1));
  });

  test('the food (kitchen) variant prints as a valid PDF', () async {
    final bytes = await builder.build(
      form(sig: await signature()),
      variant: RequisitionFormVariant.food,
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(_pages(bytes), 1);
    final out = Platform.environment['KONTAA_FOOD_FORM_OUT'];
    if (out != null && out.isNotEmpty) await File(out).writeAsBytes(bytes);
  });

  test('a missing logo or coat of arms does not stop the print', () async {
    final bare = RequisitionFormPdf(loadAsset: (_) async => null);
    final bytes = await bare.build(form());
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('districts give the province line of the letterhead', () {
    expect(RwandaProvinces.letterheadLine('Nyanza'), 'SOUTHERN PROVINCE');
    expect(
      RwandaProvinces.letterheadLine('nyanza district'),
      'SOUTHERN PROVINCE',
    );
    expect(RwandaProvinces.letterheadLine('Gasabo'), 'CITY OF KIGALI');
    expect(RwandaProvinces.letterheadLine('Atlantis'), isNull);
    var total = 0;
    for (final names in RwandaProvinces.districts.values) {
      total += names.length;
    }
    expect(total, 30);
  });

  test('the five signer places on the form are named by default', () {
    expect(
      FormSignerPlaces.defaults,
      hasLength(Department.defaultMaxApprovers),
    );
    expect(
      [for (final p in FormSignerPlaces.defaults) p.title],
      [
        'Head of Department/Sector',
        'Logistics officer',
        'Head teacher',
        'DHT in charge of studies',
        'Bursar',
      ],
    );
    expect(FormSignerPlaces.forIndex(0).label, 'Verified by');
    expect(FormSignerPlaces.forIndex(9).title, 'Bursar');
    for (final place in FormSignerPlaces.defaults) {
      expect(FormSignerPlaces.labels, contains(place.label));
    }
  });
}

int _pages(Uint8List bytes) =>
    RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(bytes)).length;
