import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/rwanda.dart';
import 'requisition_form.dart';

/// Loads a bundled asset (the coat of arms); replaced in tests.
typedef FormAssetLoader = Future<Uint8List?> Function(String asset);

/// Prints a requisition the way the school's paper form looks: the Republic
/// of Rwanda letterhead with the coat of arms on the left and the school logo
/// on the right, the ruled table, and the signature boxes with each person's
/// signature above their name.
class RequisitionFormPdf {
  RequisitionFormPdf({FormAssetLoader? loadAsset})
    : _loadAsset = loadAsset ?? _fromBundle;

  static const String coatOfArmsAsset = 'assets/images/rwanda_coat_of_arms.png';
  static const String regularFontAsset = 'fonts/truetype/Carlito-Regular.ttf';
  static const String boldFontAsset = 'fonts/truetype/Carlito-Bold.ttf';
  static const String letterheadFontAsset =
      'fonts/truetype/LiberationSerif-Bold.ttf';

  pw.Font _letterheadFont = pw.Font.timesBold();

  Future<pw.Font?> _font(String asset) async {
    try {
      final bytes = await _loadAsset(asset);
      return bytes == null ? null : pw.Font.ttf(ByteData.sublistView(bytes));
    } on Object catch (error) {
      AppLogger.warning('Form font $asset unavailable: $error');
      return null;
    }
  }

  /// Ruled rows on the paper form; longer requests simply add rows.
  static const int paperRows = 16;

  final FormAssetLoader _loadAsset;

  static final PdfColor _ink = PdfColors.black;

  Future<Uint8List> build(RequisitionForm form) async {
    final coat = await _image(() => _loadAsset(coatOfArmsAsset));
    final logo = await _image(() => _file(form.school.logoPath));
    // Carlito has Calibri's letter widths, so text sits on the page as on the
    // school's paper form; Liberation Serif Bold stands in for the Times Bold
    // letterhead. Both cover accented and Kinyarwanda names.
    final regular = await _font(regularFontAsset) ?? pw.Font.helvetica();
    final bold = await _font(boldFontAsset) ?? pw.Font.helveticaBold();
    _letterheadFont = await _font(letterheadFontAsset) ?? pw.Font.timesBold();
    final theme = pw.ThemeData.withFont(base: regular, bold: bold);

    final pdf = pw.Document(
      title: 'Consumables requisition ${form.voucherNo}',
      author: form.school.name,
      creator: 'Kontaa ${AppConstants.appVersion}',
      theme: theme,
    );

    pdf.addPage(
      pw.MultiPage(
        pageTheme: const pw.PageTheme(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.fromLTRB(42, 34, 42, 34),
        ),
        build: (context) => [
          _letterhead(form, coat, logo),
          pw.SizedBox(height: 16),
          _heading(form),
          pw.SizedBox(height: 4),
          _table(form),
          pw.SizedBox(height: 14),
          _signatures(form),
        ],
      ),
    );
    return pdf.save();
  }

  // ---------------------------------------------------------------------------
  // Letterhead
  // ---------------------------------------------------------------------------

