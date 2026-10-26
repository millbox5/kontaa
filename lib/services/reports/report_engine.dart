import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/constants.dart';
import '../../data/local/app_data.dart';
import '../../data/local/dao/inventory_dao.dart';
import '../../domain/enums.dart';
import 'report_period.dart';

/// How a column's values are shown and totalled.
enum ColumnKind { text, number, money, date }

class ReportColumn {
  const ReportColumn(this.label, [this.kind = ColumnKind.text]);
  final String label;
  final ColumnKind kind;

  bool get isNumeric => kind == ColumnKind.number || kind == ColumnKind.money;
}

/// The reports the engine can produce.
enum ReportType {
  inventoryValue(
    'Inventory valuation',
    'Every item with its quantity and value at the end of the period, '
        'grouped by category.',
    usesPeriod: true,
  ),
  stockSummary(
    'Stock summary (opening → closing)',
    'Per item: stock at the start, received, issued, adjusted and stock at '
        'the end of the period.',
    usesPeriod: true,
  ),
  movements(
    'Stock movements (in / out)',
    'Every receipt, issue, return, disposal and adjustment, with who recorded '
        'it, the supplier and the requisition.',
    usesPeriod: true,
  ),
  requisitions(
    'Requisition history',
    'Who asked, who approved and when, who issued it and when, and anything '
        'issued before approval.',
    usesPeriod: true,
  ),
  lowStock(
    'Low stock alerts',
    'Items at or below their reorder level right now, with the shortfall and '
        'a suggested order.',
    usesPeriod: false,
  );

  const ReportType(this.title, this.description, {required this.usesPeriod});
  final String title;
  final String description;

  /// Low stock is always "now"; the others follow the chosen period.
  final bool usesPeriod;

  String get slug => switch (this) {
    inventoryValue => 'inventory-valuation',
    stockSummary => 'stock-summary',
    movements => 'stock-movements',
    requisitions => 'requisition-history',
    lowStock => 'low-stock',
  };
}

/// Headline numbers for a report, shown above the preview and in exports.
class ReportSummary {
  const ReportSummary({required this.rows, required this.figures});
  final int rows;
  final Map<String, String> figures;
}

/// Builds reports from the local database, with no row limit.
///
/// Rows are read in pages, so a school with years of history exports without
/// loading everything at once.
class ReportEngine {
  ReportEngine(this.data);

  final AppData data;

  static const int pageSize = 1000;
  static final _money = NumberFormat('#,##0', 'en_US');
  static final _qty = NumberFormat('#,##0.##', 'en_US');
  static final _stamp = DateFormat('yyyy-MM-dd HH:mm');

  List<ReportColumn> columns(ReportType type) => switch (type) {
    ReportType.inventoryValue => const [
      ReportColumn('Code'),
      ReportColumn('Item'),
      ReportColumn('Category'),
      ReportColumn('Department'),
      ReportColumn('Unit'),
      ReportColumn('On hand', ColumnKind.number),
      ReportColumn('Avg cost', ColumnKind.money),
      ReportColumn('Value', ColumnKind.money),
      ReportColumn('Reorder at', ColumnKind.number),
      ReportColumn('Status'),
    ],
    ReportType.stockSummary => const [
      ReportColumn('Code'),
      ReportColumn('Item'),
      ReportColumn('Unit'),
      ReportColumn('Opening', ColumnKind.number),
      ReportColumn('Received', ColumnKind.number),
      ReportColumn('Issued', ColumnKind.number),
      ReportColumn('Adjusted', ColumnKind.number),
      ReportColumn('Closing', ColumnKind.number),
      ReportColumn('Closing value', ColumnKind.money),
    ],
    ReportType.movements => const [
      ReportColumn('Date', ColumnKind.date),
      ReportColumn('Reference'),
      ReportColumn('Type'),
      ReportColumn('Item code'),
      ReportColumn('Item'),
      ReportColumn('Department'),
      ReportColumn('In', ColumnKind.number),
      ReportColumn('Out', ColumnKind.number),
      ReportColumn('Unit cost', ColumnKind.money),
      ReportColumn('Value', ColumnKind.money),
      ReportColumn('Supplier'),
      ReportColumn('Requisition'),
      ReportColumn('Recorded by'),
      ReportColumn('Note'),
    ],
    ReportType.requisitions => const [
      ReportColumn('Number'),
      ReportColumn('Requested', ColumnKind.date),
      ReportColumn('Requested by'),
      ReportColumn('Department'),
      ReportColumn('Purpose'),
      ReportColumn('Items (asked / approved / issued)'),
      ReportColumn('Status'),
      ReportColumn('Approvals'),
      ReportColumn('Ready to issue', ColumnKind.date),
      ReportColumn('Issued by'),
      ReportColumn('Issued', ColumnKind.date),
      ReportColumn('Notes'),
    ],
    ReportType.lowStock => const [
      ReportColumn('Code'),
      ReportColumn('Item'),
      ReportColumn('Category'),
      ReportColumn('Department'),
      ReportColumn('Unit'),
      ReportColumn('On hand', ColumnKind.number),
      ReportColumn('Reorder at', ColumnKind.number),
      ReportColumn('Shortfall', ColumnKind.number),
      ReportColumn('Suggested order', ColumnKind.number),
      ReportColumn('Supplier'),
      ReportColumn('Last movement', ColumnKind.date),
    ],
  };

