import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/saved_files.dart';
import '../../../domain/enums.dart';
import '../../../domain/models/inventory.dart';
import '../../common/loaders.dart';
import '../../common/ui.dart';
import '../../dashboard/dashboard_screen.dart';
import '../../shell/destinations.dart';
import '../../shell/providers/shell_providers.dart';
import '../../sync/sync_controller.dart';
import '../inventory_screen.dart';
import 'import_models.dart';
import 'import_parser.dart';
import 'item_importer.dart';
import 'mapping_board.dart';

/// Full-screen importer for bringing an existing item list in from a
/// spreadsheet. It intentionally stays open through mapping, preview and the
/// result so a user can correct a file without losing their place.
class ItemImportPage extends ConsumerStatefulWidget {
  const ItemImportPage({super.key});

  @override
  ConsumerState<ItemImportPage> createState() => _ItemImportPageState();
}

class _ItemImportPageState extends ConsumerState<ItemImportPage> {
  ImportSetup? _setup;
  String? _setupError;
  Uint8List? _bytes;
  ImportTable? _table;
  ImportMapping _mapping = const ImportMapping();
  ImportPlan? _plan;
  ImportOutcome? _outcome;
  String? _fileError;
  bool _parsing = false;
  bool _importing = false;
  int _sheetIndex = 0;

  String? _defaultCategoryId;
  ItemUnit _defaultUnit = ItemUnit.piece;
  bool _createMissingCategories = true;
  bool _importOpeningStock = true;
  String? _storeId;

  @override
  void initState() {
    super.initState();
    _loadSetup();
  }

  Future<void> _loadSetup() async {
    setState(() => _setupError = null);
    try {
      final data = await ref.read(appDataProvider.future);
      final userId = ref.read(sessionProvider).user?.id ?? '';
      final setup = await ImportSetup.load(data, userId: userId);
      if (!mounted) return;
      setState(() {
        _setup = setup;
        _defaultCategoryId = setup.categories.isEmpty
            ? null
            : setup.categories.first.id;
        _storeId = setup.defaultStore.id;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _setupError = 'Could not prepare the importer. Please try again.';
      });
    }
  }

  ImportPlan _buildPlan() {
    final setup = _setup;
    final table = _table;
    if (setup == null || table == null) {
      return ImportPlan.blocked('Choose a file to begin.', totalRows: 0);
    }
    return ItemImportPlanner(setup).build(
      table: table,
      mapping: _mapping,
      defaultCategoryId: _defaultCategoryId,
      defaultUnit: _defaultUnit,
      createMissingCategories: _createMissingCategories,
      importOpeningStock: _importOpeningStock,
    );
  }

