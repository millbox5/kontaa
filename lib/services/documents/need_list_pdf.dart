import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/school.dart';
import 'need_list_document.dart';

/// Loads one of the bundled document fonts.
typedef DocumentFontLoader = Future<pw.Font> Function(String asset);

/// Renders a [NeedListDocument] as a PDF, in the app's own type and colours.
///
/// The fonts are the Gilroy files rebuilt as TrueType
/// (`tool/convert_fonts_to_truetype.py`): the `pdf` package reads outlines from
/// the `glyf` table and the shipped `.otf` files are CFF, which would print with
/// no glyph metrics at all.
///
/// The layout follows the app's theme rules — square corners, hairline rules
/// instead of shadows, and every colour taken from [AppColors].
class NeedListPdfBuilder {
  NeedListPdfBuilder({DocumentFontLoader? loadFont})
    : _loadFont = loadFont ?? _fromAssetBundle;

  static const String _regularAsset = 'fonts/truetype/Gilroy-Light.ttf';
  static const String _boldAsset = 'fonts/truetype/Gilroy-ExtraBold.ttf';

  final DocumentFontLoader _loadFont;
  pw.ThemeData? _theme;

  /// Builds the document and returns the finished PDF bytes.
  Future<Uint8List> build(NeedListDocument document) async {
    // The header builder is synchronous, so anything that needs awaiting —
    // the fonts and reading the school logo from disk — is resolved here.
    final theme = await _themeData();
    final masthead = await _masthead(document);

    final pdf = pw.Document(
      title: 'List of needed items ${document.documentNo}',
      author: document.school.name,
      creator: 'Kontaa ${AppConstants.appVersion}',
      subject: document.purpose.isEmpty
          ? 'Requisition for items needed by '
                '${document.department.isEmpty ? document.school.name : document.department}'
          : document.purpose,
      theme: theme,
    );

    pdf.addPage(
      pw.MultiPage(
        pageTheme: const pw.PageTheme(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.fromLTRB(34, 28, 34, 26),
        ),
        header: (context) =>
            context.pageNumber == 1 ? masthead : _continuedHeading(document),
        footer: (context) => _footer(document, context),
        build: (context) => [
          _metaBlock(document),
          pw.SizedBox(height: 14),
          _linesTable(document),
          if (document.shortLines > 0) ...[pw.SizedBox(height: 8), _legend()],
          pw.SizedBox(height: 10),
          _totals(document),
          pw.SizedBox(height: 26),
          _signatureBlock(document),
        ],
      ),
    );

    return pdf.save();
  }

  Future<pw.ThemeData> _themeData() async {
    final cached = _theme;
    if (cached != null) return cached;
    final regular = await _loadFont(_regularAsset);
    final bold = await _loadFont(_boldAsset);
    return _theme = pw.ThemeData.withFont(base: regular, bold: bold);
  }

  static Future<pw.Font> _fromAssetBundle(String asset) async =>
      pw.Font.ttf(await rootBundle.load(asset));

  // ---------------------------------------------------------------------------
  // Masthead
  // ---------------------------------------------------------------------------