  /// Every row of a report, a page at a time.
  Stream<List<List<Object?>>> pages(
    ReportType type,
    ReportPeriod period,
  ) async* {
    var offset = 0;
    while (true) {
      final page = await _page(type, period, offset);
      if (page.isEmpty) break;
      yield page;
      if (page.length < pageSize) break;
      offset += page.length;
    }
  }

  /// The first [limit] rows, for the on-screen preview.
  Future<List<List<Object?>>> preview(
    ReportType type,
    ReportPeriod period, {
    int limit = 50,
  }) async {
    final page = await _page(type, period, 0);
    return page.length > limit ? page.sublist(0, limit) : page;
  }

  /// Headline totals, worked out over every row.
  Future<ReportSummary> summarize(ReportType type, ReportPeriod period) async {
    var rows = 0;
    final cols = columns(type);
    final sums = List<double>.filled(cols.length, 0);
    final statuses = <String, int>{};
    await for (final page in pages(type, period)) {
      for (final row in page) {
        rows++;
        for (var i = 0; i < cols.length; i++) {
          final v = row[i];
          if (cols[i].isNumeric && v is num) sums[i] += v;
        }
        if (type == ReportType.requisitions) {
          final s = row[6].toString();
          statuses[s] = (statuses[s] ?? 0) + 1;
        }
      }
    }
    double sum(String label) => sums[cols.indexWhere((c) => c.label == label)];

    final figures = switch (type) {
      ReportType.inventoryValue => {
        'Items': _money.format(rows),
        'Total value': '${_money.format(sum('Value'))} RWF',
        'Out of stock':
            '${await _count(type, period, (r) => (r[5] as num) <= 0)}',
      },
      ReportType.stockSummary => {
        'Items': _money.format(rows),
        'Received': _qty.format(sum('Received')),
        'Issued': _qty.format(sum('Issued')),
        'Closing value': '${_money.format(sum('Closing value'))} RWF',
      },
      ReportType.movements => {
        'Movements': _money.format(rows),
        'Units in': _qty.format(sum('In')),
        'Units out': _qty.format(sum('Out')),
        'Value moved': '${_money.format(sum('Value'))} RWF',
      },
      ReportType.requisitions => {
        'Requests': _money.format(rows),
        for (final e in statuses.entries) e.key: '${e.value}',
      },
      ReportType.lowStock => {
        'Items to reorder': _money.format(rows),
        'Units short': _qty.format(sum('Shortfall')),
      },
    };
    return ReportSummary(rows: rows, figures: figures);
  }

  Future<int> _count(
    ReportType type,
    ReportPeriod period,
    bool Function(List<Object?> row) test,
  ) async {
    var n = 0;
    await for (final page in pages(type, period)) {
      n += page.where(test).length;
    }
    return n;
  }

  // ------------------------------------------------------------------ export