  Future<void> _pickFile() async {
    setState(() => _fileError = null);
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose an item list',
        type: FileType.custom,
        allowedExtensions: const ['csv', 'xlsx'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      var bytes = file.bytes;
      if (bytes == null && file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      }
      if (bytes == null) {
        throw const ImportParseException(
          'The file could not be read. Try choosing it again.',
        );
      }
      await _loadFile(bytes, file.name);
    } on ImportParseException catch (error) {
      if (mounted) setState(() => _fileError = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _fileError = 'The file could not be read.');
      }
    }
  }

  Future<void> _loadFile(
    Uint8List bytes,
    String name, {
    int? sheetIndex,
  }) async {
    setState(() {
      _parsing = true;
      _fileError = null;
      _outcome = null;
    });
    try {
      final table = await parseImportFile(
        bytes: bytes,
        fileName: name,
        sheetIndex: sheetIndex ?? 0,
      );
      if (!mounted) return;
      setState(() {
        _bytes = bytes;
        _table = table;
        _sheetIndex = sheetIndex ?? 0;
        _mapping = ImportMapping.auto(table.columns);
        _plan = null;
        _parsing = false;
      });
      _recompute();
    } on ImportParseException catch (error) {
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _fileError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _fileError = 'The file could not be read.';
      });
    }
  }

  Future<void> _switchSheet(int index) async {
    final bytes = _bytes;
    final table = _table;
    if (bytes == null || table == null || index == _sheetIndex) return;
    await _loadFile(bytes, table.fileName, sheetIndex: index);
  }

  void _recompute() {
    setState(() => _plan = _buildPlan());
  }

  void _updateMapping(ImportMapping mapping) {
    setState(() {
      _mapping = mapping;
      _plan = _buildPlan();
    });
  }

  Future<void> _import() async {
    final plan = _plan;
    final setup = _setup;
    final table = _table;
    if (plan == null || setup == null || table == null) return;
    if (!ensureLicenceWritable(context, ref)) return;

    setState(() => _importing = true);
    try {
      final outcome = await withBusyOverlay(
        context,
        () => ItemImporter(setup).apply(
          plan,
          storeId: _storeId ?? setup.defaultStore.id,
          sourceName: table.fileName,
        ),
        message: 'Importing ${plan.items.length} items…',
      );
      ref.invalidate(inventoryProvider);
      ref.invalidate(dashboardProvider);
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      if (!mounted) return;
      setState(() {
        _outcome = outcome;
        _importing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _fileError =
            'The import could not be saved. Nothing was changed. Please try '
            'again.';
      });
    }
  }

  Future<void> _downloadTemplate() async {
    const template =
        'Item name,Category,Unit,Barcode,Preferred supplier,Reorder level,'
        'Reorder quantity,Unit cost,Opening quantity,Description\r\n'
        'Exercise book A4,Stationery,Piece,,,20,50,1200,100,48 pages\r\n'
        'Whiteboard marker,Stationery,Piece,,,10,30,900,25,Black\r\n';
    try {
      final directory = await appFilesDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}'
        'kontaa-item-import-template.csv',
      );
      await file.writeAsString(template, flush: true);
      if (!mounted) return;
      _say(
        context,
        'Template saved. Open it from Files.',
        actionLabel: 'View',
        onAction: _openFiles,
      );
    } catch (_) {
      if (mounted) _say(context, 'The template could not be saved.');
    }
  }

  void _openFiles() {
    ref.read(shellDestinationProvider.notifier).state = ShellDestination.files;
    Navigator.of(context).maybePop();
  }

  void _resetFile() {
    setState(() {
      _setup = null;
      _bytes = null;
      _table = null;
      _mapping = const ImportMapping();
      _plan = null;
      _outcome = null;
      _fileError = null;
      _sheetIndex = 0;
    });
    _loadSetup();
  }

  void _finish() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Import items'),
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(LucideIcons.x),
          onPressed: _finish,
        ),
      ),
      body: SafeArea(child: _body()),
      bottomNavigationBar: _bottomBar(),
    );
  }

  Widget _body() {
    if (_setupError != null) {
      return _SetupError(message: _setupError!, onRetry: _loadSetup);
    }
    if (_setup == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_outcome != null) {
      return _ResultView(
        outcome: _outcome!,
        onDone: _finish,
        onAnother: _resetFile,
      );
    }
    if (_parsing) {
      return const _ParsingView();
    }
    if (_table == null) {
      return _ChooseFileView(
        error: _fileError,
        onPick: _pickFile,
        onTemplate: _downloadTemplate,
      );
    }
    return _MappingView(
      table: _table!,
      mapping: _mapping,
      plan: _plan ?? _buildPlan(),
      defaultCategoryId: _defaultCategoryId,
      categories: _setup!.categories,
      currency: _setup!.currency,
      defaultUnit: _defaultUnit,
      stores: _setup!.stores,
      storeId: _storeId ?? _setup!.defaultStore.id,
      createMissingCategories: _createMissingCategories,
      importOpeningStock: _importOpeningStock,
      fileError: _fileError,
      onMappingChanged: _updateMapping,
      onAutoMap: () => _updateMapping(ImportMapping.auto(_table!.columns)),
      onClearMapping: () => _updateMapping(const ImportMapping()),
      onSheetChanged: _switchSheet,
      onPickAnother: _resetFile,
      onDefaultCategoryChanged: (value) {
        setState(() {
          _defaultCategoryId = value;
          _plan = _buildPlan();
        });
      },
      onDefaultUnitChanged: (value) {
        setState(() {
          _defaultUnit = value;
          _plan = _buildPlan();
        });
      },
      onStoreChanged: (value) {
        setState(() {
          _storeId = value;
          _plan = _buildPlan();
        });
      },
      onCreateMissingChanged: (value) {
        setState(() {
          _createMissingCategories = value;
          _plan = _buildPlan();
        });
      },
      onOpeningStockChanged: (value) {
        setState(() {
          _importOpeningStock = value;
          _plan = _buildPlan();
        });
      },
    );
  }

  Widget? _bottomBar() {
    if (_outcome != null || _table == null || _setup == null) return null;
    final plan = _plan;
    final count = plan?.items.length ?? 0;
    final blocked = plan?.blockingMessage;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.surfaceAlt)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                blocked ??
                    (count == 0
                        ? 'No rows are ready yet.'
                        : '$count item${count == 1 ? '' : 's'} ready to import'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: blocked == null
                      ? AppColors.textSecondary
                      : AppColors.warning,
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: _importing ? null : _finish,
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _importing || plan == null || !plan.canImport
                  ? null
                  : _import,
              icon: _importing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.upload, size: 18),
              label: Text(
                _importing
                    ? 'Importing…'
                    : count == 0
                    ? 'Import'
                    : 'Import $count item${count == 1 ? '' : 's'}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChooseFileView extends StatelessWidget {
  const _ChooseFileView({
    required this.error,
    required this.onPick,
    required this.onTemplate,
  });

  final String? error;
  final VoidCallback onPick;
  final VoidCallback onTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.fileSpreadsheet,
                  size: 38,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Bring your item list with you',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose a CSV or Excel workbook, then wire its columns to the '
                'fields Kontaa understands. You will see a preview before '
                'anything is saved.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  color: AppColors.danger.withValues(alpha: 0.08),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.triangleAlert,
                        color: AppColors.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onPick,
                    icon: const Icon(LucideIcons.upload, size: 18),
                    label: const Text('Choose file'),
                  ),
                  TextButton.icon(
                    onPressed: onTemplate,
                    icon: const Icon(LucideIcons.download, size: 18),
                    label: const Text('Download template'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'CSV · XLSX · first row is used as the column headings',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textDisabled,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ParsingView extends StatelessWidget {
  const _ParsingView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            'Reading your spreadsheet…',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _SetupError extends StatelessWidget {
  const _SetupError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.circleAlert,
              size: 48,
              color: AppColors.danger,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(LucideIcons.refreshCw, size: 18),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MappingView extends StatelessWidget {
  const _MappingView({
    required this.table,
    required this.mapping,
    required this.plan,
    required this.categories,
    required this.currency,
    required this.stores,
    required this.defaultCategoryId,
    required this.defaultUnit,
    required this.storeId,
    required this.createMissingCategories,
    required this.importOpeningStock,
    required this.fileError,
    required this.onMappingChanged,
    required this.onAutoMap,
    required this.onClearMapping,
    required this.onSheetChanged,
    required this.onPickAnother,
    required this.onDefaultCategoryChanged,
    required this.onDefaultUnitChanged,
    required this.onStoreChanged,
    required this.onCreateMissingChanged,
    required this.onOpeningStockChanged,
  });

  final ImportTable table;
  final ImportMapping mapping;
  final ImportPlan plan;
  final List<Category> categories;
  final String currency;
  final List<Store> stores;
  final String? defaultCategoryId;
  final ItemUnit defaultUnit;
  final String storeId;
  final bool createMissingCategories;
  final bool importOpeningStock;
  final String? fileError;
  final ValueChanged<ImportMapping> onMappingChanged;
  final VoidCallback onAutoMap;
  final VoidCallback onClearMapping;
  final ValueChanged<int> onSheetChanged;
  final VoidCallback onPickAnother;
  final ValueChanged<String?> onDefaultCategoryChanged;
  final ValueChanged<ItemUnit> onDefaultUnitChanged;
  final ValueChanged<String?> onStoreChanged;
  final ValueChanged<bool> onCreateMissingChanged;
  final ValueChanged<bool> onOpeningStockChanged;

  @override
  Widget build(BuildContext context) {
    final columns = [
      for (var i = 0; i < table.columns.length; i++)
        ImportColumn(index: i, name: table.columns[i], sample: _sampleFor(i)),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = math.max(16.0, (constraints.maxWidth - 1080) / 2);
        return ListView(
          padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 32),
          children: [
            _FileBanner(
              table: table,
              sheetIndex: _sheetIndexFor(table),
              onSheetChanged: onSheetChanged,
              onPickAnother: onPickAnother,
            ),
            if (fileError != null) ...[
              const SizedBox(height: 12),
              _Notice(
                message: fileError!,
                color: AppColors.danger,
                icon: LucideIcons.circleAlert,
              ),
            ],
            const SizedBox(height: 18),
            _SectionHeader(
              number: '1',
              title: 'Wire your columns',
              subtitle:
                  'Drag a column from the right onto the field it belongs to. '
                  'Tap a column then a field if you prefer.',
              trailing: Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: onAutoMap,
                    icon: const Icon(LucideIcons.wandSparkles, size: 16),
                    label: const Text('Auto-map'),
                  ),
                  TextButton.icon(
                    onPressed: mapping.isEmpty ? null : onClearMapping,
                    icon: const Icon(LucideIcons.unlink, size: 16),
                    label: const Text('Clear'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(
                  color: AppColors.border.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Legend(
                    columns: table.columns.length,
                    rows: table.rows.length,
                  ),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: math.max(700, constraints.maxWidth - 60),
                      child: ImportMappingBoard(
                        columns: columns,
                        mapping: mapping,
                        onChanged: onMappingChanged,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _SectionHeader(
              number: '2',
              title: 'Set the fallbacks',
              subtitle:
                  'These values fill gaps when a row leaves a field blank.',
            ),
            const SizedBox(height: 10),
            _OptionsPanel(
              categories: categories,
              stores: stores,
              defaultCategoryId: defaultCategoryId,
              defaultUnit: defaultUnit,
              storeId: storeId,
              createMissingCategories: createMissingCategories,
              importOpeningStock: importOpeningStock,
              onDefaultCategoryChanged: onDefaultCategoryChanged,
              onDefaultUnitChanged: onDefaultUnitChanged,
              onStoreChanged: onStoreChanged,
              onCreateMissingChanged: onCreateMissingChanged,
              onOpeningStockChanged: onOpeningStockChanged,
            ),
            const SizedBox(height: 22),
            _SectionHeader(
              number: '3',
              title: 'Check the preview',
              subtitle:
                  'Only rows without errors are imported. Warnings do not stop '
                  'a row.',
            ),
            const SizedBox(height: 10),
            _PlanPreview(plan: plan, currency: currency),
            if (plan.blockingMessage != null) ...[
              const SizedBox(height: 12),
              _Notice(
                message: plan.blockingMessage!,
                color: AppColors.warning,
                icon: LucideIcons.triangleAlert,
              ),
            ],
            if (plan.issues.isNotEmpty) ...[
              const SizedBox(height: 12),
              _IssueList(issues: plan.issues),
            ],
          ],
        );
      },
    );
  }

  String _sampleFor(int column) {
    for (final row in table.rows) {
      final value = row.valueAt(column);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  int _sheetIndexFor(ImportTable table) {
    final index = table.sheetNames.indexOf(table.sheetName);
    return index < 0 ? 0 : index;
  }
}

class _FileBanner extends StatelessWidget {
  const _FileBanner({
    required this.table,
    required this.sheetIndex,
    required this.onSheetChanged,
    required this.onPickAnother,
  });

  final ImportTable table;
  final int sheetIndex;
  final ValueChanged<int> onSheetChanged;
  final VoidCallback onPickAnother;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.05),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.18)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final info = Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                color: AppColors.primary.withValues(alpha: 0.1),
                child: const Icon(
                  LucideIcons.fileSpreadsheet,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      table.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${table.rows.length} rows · ${table.columns.length} columns'
                      '${table.headerRowNumber > 1 ? ' · headings on row ${table.headerRowNumber}' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          final actions = Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (table.sheetNames.length > 1)
                DropdownButton<int>(
                  value: sheetIndex,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (var i = 0; i < table.sheetNames.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          table.sheetNames[i],
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) onSheetChanged(value);
                  },
                ),
              TextButton.icon(
                onPressed: onPickAnother,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Change file'),
              ),
            ],
          );
          if (constraints.maxWidth < 620) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, const SizedBox(height: 8), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.columns, required this.rows});

  final int columns;
  final int rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            'Kontaa fields',
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textSecondary,
              letterSpacing: 0.4,
            ),
          ),
        ),
        Expanded(
          child: Text(
            '$rows rows · $columns columns',
            textAlign: TextAlign.end,
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textSecondary,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.number,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String number;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.primary,
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: theme.textTheme.labelMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (trailing == null) return heading;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 620) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 38),
                child: trailing!,
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 12),
            trailing!,
          ],
        );
      },
    );
  }
}