  Future<pw.Widget> _masthead(NeedListDocument document) async {
    final school = document.school;
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (await _logo(school.logoPath) case final image?)
              pw.Padding(
                padding: const pw.EdgeInsets.only(right: 14),
                child: pw.SizedBox(
                  width: 62,
                  height: 62,
                  child: pw.Image(image, fit: pw.BoxFit.contain),
                ),
              ),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    school.name.isEmpty ? 'School' : school.name,
                    style: _style(size: 18, weight: pw.FontWeight.bold),
                  ),
                  if (school.motto.isNotEmpty) ...[
                    pw.SizedBox(height: 2),
                    pw.Text(
                      school.motto,
                      style: _style(size: 9, color: _inkSecondary),
                    ),
                  ],
                  pw.SizedBox(height: 4),
                  pw.Text(
                    [
                      if (school.code.isNotEmpty) 'Code: ${school.code}',
                      if (school.type.label.isNotEmpty) school.type.label,
                      if (school.academicYear.isNotEmpty)
                        'Academic year ${school.academicYear}',
                    ].join('  ·  '),
                    style: _style(
                      size: 8.5,
                      color: AppColors.textSecondary.toPdf(),
                    ),
                  ),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                for (final line in _contactLines(school))
                  pw.Text(line, style: _style(size: 8.5, color: _inkSecondary)),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Container(height: 2, color: AppColors.primary.toPdf()),
        pw.SizedBox(height: 12),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text(
              'LIST OF NEEDED ITEMS',
              style: _style(
                size: 13,
                weight: pw.FontWeight.bold,
                color: AppColors.primary.toPdf(),
                letterSpacing: 1.2,
              ),
            ),
            pw.Text(
              'No. ${document.documentNo}',
              style: _style(size: 10, weight: pw.FontWeight.bold),
            ),
          ],
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          'Prepared on ${DateFormat('dd MMMM yyyy').format(document.preparedAt)}'
          '${document.storeName.isEmpty ? '' : '  ·  Store: ${document.storeName}'}',
          style: _style(size: 8.5, color: _inkSecondary),
        ),
        pw.SizedBox(height: 14),
      ],
    );
  }

  pw.Widget _continuedHeading(NeedListDocument document) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            document.school.name,
            style: _style(size: 10, weight: pw.FontWeight.bold),
          ),
          pw.Text(
            'Need list ${document.documentNo} — continued',
            style: _style(size: 9, color: _inkSecondary),
          ),
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Container(height: 1, color: AppColors.border.toPdf()),
      pw.SizedBox(height: 10),
    ],
  );

  List<String> _contactLines(School school) {
    final location = school.fullLocation;
    return [
      if (location.isNotEmpty) location,
      if (school.phone.isNotEmpty) 'Tel: ${school.phone}',
      if (school.email.isNotEmpty) school.email,
      if (school.headTeacherName.isNotEmpty)
        'Head teacher: ${school.headTeacherName}',
    ];
  }

  Future<pw.MemoryImage?> _logo(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return pw.MemoryImage(Uint8List.fromList(await file.readAsBytes()));
    } on Object catch (error) {
      // A logo that moved or was never copied is a layout detail, not a
      // reason the school cannot print its list.
      AppLogger.warning('Need list logo unavailable at $path: $error');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Body
  // ---------------------------------------------------------------------------

  pw.Widget _metaBlock(NeedListDocument document) {
    final entries = <(String, String)>[
      if (document.department.isNotEmpty) ('Department', document.department),
      if (document.preparedBy.isNotEmpty) ('Prepared by', document.preparedBy),
      if (document.storeName.isNotEmpty) ('Store', document.storeName),
      ('Items requested', '${document.totalLines}'),
      if (document.purpose.isNotEmpty) ('Reason', document.purpose),
    ];

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (final (label, value) in entries)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(
                  width: 96,
                  child: pw.Text(
                    label.toUpperCase(),
                    style: _style(
                      size: 7.5,
                      weight: pw.FontWeight.bold,
                      color: _inkSecondary,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                pw.Expanded(child: pw.Text(value, style: _style(size: 9.5))),
              ],
            ),
          ),
      ],
    );
  }

  pw.Widget _linesTable(NeedListDocument document) {
    final hair = pw.BorderSide(color: AppColors.border.toPdf(), width: 0.4);
    return pw.Table(
      border: pw.TableBorder(
        top: pw.BorderSide(color: AppColors.textPrimary.toPdf(), width: 0.9),
        bottom: pw.BorderSide(color: AppColors.textPrimary.toPdf(), width: 0.9),
        horizontalInside: hair,
        verticalInside: pw.BorderSide.none,
      ),
      defaultColumnWidth: const pw.FlexColumnWidth(),
      columnWidths: const {
        0: pw.FixedColumnWidth(20),
        1: pw.FixedColumnWidth(74),
        4: pw.FixedColumnWidth(38),
        5: pw.FixedColumnWidth(48),
        6: pw.FixedColumnWidth(52),
      },
      children: [
        pw.TableRow(
          repeat: true,
          decoration: pw.BoxDecoration(color: AppColors.surfaceAlt.toPdf()),
          children: [
            _heading('#', align: pw.TextAlign.left),
            _heading('Code'),
            _heading('Item'),
            _heading('Category'),
            _heading('Unit'),
            _heading('On hand', align: pw.TextAlign.right),
            _heading('Needed', align: pw.TextAlign.right),
          ],
        ),
        for (var index = 0; index < document.lines.length; index++)
          _lineRow(document.lines[index], index + 1, even: index.isOdd),
      ],
    );
  }

  pw.TableRow _lineRow(NeedListLine line, int number, {required bool even}) {
    final body = _style(size: 9);
    final muted = _style(size: 9, color: _inkSecondary);
    final short = _style(
      size: 9.5,
      weight: pw.FontWeight.bold,
      color: AppColors.warning.toPdf(),
    );
    final needed = _style(size: 9.5, weight: pw.FontWeight.bold);

    return pw.TableRow(
      decoration: even
          ? pw.BoxDecoration(color: PdfColor(0, 0, 0, 0.035))
          : null,
      verticalAlignment: pw.TableCellVerticalAlignment.middle,
      children: [
        _cell('$number', style: muted),
        _cell(line.itemCode, style: muted),
        _cell(
          line.note.isEmpty
              ? line.itemName
              : '${line.itemName}  —  ${line.note}',
          style: body,
        ),
        _cell(line.category, style: muted),
        _cell(line.unit, style: muted, align: pw.TextAlign.center),
        _cell(
          _quantityText(line),
          style: line.isShort ? short : muted,
          align: pw.TextAlign.right,
        ),
        _cell(
          '${line.quantityRequested}',
          style: needed,
          align: pw.TextAlign.right,
        ),
      ],
    );
  }

  /// On-hand figure, with the reorder level alongside when the item is short —
  /// that pairing is what a storekeeper reads to judge the size of the gap.
  String _quantityText(NeedListLine line) => line.isShort
      ? '${_number(line.onHand)} / ${_number(line.reorderLevel)}'
      : _number(line.onHand);

  String _number(num value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);

  pw.Widget _heading(String text, {pw.TextAlign align = pw.TextAlign.left}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.fromLTRB(4, 5, 4, 5),
        child: pw.Align(
          alignment: switch (align) {
            pw.TextAlign.right => pw.Alignment.centerRight,
            pw.TextAlign.center => pw.Alignment.center,
            _ => pw.Alignment.centerLeft,
          },
          child: pw.Text(
            text.toUpperCase(),
            style: _style(
              size: 7.5,
              weight: pw.FontWeight.bold,
              color: AppColors.primaryDark.toPdf(),
              letterSpacing: 0.5,
            ),
          ),
        ),
      );

  pw.Widget _cell(
    String text, {
    required pw.TextStyle style,
    pw.TextAlign align = pw.TextAlign.left,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.fromLTRB(4, 4, 4, 4),
    child: pw.Align(
      alignment: switch (align) {
        pw.TextAlign.right => pw.Alignment.centerRight,
        pw.TextAlign.center => pw.Alignment.center,
        _ => pw.Alignment.centerLeft,
      },
      child: pw.Text(text, style: style),
    ),
  );

  pw.Widget _legend() => pw.Text(
    'Figures shown as on hand / reorder level are at or below the level that '
    'triggers a reorder.',
    style: _style(size: 8, color: AppColors.warning.toPdf()),
  );

  pw.Widget _totals(NeedListDocument document) => pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 7),
    decoration: pw.BoxDecoration(
      color: AppColors.surfaceAlt.toPdf(),
      border: pw.Border(
        left: pw.BorderSide(color: AppColors.primary.toPdf(), width: 2),
      ),
    ),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          '${document.totalLines} item'
          '${document.totalLines == 1 ? '' : 's'} · ${document.shortLines} below '
          'reorder level',
          style: _style(size: 9, color: _inkSecondary),
        ),
        pw.Text(
          'Total quantity requested: ${document.totalQuantity}',
          style: _style(size: 10, weight: pw.FontWeight.bold),
        ),
      ],
    ),
  );

  // ---------------------------------------------------------------------------
  // Signatures
  // ---------------------------------------------------------------------------

  pw.Widget _signatureBlock(NeedListDocument document) {
    final columns = <(String, String)>[
      ('Prepared by', document.preparedBy),
      ('Checked by', document.checkedBy),
      (
        'Approved by',
        document.approvedBy.isNotEmpty
            ? document.approvedBy
            : document.school.headTeacherName,
      ),
    ];

    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (final (role, name) in columns)
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(right: 18),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    role.toUpperCase(),
                    style: _style(
                      size: 7.5,
                      weight: pw.FontWeight.bold,
                      color: _inkSecondary,
                      letterSpacing: 0.6,
                    ),
                  ),
                  pw.SizedBox(height: 30),
                  pw.Container(
                    height: 0.8,
                    color: AppColors.textPrimary.toPdf(),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    name.isEmpty ? 'Name: …' : 'Name: $name',
                    style: _style(size: 8.5),
                    maxLines: 2,
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Signature and date:',
                    style: _style(size: 8, color: _inkSecondary),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Footer
  // ---------------------------------------------------------------------------

  pw.Widget _footer(
    NeedListDocument document,
    pw.Context context,
  ) => pw.Container(
    margin: const pw.EdgeInsets.only(top: 14),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(
          child: pw.Text(
            'Generated by Kontaa ${AppConstants.appVersion}'
            '${document.machineLabel.isEmpty ? '' : '  ·  ${document.machineLabel}'}',
            style: _style(size: 7, color: AppColors.textDisabled.toPdf()),
          ),
        ),
        pw.Text(
          'Page ${context.pageNumber} of ${context.pagesCount}',
          style: _style(size: 7.5, color: _inkSecondary),
        ),
      ],
    ),
  );

  // ---------------------------------------------------------------------------
  // Style helpers
  // ---------------------------------------------------------------------------

  static final PdfColor _inkSecondary = AppColors.textSecondary.toPdf();

  pw.TextStyle _style({
    double size = 10,
    pw.FontWeight? weight,
    PdfColor? color,
    double letterSpacing = 0,
    double height = 1.35,
  }) => pw.TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: letterSpacing,
    height: height,
  );
}

extension on Color {
  /// The `pdf` package takes 0xAARRGGBB integers, which is exactly what
  /// [Color.toARGB32] produces — so [AppColors] stays the only place a colour
  /// is written down.
  PdfColor toPdf() => PdfColor.fromInt(toARGB32());
}
