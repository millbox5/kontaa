import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/core/utils/saved_files.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/needs/need_list_sheet.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/services/reports/report_engine.dart';
import 'package:kontaa/services/reports/report_period.dart';

final reportEngineProvider = FutureProvider<ReportEngine>((ref) async {
  return ReportEngine(await ref.watch(appDataProvider.future));
});

/// The school's term dates, kept in local settings.
final schoolTermsProvider = FutureProvider<List<SchoolTerm>>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return SchoolTerm.decodeList(
    await data.school.setting(SchoolTerm.settingsKey),
  );
});

final periodKindProvider = StateProvider<PeriodKind>(
  (ref) => PeriodKind.allTime,
);
final customRangeProvider = StateProvider<DateTimeRange?>((ref) => null);

/// The chosen period, resolved against the term dates.
final reportPeriodProvider = FutureProvider<ReportPeriod>((ref) async {
  final terms = await ref.watch(schoolTermsProvider.future);
  final range = ref.watch(customRangeProvider);
  return ReportPeriod.resolve(
    ref.watch(periodKindProvider),
    terms: terms,
    customFrom: range?.start,
    customTo: range?.end,
  );
});

final reportSummaryProvider = FutureProvider.family<ReportSummary, ReportType>((
  ref,
  type,
) async {
  ref.watch(dataVersionProvider);
  final engine = await ref.watch(reportEngineProvider.future);
  final period = await ref.watch(reportPeriodProvider.future);
  return engine.summarize(type, period);
});

final reportPreviewProvider =
    FutureProvider.family<List<List<Object?>>, ReportType>((ref, type) async {
      ref.watch(dataVersionProvider);
      final engine = await ref.watch(reportEngineProvider.future);
      final period = await ref.watch(reportPeriodProvider.future);
      return engine.preview(type, period);
    });

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final canExport = session.can('reports.export');
    final period = ref.watch(reportPeriodProvider);
    final kind = ref.watch(periodKindProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final k in PeriodKind.values)
              ChoiceChip(
                label: Text(k.label),
                selected: kind == k,
                onSelected: (_) => _pick(context, ref, k),
              ),
            TextButton.icon(
              onPressed: session.can('settings.edit')
                  ? () => _editTerms(context, ref)
                  : null,
              icon: const Icon(LucideIcons.calendarRange, size: 16),
              label: const Text('Term dates'),
            ),
            if (canExport)
              TextButton.icon(
                onPressed: () => openNeedListSheet(context, ref),
                icon: const Icon(LucideIcons.clipboardList, size: 16),
                label: const Text('Need list'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(
              LucideIcons.calendar,
              size: 16,
              color: AppColors.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                period.value?.label ?? '…',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const _Overview(),
        const SizedBox(height: 16),
        for (final type in ReportType.values)
          _ReportCard(type: type, canExport: canExport),
      ],
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    PeriodKind kind,
  ) async {
    if (kind == PeriodKind.custom) {
      final now = DateTime.now();
      final current = ref.read(customRangeProvider);
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange:
            current ??
            DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
      );
      if (range == null) return;
      ref.read(customRangeProvider.notifier).state = range;
    }
    ref.read(periodKindProvider.notifier).state = kind;
  }

  Future<void> _editTerms(BuildContext context, WidgetRef ref) async {
    final terms = await ref.read(schoolTermsProvider.future);
    if (!context.mounted) return;
    final saved = await showModalBottomSheet<List<SchoolTerm>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _TermsSheet(terms: terms),
    );
    if (saved == null) return;
    final data = await ref.read(appDataProvider.future);
    await data.school.putSetting(
      SchoolTerm.settingsKey,
      SchoolTerm.encodeList(saved),
    );
    ref.invalidate(schoolTermsProvider);
  }
}