  /// Writes the whole report as CSV and returns the file path.
  ///
  /// The file starts with a byte-order mark so Excel reads accents and RWF
  /// amounts correctly, then a short header naming the report and period.
  Future<String> exportCsv(
    ReportType type,
    ReportPeriod period, {
    required Directory directory,
    required String schoolName,
    void Function(int rows)? onProgress,
  }) async {
    final file = File(p.join(directory.path, _fileName(type, 'csv')));
    final sink = file.openWrite();
    final converter = Csv();
    try {
      sink.write('﻿');
      sink.write(
        converter.encode([
          [type.title],
          [schoolName],
          ['Period', type.usesPeriod ? period.label : 'Now'],
          [
            'Generated',
            _stamp.format(DateTime.now()),
            'Kontaa ${AppConstants.appVersion}',
          ],
          <Object?>[],
          [for (final c in columns(type)) c.label],
        ]),
      );
      sink.write('\r\n');
      var written = 0;
      await for (final page in pages(type, period)) {
        sink.write(
          converter.encode([
            for (final row in page) [for (final v in row) _csvValue(v)],
          ]),
        );
        sink.write('\r\n');
        written += page.length;
        onProgress?.call(written);
      }
    } finally {
      await sink.close();
    }
    return file.path;
  }

  /// Renders the whole report as a PDF and returns the file path.
  ///
  /// Layout runs in a background isolate, so thousands of rows never freeze
  /// the screen.
  Future<String> exportPdf(
    ReportType type,
    ReportPeriod period, {
    required Directory directory,
    required String schoolName,
    void Function(int rows)? onProgress,
  }) async {
    final rows = <List<String>>[];
    await for (final page in pages(type, period)) {
      for (final row in page) {
        rows.add([
          for (var i = 0; i < row.length; i++)
            _display(row[i], columns(type)[i]),
        ]);
      }
      onProgress?.call(rows.length);
    }
    final summary = await summarize(type, period);
    final regular = await rootBundle.load('fonts/truetype/Gilroy-Light.ttf');
    final bold = await rootBundle.load('fonts/truetype/Gilroy-ExtraBold.ttf');

    final job = PdfJob(
      title: type.title,
      school: schoolName,
      period: type.usesPeriod ? period.label : 'Now',
      generated: _stamp.format(DateTime.now()),
      version: AppConstants.appVersion,
      headers: [for (final c in columns(type)) c.label],
      numeric: [for (final c in columns(type)) c.isNumeric],
      rows: rows,
      figures: summary.figures,
      regular: regular.buffer.asUint8List(),
      bold: bold.buffer.asUint8List(),
    );
    final bytes = await compute(buildReportPdf, job);
    final file = File(p.join(directory.path, _fileName(type, 'pdf')));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  String _fileName(ReportType type, String ext) =>
      'kontaa-${type.slug}-${DateFormat('yyyyMMdd-HHmmss').format(DateTime.now())}.$ext';

  Object? _csvValue(Object? v) => switch (v) {
    null => '',
    DateTime d => _stamp.format(d.toLocal()),
    double d when d == d.roundToDouble() => d.toInt(),
    _ => v,
  };

  String _display(Object? v, ReportColumn column) => switch (v) {
    null => '',
    DateTime d => _stamp.format(d.toLocal()),
    num n when column.kind == ColumnKind.money => _money.format(n),
    num n => _qty.format(n),
    _ => v.toString(),
  };

  // --------------------------------------------------------------- queries

  Future<List<List<Object?>>> _page(
    ReportType type,
    ReportPeriod period,
    int offset,
  ) async {
    const effect = ItemDao.stockEffectSql;
    final dao = data.items;
    DateTime? date(Object? v) =>
        v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;
    double n(Object? v) => (v as num?)?.toDouble() ?? 0;

    switch (type) {
      case ReportType.inventoryValue:
        final rows = await dao.raw(
          '''
          SELECT i.code, i.name, IFNULL(c.name, '') AS category,
            IFNULL(d.name, '') AS department, i.unit, i.reorder_level,
            IFNULL(SUM(m.quantity * $effect), 0) AS qty,
            IFNULL(SUM(m.quantity * $effect * m.unit_cost), 0) AS value
          FROM items i
          LEFT JOIN categories c ON c.id = i.category_id
          LEFT JOIN departments d ON d.id = i.department_id
          LEFT JOIN stock_movements m ON m.item_id = i.id
            AND m.deleted_at IS NULL AND m.occurred_at <= ?
          WHERE i.deleted_at IS NULL
          GROUP BY i.id
          ORDER BY category, i.name, i.id
          LIMIT ? OFFSET ?
          ''',
          [period.toIso, pageSize, offset],
        );
        return [
          for (final r in rows)
            () {
              final qty = n(r['qty']);
              final value = n(r['value']);
              final reorder = n(r['reorder_level']);
              return <Object?>[
                r['code'],
                r['name'],
                r['category'],
                r['department'],
                ItemUnit.fromStorage(r['unit'].toString()).label,
                qty,
                qty > 0 ? value / qty : 0.0,
                value,
                reorder,
                qty <= 0
                    ? 'Out of stock'
                    : (reorder > 0 && qty <= reorder ? 'Low' : 'OK'),
              ];
            }(),
        ];

      case ReportType.stockSummary:
        final rows = await dao.raw(
          '''
          SELECT i.code, i.name, i.unit,
            IFNULL(SUM(CASE WHEN m.occurred_at < ? THEN m.quantity * $effect END), 0) AS opening,
            IFNULL(SUM(CASE WHEN m.occurred_at >= ? AND m.occurred_at <= ?
              AND m.type IN ('receipt', 'return_in') THEN m.quantity END), 0) AS received,
            IFNULL(SUM(CASE WHEN m.occurred_at >= ? AND m.occurred_at <= ?
              AND m.type IN ('issue', 'transfer', 'disposal') THEN m.quantity END), 0) AS issued,
            IFNULL(SUM(CASE WHEN m.occurred_at >= ? AND m.occurred_at <= ?
              AND m.type = 'adjustment' THEN m.quantity END), 0) AS adjusted,
            IFNULL(SUM(CASE WHEN m.occurred_at <= ? THEN m.quantity * $effect END), 0) AS closing,
            IFNULL(SUM(CASE WHEN m.occurred_at <= ? THEN m.quantity * $effect * m.unit_cost END), 0) AS closing_value
          FROM items i
          LEFT JOIN stock_movements m ON m.item_id = i.id AND m.deleted_at IS NULL
          WHERE i.deleted_at IS NULL
          GROUP BY i.id
          ORDER BY i.name, i.id
          LIMIT ? OFFSET ?
          ''',
          [
            period.fromIso,
            period.fromIso,
            period.toIso,
            period.fromIso,
            period.toIso,
            period.fromIso,
            period.toIso,
            period.toIso,
            period.toIso,
            pageSize,
            offset,
          ],
        );
        return [
          for (final r in rows)
            [
              r['code'],
              r['name'],
              ItemUnit.fromStorage(r['unit'].toString()).label,
              n(r['opening']),
              n(r['received']),
              n(r['issued']),
              n(r['adjusted']),
              n(r['closing']),
              n(r['closing_value']),
            ],
        ];

      case ReportType.movements:
        final rows = await dao.raw(
          '''
          SELECT m.occurred_at, m.reference, m.type, m.quantity, m.unit_cost,
            m.note, i.code AS item_code, i.name AS item_name,
            IFNULL(d.name, '') AS department, IFNULL(s.name, '') AS supplier,
            IFNULL(r.code, '') AS requisition, IFNULL(u.full_name, '') AS recorded_by
          FROM stock_movements m
          JOIN items i ON i.id = m.item_id
          LEFT JOIN departments d ON d.id = i.department_id
          LEFT JOIN suppliers s ON s.id = m.supplier_id
          LEFT JOIN requisitions r ON r.id = m.requisition_id
          LEFT JOIN users u ON u.id = m.created_by
          WHERE m.deleted_at IS NULL AND m.occurred_at >= ? AND m.occurred_at <= ?
          ORDER BY m.occurred_at, m.id
          LIMIT ? OFFSET ?
          ''',
          [period.fromIso, period.toIso, pageSize, offset],
        );
        return [
          for (final r in rows)
            () {
              final type = MovementType.fromStorage(r['type'].toString());
              final qty = n(r['quantity']);
              final signed = type.allowsNegativeQuantity
                  ? qty
                  : qty.abs() * type.stockEffect;
              final cost = n(r['unit_cost']);
              return <Object?>[
                date(r['occurred_at']),
                r['reference'],
                type.label,
                r['item_code'],
                r['item_name'],
                r['department'],
                signed > 0 ? signed : 0.0,
                signed < 0 ? -signed : 0.0,
                cost,
                signed.abs() * cost,
                r['supplier'],
                r['requisition'],
                r['recorded_by'],
                r['note'],
              ];
            }(),
        ];

      case ReportType.requisitions:
        final rows = await dao.raw(
          '''
          SELECT r.id, r.code, r.requested_at, r.department, r.purpose, r.status,
            r.issued_without_approval, r.fulfilled_at, r.ready_at, r.approved_at,
            r.override_reason, r.rejection_reason, r.approver_ids,
            IFNULL(u.full_name, '') AS requester,
            IFNULL(f.full_name, '') AS issuer,
            IFNULL(a.full_name, '') AS approver,
            IFNULL(o.full_name, '') AS overrider
          FROM requisitions r
          LEFT JOIN users u ON u.id = r.requested_by
          LEFT JOIN users f ON f.id = r.fulfilled_by
          LEFT JOIN users a ON a.id = r.approved_by
          LEFT JOIN users o ON o.id = r.override_by
          WHERE r.deleted_at IS NULL AND r.requested_at >= ? AND r.requested_at <= ?
          ORDER BY r.requested_at, r.id
          LIMIT ? OFFSET ?
          ''',
          [period.fromIso, period.toIso, pageSize, offset],
        );
        if (rows.isEmpty) return const [];
        final ids = [for (final r in rows) r['id']];
        final marks = List.filled(ids.length, '?').join(',');
        final lines = await dao.raw('''
          SELECT l.requisition_id, IFNULL(i.name, 'Item') AS name,
            l.quantity_requested, l.quantity_approved, l.quantity_issued
          FROM requisition_lines l LEFT JOIN items i ON i.id = l.item_id
          WHERE l.deleted_at IS NULL AND l.requisition_id IN ($marks)
          ORDER BY i.name
          ''', ids);
        final approvals = await dao.raw('''
          SELECT a.requisition_id, a.decision, a.decided_at, a.comment,
            IFNULL(u.full_name, 'Approver') AS name
          FROM requisition_approvals a LEFT JOIN users u ON u.id = a.approver_id
          WHERE a.deleted_at IS NULL AND a.superseded = 0
            AND a.requisition_id IN ($marks)
          ORDER BY a.decided_at
          ''', ids);
        String linesFor(Object? id) => [
          for (final l in lines)
            if (l['requisition_id'] == id)
              '${l['name']} ${l['quantity_requested']}/'
                  '${l['quantity_approved']}/${l['quantity_issued']}',
        ].join('; ');
        String approvalsFor(Map<String, Object?> r) {
          final list = [
            for (final a in approvals)
              if (a['requisition_id'] == r['id'])
                '${a['name']}: ${ApprovalDecision.fromStorage(a['decision'].toString()).label.toLowerCase()} '
                    '${_stamp.format((date(a['decided_at']) ?? DateTime(2000)).toLocal())}',
          ];
          if (list.isEmpty && (r['approver'] as String).isNotEmpty) {
            final at = date(r['approved_at']);
            list.add(
              '${r['approver']}${at == null ? '' : ' ${_stamp.format(at.toLocal())}'}',
            );
          }
          return list.join('; ');
        }

        return [
          for (final r in rows)
            [
              r['code'],
              date(r['requested_at']),
              r['requester'],
              r['department'],
              r['purpose'],
              linesFor(r['id']),
              RequisitionStatus.fromStorage(r['status'].toString()).label,
              approvalsFor(r),
              date(r['ready_at']),
              r['issuer'],
              date(r['fulfilled_at']),
              [
                if ((r['issued_without_approval'] as num? ?? 0) == 1)
                  'Issued before approval',
                if ((r['overrider'] as String).isNotEmpty)
                  'Approved by ${r['overrider']}: ${r['override_reason']}',
                if ((r['rejection_reason'] as String? ?? '').isNotEmpty)
                  'Rejected: ${r['rejection_reason']}',
              ].join('; '),
            ],
        ];

      case ReportType.lowStock:
        final rows = await dao.raw(
          '''
          SELECT i.code, i.name, IFNULL(c.name, '') AS category,
            IFNULL(d.name, '') AS department, i.unit, i.reorder_level,
            i.reorder_quantity, IFNULL(sp.name, '') AS supplier,
            IFNULL(SUM(m.quantity * $effect), 0) AS qty,
            MAX(m.occurred_at) AS last_movement
          FROM items i
          LEFT JOIN categories c ON c.id = i.category_id
          LEFT JOIN departments d ON d.id = i.department_id
          LEFT JOIN suppliers sp ON sp.id = i.supplier_id
          LEFT JOIN stock_movements m ON m.item_id = i.id AND m.deleted_at IS NULL
          WHERE i.deleted_at IS NULL AND i.is_active = 1
          GROUP BY i.id
          HAVING i.reorder_level > 0 AND qty <= i.reorder_level
          ORDER BY (qty - i.reorder_level), i.name, i.id
          LIMIT ? OFFSET ?
          ''',
          [pageSize, offset],
        );
        return [
          for (final r in rows)
            () {
              final qty = n(r['qty']);
              final reorder = n(r['reorder_level']);
              final shortfall = (reorder - qty).clamp(0, double.infinity);
              final suggested = n(r['reorder_quantity']) > shortfall
                  ? n(r['reorder_quantity'])
                  : shortfall;
              return <Object?>[
                r['code'],
                r['name'],
                r['category'],
                r['department'],
                ItemUnit.fromStorage(r['unit'].toString()).label,
                qty,
                reorder,
                shortfall,
                suggested,
                r['supplier'],
                date(r['last_movement']),
              ];
            }(),
        ];
    }
  }
}

/// Everything the PDF isolate needs, all plain data.
class PdfJob {
  const PdfJob({
    required this.title,
    required this.school,
    required this.period,
    required this.generated,
    required this.version,
    required this.headers,
    required this.numeric,
    required this.rows,
    required this.figures,
    required this.regular,
    required this.bold,
  });

