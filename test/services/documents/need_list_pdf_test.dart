import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/services/documents/need_list_document.dart';
import 'package:kontaa/services/documents/need_list_pdf.dart';

/// The document must arrive as a real PDF with the school's own type on it, so
/// these tests check the bytes rather than a screenshot.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final builder = NeedListPdfBuilder();

  NeedListDocument document({int lines = 2, String? logoPath}) =>
      NeedListDocument(
        school: _school(logoPath: logoPath),
        documentNo: 'REQ-2026-0007',
        preparedAt: DateTime.utc(2026, 3, 4, 9, 30),
        department: 'Science',
        purpose: 'Practical lessons for the term',
        preparedBy: 'A. Uwase',
        storeName: 'Main store',
        machineLabel: 'desk-01 · ab12cd34',
        lines: [
          for (var index = 0; index < lines; index++)
            NeedListLine(
              itemCode: 'ITM-${index + 1}',
              itemName: index == 0
                  ? 'Chalk white'
                  : 'Exercise book ${index + 1}',
              category: 'Stationery',
              unit: 'Piece',
              onHand: 3,
              reorderLevel: 10,
              quantityRequested: 25 + index,
            ),
        ],
      );

  test(
    'the Gilroy files shipped for documents are real TrueType fonts',
    () async {
      // The PDF writer reads outlines from `glyf`; a CFF/OTF file would embed
      // with no metrics at all, so this is the conversion being proven.
      for (final asset in const [
        'fonts/truetype/Gilroy-Light.ttf',
        'fonts/truetype/Gilroy-ExtraBold.ttf',
      ]) {
        final data = await rootBundle.load(asset);
        expect(
          Uint8List.view(data.buffer, data.offsetInBytes, 4),
          equals(const [0x00, 0x01, 0x00, 0x00]),
          reason: '$asset is not TrueType out of line',
        );
      }
    },
  );

  test('a short list renders as one page of PDF bytes', () async {
    final bytes = await builder.build(document());

    expect(bytes, isA<Uint8List>());
    expect(
      String.fromCharCodes(bytes.take(5)),
      '%PDF-',
      reason: 'the file must open in any reader',
    );
    expect(_pages(bytes), 1);
  });

  test('a long list paginates instead of overflowing', () async {
    final bytes = await builder.build(document(lines: 250));
    expect(_pages(bytes), greaterThan(1));
  });

  test('a logo that is not there does not stop the print', () async {
    final bytes = await builder.build(document(logoPath: '/no/such/logo.png'));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}

/// Page count, taken from the page dictionaries: `/Type /Page` but not
/// `/Type /Pages`, which is how dart_pdf writes the page tree.
int _pages(Uint8List bytes) =>
    RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)).length;

School _school({String? logoPath}) => School(
  id: 'school_1',
  name: 'GS Kigali',
  code: 'SCH-001',
  type: SchoolType.secondary,
  district: 'Kigali City',
  sector: 'Nyarugenge',
  cell: 'Nyamirambo',
  village: 'Rond Pennier',
  phone: '+250 788 000 000',
  email: 'gs.kigali@example.rw',
  headTeacherName: 'J. Mugisha',
  academicYear: '2026',
  currency: 'RWF',
  motto: 'Knowledge · Discipline · Service',
  logoPath: logoPath,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);