  pw.Widget _letterhead(
    RequisitionForm form,
    pw.ImageProvider? coat,
    pw.ImageProvider? logo,
  ) {
    final school = form.school;
    final head = pw.TextStyle(
      font: _letterheadFont,
      fontSize: 8.8,
      color: _ink,
      lineSpacing: 0.6,
    );
    final lines = <String>[
      'REPUBLIC OF RWANDA',
      ?RwandaProvinces.letterheadLine(school.district),
      if (school.district.isNotEmpty)
        '${school.district.toUpperCase()} DISTRICT',
      if (school.sector.isNotEmpty) '${school.sector.toUpperCase()} SECTOR',
      if (school.name.isNotEmpty) school.name.toUpperCase(),
      if (school.phone.isNotEmpty) 'Tel: ${school.phone}',
      if (school.email.isNotEmpty) 'E-mail: ${school.email}',
    ];

    return pw.Column(
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.SizedBox(
              width: 76,
              height: 80,
              child: coat == null
                  ? pw.SizedBox()
                  : pw.Image(coat, fit: pw.BoxFit.contain),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  for (final line in lines) pw.Text(line, style: head),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.SizedBox(
              width: 92,
              height: 86,
              child: logo == null
                  ? pw.SizedBox()
                  : pw.Image(logo, fit: pw.BoxFit.contain),
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        // The paper's heavy rule with a hairline under it.
        pw.Container(height: 2.6, color: _ink),
        pw.SizedBox(height: 1.4),
        pw.Container(height: 0.6, color: _ink),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Heading
  // ---------------------------------------------------------------------------

  pw.Widget _heading(RequisitionForm form) {
    const body = pw.TextStyle(fontSize: 10.5);
    final value = pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold);

    pw.Widget field(String label, String text, {double width = 230}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 3),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(label, style: body),
              pw.SizedBox(width: 4),
              pw.Container(
                width: width,
                padding: const pw.EdgeInsets.only(left: 4, bottom: 1),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(
                      width: 0.6,
                      style: pw.BorderStyle.dotted,
                    ),
                  ),
                ),
                child: pw.Text(text, style: value),
              ),
            ],
          ),
        );

    return pw.Padding(
      padding: const pw.EdgeInsets.only(left: 48),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'Consumables requisition form used for the main store',
            style: body,
          ),
          pw.SizedBox(height: 3),
          field('Requisitioning', form.requester.name),
          field('Trade', form.trade, width: 150),
          field(
            'Date:',
            DateFormat('dd/MM/yyyy').format(form.date),
            width: 110,
          ),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('Consumables Requisition Voucher NO', style: body),
              pw.Container(
                width: 120,
                padding: const pw.EdgeInsets.only(left: 4, bottom: 1),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(
                      width: 0.6,
                      style: pw.BorderStyle.dotted,
                    ),
                  ),
                ),
                child: pw.Text(form.voucherNo, style: value),
              ),
              pw.Text('/${form.date.year}', style: value),
              pw.Text(' (Year)', style: body),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Table
  // ---------------------------------------------------------------------------

  pw.Widget _table(RequisitionForm form) {
    final border = pw.TableBorder.all(color: _ink, width: 0.8);
    const head = pw.TextStyle(fontSize: 10);
    const cell = pw.TextStyle(fontSize: 10.5);
    final rows = form.lines.length < paperRows ? paperRows : form.lines.length;

    pw.Widget box(
      String text, {
      pw.TextStyle style = cell,
      pw.Alignment alignment = pw.Alignment.centerLeft,
    }) => pw.Container(
      constraints: const pw.BoxConstraints(minHeight: 19),
      alignment: alignment,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: pw.Text(text, style: style),
    );

    return pw.Table(
      border: border,
      columnWidths: const {
        0: pw.FixedColumnWidth(26),
        1: pw.FlexColumnWidth(2.45),
        2: pw.FlexColumnWidth(1.45),
        3: pw.FlexColumnWidth(1.25),
        4: pw.FlexColumnWidth(1.1),
      },
      children: [
        pw.TableRow(
          repeat: true,
          children: [
            box('Nº', style: head),
            box('Item', style: head),
            box('Quantity  Requisitioned', style: head),
            box('Quantity Received', style: head),
            box('Observation', style: head),
          ],
        ),
        for (var i = 0; i < rows; i++)
          if (i < form.lines.length)
            pw.TableRow(
              children: [
                box('${i + 1}', alignment: pw.Alignment.center),
                box(form.lines[i].item),
                box(
                  form.lines[i].quantityRequisitioned,
                  alignment: pw.Alignment.center,
                ),
                box(
                  form.lines[i].quantityReceived ?? '',
                  alignment: pw.Alignment.center,
                ),
                box(
                  form.lines[i].observation,
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ],
            )
          else
            pw.TableRow(children: [for (var c = 0; c < 5; c++) box('')]),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Signatures
  // ---------------------------------------------------------------------------

  /// Laid out like the paper: three boxes across the top (requester and the
  /// first two signers), then the next signers under the first and last
  /// columns, and a sixth, if any, in the middle.
  pw.Widget _signatures(RequisitionForm form) {
    final all = [form.requester, ...form.signers];
    const order = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 2), (1, 1)];
    final grid = List.generate(
      2,
      (_) => List<RequisitionFormSigner?>.filled(3, null),
    );
    for (var i = 0; i < all.length && i < order.length; i++) {
      final (row, col) = order[i];
      grid[row][col] = all[i];
    }
    final extra = all.length > order.length
        ? all.sublist(order.length)
        : const [];

    pw.Widget rowOf(List<RequisitionFormSigner?> cells) => pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (final cell in cells)
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(right: 10),
              child: cell == null ? pw.SizedBox() : _signer(cell),
            ),
          ),
      ],
    );

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        rowOf(grid[0]),
        if (grid[1].any((c) => c != null)) ...[
          pw.SizedBox(height: 12),
          rowOf(grid[1]),
        ],
        for (var i = 0; i < extra.length; i += 3) ...[
          pw.SizedBox(height: 12),
          rowOf([
            for (var c = 0; c < 3; c++)
              i + c < extra.length ? extra[i + c] : null,
          ]),
        ],
      ],
    );
  }

  pw.Widget _signer(RequisitionFormSigner signer) {
    const label = pw.TextStyle(fontSize: 10.5);
    final name = pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold);
    final signature = signer.signature == null
        ? null
        : _safeImage(signer.signature!);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('${signer.label}:', style: label),
        if (signer.title.isNotEmpty) pw.Text(signer.title, style: label),
        pw.SizedBox(height: 3),
        if (signer.name.isNotEmpty)
          pw.Text(signer.name.toUpperCase(), style: name),
        pw.Container(
          height: 46,
          width: 140,
          alignment: pw.Alignment.centerLeft,
          child: signer.rejected
              ? pw.Text(
                  'Rejected',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.red800,
                  ),
                )
              : signature == null
              ? (signer.note.isEmpty
                    ? pw.SizedBox()
                    : pw.Text(
                        signer.note,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey800,
                        ),
                      ))
              : pw.Image(signature, fit: pw.BoxFit.contain),
        ),
        if (signer.signedAt != null)
          pw.Text(
            DateFormat('dd/MM/yyyy').format(signer.signedAt!.toLocal()),
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Images
  // ---------------------------------------------------------------------------

  static Future<Uint8List?> _fromBundle(String asset) async {
    final data = await rootBundle.load(asset);
    return data.buffer.asUint8List();
  }

  static Future<Uint8List?> _file(String? path) async {
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// A picture that cannot be read leaves its space empty: the form still
  /// prints.
  static Future<pw.ImageProvider?> _image(
    Future<Uint8List?> Function() read,
  ) async {
    try {
      final bytes = await read();
      return bytes == null ? null : pw.MemoryImage(bytes);
    } on Object catch (error) {
      AppLogger.warning('Requisition form image unavailable: $error');
      return null;
    }
  }

  static pw.ImageProvider? _safeImage(Uint8List bytes) {
    try {
      return pw.MemoryImage(bytes);
    } on Object catch (error) {
      AppLogger.warning('Signature image unreadable: $error');
      return null;
    }
  }
}