  final String title;
  final String school;
  final String period;
  final String generated;
  final String version;
  final List<String> headers;
  final List<bool> numeric;
  final List<List<String>> rows;
  final Map<String, String> figures;
  final Uint8List regular;
  final Uint8List bold;
}

/// Lays out a report PDF. Top-level so it can run in an isolate.
Future<Uint8List> buildReportPdf(PdfJob job) async {
  final theme = pw.ThemeData.withFont(
    base: pw.Font.ttf(ByteData.sublistView(job.regular)),
    bold: pw.Font.ttf(ByteData.sublistView(job.bold)),
  );
  final wide = job.headers.length > 7;
  final format = wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  final fontSize = job.headers.length > 11 ? 6.5 : (wide ? 7.5 : 8.5);
  final doc = pw.Document(
    title: job.title,
    author: job.school,
    creator: 'Kontaa ${job.version}',
    theme: theme,
  );

  pw.Widget table(List<List<String>> chunk) => pw.TableHelper.fromTextArray(
    headers: job.headers,
    data: chunk,
    headerCount: 1,
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.4),
      bottom: pw.BorderSide(color: PdfColors.grey500, width: 0.6),
    ),
    headerStyle: pw.TextStyle(
      fontSize: fontSize,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.white,
    ),
    headerDecoration: const pw.BoxDecoration(
      color: PdfColor.fromInt(0xFF0D00FF),
    ),
    cellStyle: pw.TextStyle(fontSize: fontSize),
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2.5),
    cellAlignments: {
      for (var i = 0; i < job.numeric.length; i++)
        i: job.numeric[i] ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
    },
  );

  // A table per chunk keeps layout fast; MultiPage flows them across pages.
  const chunkSize = 400;
  final chunks = <List<List<String>>>[
    for (var i = 0; i < job.rows.length; i += chunkSize)
      job.rows.sublist(
        i,
        i + chunkSize > job.rows.length ? job.rows.length : i + chunkSize,
      ),
  ];

  doc.addPage(
    pw.MultiPage(
      pageFormat: format,
      margin: const pw.EdgeInsets.fromLTRB(24, 24, 24, 24),
      // The default stops at 20 pages; reports have no limit.
      maxPages: 100000,
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 6),
              child: pw.Text(
                '${job.title} · ${job.period}',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey700,
                ),
              ),
            ),
      footer: (context) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            '${job.school} · Generated ${job.generated} · Kontaa ${job.version}',
            style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
          pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
        ],
      ),
      build: (context) => [
        pw.Text(job.school, style: const pw.TextStyle(fontSize: 11)),
        pw.Text(
          job.title,
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(
          'Period: ${job.period}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 10),
        pw.Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            for (final e in job.figures.entries)
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    e.value,
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    e.key,
                    style: const pw.TextStyle(
                      fontSize: 7.5,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
          ],
        ),
        pw.SizedBox(height: 12),
        if (job.rows.isEmpty)
          pw.Text('No records in this period.')
        else
          for (final chunk in chunks) table(chunk),
      ],
    ),
  );
  return doc.save();
}