/// Headline numbers for the chosen period.
class _Overview extends ConsumerWidget {
  const _Overview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    String figure(ReportType type, String key) =>
        ref.watch(reportSummaryProvider(type)).value?.figures[key] ?? '…';
    final tiles = [
      (
        'Stock value',
        figure(ReportType.inventoryValue, 'Total value'),
        LucideIcons.wallet,
        AppColors.primary,
      ),
      (
        'Movements',
        figure(ReportType.movements, 'Movements'),
        LucideIcons.arrowLeftRight,
        AppColors.info,
      ),
      (
        'Requests',
        figure(ReportType.requisitions, 'Requests'),
        LucideIcons.fileText,
        AppColors.success,
      ),
      (
        'To reorder',
        figure(ReportType.lowStock, 'Items to reorder'),
        LucideIcons.triangleAlert,
        AppColors.warning,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth > 720 ? 4 : 2;
        final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, value, icon, colour) in tiles)
              SizedBox(
                width: width,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(left: BorderSide(color: colour, width: 3)),
                  ),
                  child: Row(
                    children: [
                      Icon(icon, color: colour, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              value,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              label,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ReportCard extends ConsumerStatefulWidget {
  const _ReportCard({required this.type, required this.canExport});

  final ReportType type;
  final bool canExport;

  @override
  ConsumerState<_ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends ConsumerState<_ReportCard> {
  bool _open = false;

  Future<void> _export(String format) async {
    final engine = await ref.read(reportEngineProvider.future);
    final period = await ref.read(reportPeriodProvider.future);
    final data = await ref.read(appDataProvider.future);
    final school = await data.school.current();
    final directory = await appFilesDirectory();
    if (!mounted) return;

    final progress = ValueNotifier<int>(0);
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (_, rows, _) => Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  rows == 0
                      ? 'Preparing ${widget.type.title}…'
                      : 'Writing ${NumberFormat('#,##0').format(rows)} rows…',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    try {
      final path = format == 'csv'
          ? await engine.exportCsv(
              widget.type,
              period,
              directory: directory,
              schoolName: school?.name ?? 'School',
              onProgress: (rows) => progress.value = rows,
            )
          : await engine.exportPdf(
              widget.type,
              period,
              directory: directory,
              schoolName: school?.name ?? 'School',
              onProgress: (rows) => progress.value = rows,
            );
      navigator.pop();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Saved $path'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => openSavedFile(path),
          ),
          duration: const Duration(seconds: 8),
        ),
      );
    } on Object catch (error) {
      navigator.pop();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('The export failed: $error')));
    } finally {
      progress.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = ref.watch(reportSummaryProvider(widget.type));
    return SectionCard(
      title: widget.type.title,
      trailing: widget.canExport
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _export('csv'),
                  icon: const Icon(LucideIcons.fileSpreadsheet, size: 16),
                  label: const Text('CSV'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () => _export('pdf'),
                  icon: const Icon(LucideIcons.fileText, size: 16),
                  label: const Text('PDF'),
                ),
              ],
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.type.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          summary.when(
            loading: () => const LinearProgressIndicator(minHeight: 2),
            error: (error, _) => Text('Could not total this report: $error'),
            data: (s) => Wrap(
              spacing: 20,
              runSpacing: 6,
              children: [
                for (final e in s.figures.entries)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.value,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        e.key,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _open = !_open),
              icon: Icon(
                _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                size: 16,
              ),
              label: Text(_open ? 'Hide preview' : 'Preview'),
            ),
          ),
          if (_open) _Preview(type: widget.type),
        ],
      ),
    );
  }
}

class _Preview extends ConsumerWidget {
  const _Preview({required this.type});

  final ReportType type;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(reportPreviewProvider(type));
    final engine = ref.watch(reportEngineProvider).value;
    final summary = ref.watch(reportSummaryProvider(type)).value;
    if (engine == null) return const SizedBox.shrink();
    final columns = engine.columns(type);
    final money = NumberFormat('#,##0');
    final qty = NumberFormat('#,##0.##');
    final stamp = DateFormat('yyyy-MM-dd HH:mm');

    return rows.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Text('Could not load the preview: $error'),
      data: (list) {
        if (list.isEmpty) return const Text('No records in this period.');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 48,
                columnSpacing: 18,
                columns: [
                  for (final c in columns)
                    DataColumn(label: Text(c.label), numeric: c.isNumeric),
                ],
                rows: [
                  for (final row in list)
                    DataRow(
                      cells: [
                        for (var i = 0; i < columns.length; i++)
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: Text(
                                switch (row[i]) {
                                  null => '',
                                  DateTime d => stamp.format(d.toLocal()),
                                  num n
                                      when columns[i].kind ==
                                          ColumnKind.money =>
                                    money.format(n),
                                  num n => qty.format(n),
                                  final v => v.toString(),
                                },
                                overflow: TextOverflow.ellipsis,
                                maxLines: 2,
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (summary != null && summary.rows > list.length)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Showing ${list.length} of ${money.format(summary.rows)} rows. '
                  'Exports include every row.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Edits the school's term dates.
class _TermsSheet extends StatefulWidget {
  const _TermsSheet({required this.terms});

  final List<SchoolTerm> terms;

  @override
  State<_TermsSheet> createState() => _TermsSheetState();
}

class _TermsSheetState extends State<_TermsSheet> {
  late final List<SchoolTerm> _terms = List.of(widget.terms);
  final _format = DateFormat('d MMM yyyy');

  Future<void> _addOrEdit([int? index]) async {
    final now = DateTime.now();
    final existing = index == null ? null : _terms[index];
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 3),
      initialDateRange: existing == null
          ? null
          : DateTimeRange(start: existing.start, end: existing.end),
      helpText: 'Term start and end',
    );
    if (range == null) return;
    setState(() {
      final term = SchoolTerm(
        name: existing?.name ?? 'Term ${_terms.length + 1}',
        start: range.start,
        end: range.end,
      );
      if (index == null) {
        _terms.add(term);
      } else {
        _terms[index] = term;
      }
      _terms.sort((a, b) => a.start.compareTo(b.start));
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.of(context).viewPadding.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Term dates', style: theme.textTheme.titleLarge),
          Text(
            '"This term" and "This year" in reports follow these dates.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          for (final (index, term) in _terms.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(LucideIcons.calendarRange),
              title: Text(term.name),
              subtitle: Text(
                '${_format.format(term.start)} – ${_format.format(term.end)}',
              ),
              onTap: () => _addOrEdit(index),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(LucideIcons.trash2, size: 18),
                onPressed: () => setState(() => _terms.removeAt(index)),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _addOrEdit(),
              icon: const Icon(LucideIcons.plus, size: 16),
              label: const Text('Add a term'),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_terms),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

/// Kept for other screens that read the same stock figures.
Future<List<StockLevel>> levelsForReport(WidgetRef ref) async {
  final data = await ref.read(appDataProvider.future);
  return data.items.stockLevels();
}
