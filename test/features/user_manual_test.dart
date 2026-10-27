import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundled user manual is a PDF', () async {
    final data = await rootBundle.load('assets/manual/kontaa-user-manual.pdf');
    final header = data.buffer.asUint8List(data.offsetInBytes, 5);

    expect(data.lengthInBytes, greaterThan(100000));
    expect(utf8.decode(header), '%PDF-');
  });
}