class _OptionsPanel extends StatelessWidget {
  const _OptionsPanel({
    required this.categories,
    required this.stores,
    required this.defaultCategoryId,
    required this.defaultUnit,
    required this.storeId,
    required this.createMissingCategories,
    required this.importOpeningStock,
    required this.onDefaultCategoryChanged,
    required this.onDefaultUnitChanged,
    required this.onStoreChanged,
    required this.onCreateMissingChanged,
    required this.onOpeningStockChanged,
  });

  final List<Category> categories;
  final List<Store> stores;
  final String? defaultCategoryId;
  final ItemUnit defaultUnit;
  final String storeId;
  final bool createMissingCategories;
  final bool importOpeningStock;
  final ValueChanged<String?> onDefaultCategoryChanged;
  final ValueChanged<ItemUnit> onDefaultUnitChanged;
  final ValueChanged<String?> onStoreChanged;
  final ValueChanged<bool> onCreateMissingChanged;
  final ValueChanged<bool> onOpeningStockChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<String?>(
              initialValue: defaultCategoryId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Default category',
                helperText: 'Used when a row has no category',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('None — require a column'),
                ),
                for (final category in categories)
                  DropdownMenuItem<String?>(
                    value: category.id,
                    child: Text(category.name),
                  ),
              ],
              onChanged: onDefaultCategoryChanged,
            ),
          ),
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<ItemUnit>(
              initialValue: defaultUnit,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Default unit',
                helperText: 'Used for blank or unknown units',
              ),
              items: [
                for (final unit in ItemUnit.values)
                  DropdownMenuItem(value: unit, child: Text(unit.label)),
              ],
              onChanged: (value) {
                if (value != null) onDefaultUnitChanged(value);
              },
            ),
          ),
          SizedBox(
            width: 260,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Create missing categories'),
              subtitle: const Text('Adds categories found in the file'),
              value: createMissingCategories,
              onChanged: onCreateMissingChanged,
            ),
          ),
          SizedBox(
            width: 300,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Import opening quantities'),
                  subtitle: const Text(
                    'Creates a receipt per row with a quantity',
                  ),
                  value: importOpeningStock,
                  onChanged: onOpeningStockChanged,
                ),
                if (importOpeningStock)
                  DropdownButtonFormField<String>(
                    initialValue: stores.any((store) => store.id == storeId)
                        ? storeId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Opening stock store',
                      isDense: true,
                    ),
                    items: [
                      for (final store in stores)
                        DropdownMenuItem(
                          value: store.id,
                          child: Text(store.name),
                        ),
                    ],
                    onChanged: onStoreChanged,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanPreview extends StatelessWidget {
  const _PlanPreview({required this.plan, required this.currency});

  final ImportPlan plan;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: AppColors.surfaceAlt.withValues(alpha: 0.5),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _SummaryChip(
                  icon: LucideIcons.checkCircle2,
                  label: '${plan.items.length} ready',
                  color: AppColors.success,
                ),
                _SummaryChip(
                  icon: LucideIcons.triangleAlert,
                  label: '${plan.skipped} skipped',
                  color: plan.skipped == 0
                      ? AppColors.textSecondary
                      : AppColors.warning,
                ),
                if (plan.newCategories.isNotEmpty)
                  _SummaryChip(
                    icon: LucideIcons.layers,
                    label: '${plan.newCategories.length} new categories',
                    color: AppColors.primary,
                  ),
                if (plan.openingMovements > 0)
                  _SummaryChip(
                    icon: LucideIcons.warehouse,
                    label: '${plan.openingMovements} opening receipts',
                    color: AppColors.info,
                  ),
              ],
            ),
          ),
          if (plan.items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No rows are ready. Check the wiring and the issues below.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 40,
                dataRowMinHeight: 40,
                dataRowMaxHeight: 56,
                columns: const [
                  DataColumn(label: Text('Row')),
                  DataColumn(label: Text('Item')),
                  DataColumn(label: Text('Category')),
                  DataColumn(label: Text('Unit')),
                  DataColumn(label: Text('Qty')),
                  DataColumn(label: Text('Cost')),
                  DataColumn(label: Text('')),
                ],
                rows: [
                  for (final planned in plan.items.take(8))
                    DataRow(
                      cells: [
                        DataCell(Text('${planned.rowNumber}')),
                        DataCell(
                          SizedBox(
                            width: 180,
                            child: Text(
                              planned.item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        DataCell(
                          SizedBox(
                            width: 130,
                            child: Text(
                              planned.categoryName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        DataCell(Text(planned.item.unit.label)),
                        DataCell(
                          Text(
                            planned.openingQuantity > 0
                                ? '${planned.openingQuantity}'
                                : '—',
                          ),
                        ),
                        DataCell(
                          Text(
                            planned.item.unitCost == 0
                                ? '—'
                                : '${currency.isEmpty ? '' : '$currency '}'
                                      '${planned.item.unitCost.toStringAsFixed(2)}',
                          ),
                        ),
                        DataCell(
                          planned.warnings.isEmpty
                              ? const Icon(
                                  LucideIcons.check,
                                  size: 16,
                                  color: AppColors.success,
                                )
                              : Tooltip(
                                  message: planned.warnings.join('\n'),
                                  child: const Icon(
                                    LucideIcons.triangleAlert,
                                    size: 16,
                                    color: AppColors.warning,
                                  ),
                                ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          if (plan.items.length > 8)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                'Showing the first 8 of ${plan.items.length} ready rows.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _IssueList extends StatelessWidget {
  const _IssueList({required this.issues});

  final List<ImportIssue> issues;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.06),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                LucideIcons.circleAlert,
                size: 18,
                color: AppColors.warning,
              ),
              const SizedBox(width: 8),
              Text(
                '${issues.length} row${issues.length == 1 ? '' : 's'} will be skipped',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final issue in issues.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'Row ${issue.rowNumber}: ${issue.message}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          if (issues.length > 6)
            Text(
              '…and ${issues.length - 6} more.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.message,
    required this.color,
    required this.icon,
  });

  final String message;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      color: color.withValues(alpha: 0.07),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultView extends StatelessWidget {
  const _ResultView({
    required this.outcome,
    required this.onDone,
    required this.onAnother,
  });

  final ImportOutcome outcome;
  final VoidCallback onDone;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.packageCheck,
                  size: 40,
                  color: AppColors.success,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Import complete',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${outcome.createdItems} item'
                '${outcome.createdItems == 1 ? '' : 's'} added'
                '${outcome.createdCategories > 0 ? ', ${outcome.createdCategories} new categor${outcome.createdCategories == 1 ? 'y' : 'ies'}' : ''}'
                '${outcome.openingMovements > 0 ? ', ${outcome.openingMovements} opening receipt${outcome.openingMovements == 1 ? '' : 's'}' : ''}.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              if (outcome.skipped > 0) ...[
                const SizedBox(height: 16),
                _IssueList(issues: outcome.issues),
              ],
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onAnother,
                    icon: const Icon(LucideIcons.upload, size: 18),
                    label: const Text('Import another file'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: onDone,
                    icon: const Icon(LucideIcons.check, size: 18),
                    label: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _say(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text(message),
      action: actionLabel == null
          ? null
          : SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
    ),
  );
}
