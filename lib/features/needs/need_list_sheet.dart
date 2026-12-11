import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/core/utils/saved_files.dart';
import 'package:kontaa/features/common/file_view_pages.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/needs/need_list_draft.dart';
import 'package:kontaa/features/needs/need_list_providers.dart';
import 'package:kontaa/features/requisitions/requisitions_screen.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/documents/need_list_document.dart';
import 'package:kontaa/services/documents/requisition_form.dart';
import 'package:kontaa/services/documents/requisition_form_pdf.dart';
import 'package:printing/printing.dart';

/// Opens the need-list builder.
///
/// Reached from the requisitions board and from the low-stock report: both want
/// the same printed document, only arriving with a different starting point.
Future<void> openNeedListSheet(
  BuildContext context,
  WidgetRef ref, {
  String purpose = '',
}) async {
  final options = await ref.read(needListOptionsProvider.future);
  final session = ref.read(sessionProvider);
  if (!context.mounted) return;

  if (options.all.isEmpty) {
    _notify(context, 'Add items under Inventory before printing a need list.');
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _NeedListSheet(
      options: options,
      department: session.user?.department ?? '',
      preparedBy: session.user?.fullName ?? '',
      purpose: purpose,
    ),
  );
}

void _notify(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

class _NeedListSheet extends ConsumerStatefulWidget {
  const _NeedListSheet({
    required this.options,
    required this.department,
    required this.preparedBy,
    required this.purpose,
  });

  final NeedListOptions options;
  final String department;
  final String preparedBy;
  final String purpose;

  @override
  ConsumerState<_NeedListSheet> createState() => _NeedListSheetState();
}

class _NeedListSheetState extends ConsumerState<_NeedListSheet> {
  /// The list being built: item id -> quantity asked for.
  late final Map<String, int> _quantities = {
    // Everything at or below its reorder level starts on the list.
    for (final candidate in widget.options.short)
      candidate.itemId: candidate.suggestedQuantity,
  };

  late final _department = TextEditingController(text: widget.department);
  late final _preparedBy = TextEditingController(text: widget.preparedBy);
  late final _purpose = TextEditingController(text: widget.purpose);

  String _term = '';
  bool _busy = false;

  /// Which paper form to print: the main-store consumables form or the
  /// kitchen food requisition form.
  RequisitionFormVariant _variant = RequisitionFormVariant.consumables;

  /// One builder for the whole session so the fonts load once, not per print.
  final RequisitionFormPdf _pdf = RequisitionFormPdf();

  /// The list printed on the school's requisition form. The preparer's own
  /// signature goes on it when the signed-in person is the one preparing it.
  Future<Uint8List> _build(NeedListDocument document) async {
    final data = await ref.read(appDataProvider.future);
    final me = ref.read(sessionProvider).user;
    final user = me == null ? null : await data.users.findById(me.id);
    final preparer =
        user != null &&
            user.fullName.trim().toLowerCase() ==
                document.preparedBy.trim().toLowerCase()
        ? user
        : null;
    return _pdf.build(
      RequisitionForm.fromNeedList(document, preparer: preparer),
      variant: _variant,
    );
  }

  @override
  void dispose() {
    _department.dispose();
    _preparedBy.dispose();
    _purpose.dispose();
    super.dispose();
  }

  List<NeedListCandidate> get _rows => [
    for (final id in _quantities.keys) ?widget.options.byId(id),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canDraft = ref.watch(sessionProvider).can('requisitions.create');

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.92,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('List of needed items', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Print it on school letterhead, or save it as a requisition '
              'the store can approve.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  Text('Form type', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  SegmentedButton<RequisitionFormVariant>(
                    segments: const [
                      ButtonSegment(
                        value: RequisitionFormVariant.consumables,
                        icon: Icon(Icons.inventory_2_outlined, size: 18),
                        label: Text('Consumables'),
                      ),
                      ButtonSegment(
                        value: RequisitionFormVariant.food,
                        icon: Icon(Icons.restaurant_outlined, size: 18),
                        label: Text('Food (kitchen)'),
                      ),
                    ],
                    selected: {_variant},
                    showSelectedIcon: false,
                    onSelectionChanged: (selection) =>
                        setState(() => _variant = selection.first),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _department,
                    decoration: const InputDecoration(labelText: 'Department'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _preparedBy,
                    decoration: const InputDecoration(labelText: 'Prepared by'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _purpose,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Why these are needed',
                    ),
                  ),
                  const SizedBox(height: 20),
                  _ItemsEditor(
                    rows: _rows,
                    quantities: _quantities,
                    onChanged: (itemId, quantity) =>
                        setState(() => _quantities[itemId] = quantity),
                    onRemoved: (itemId) =>
                        setState(() => _quantities.remove(itemId)),
                  ),
                  const SizedBox(height: 20),
                  _AddItemSearch(
                    options: widget.options,
                    selectedIds: _quantities.keys.toSet(),
                    term: _term,
                    onSearch: (value) => setState(() => _term = value),
                    onPick: (candidate) => setState(() {
                      _quantities[candidate.itemId] =
                          candidate.suggestedQuantity;
                      _term = '';
                    }),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _preview,
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('Preview'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _saveFile,
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Save PDF'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _share,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
            if (canDraft) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _busy ? null : _saveDraft,
                icon: const Icon(Icons.playlist_add_check),
                label: const Text('Save as draft requisition'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  /// Assembles the document, or reports why it could not be assembled.
  Future<NeedListDocument?> _document({String? documentNo}) async {
    final data = await ref.read(appDataProvider.future);
    final school = await data.school.current();
    if (school == null) {
      _say('Finish the school setup before printing a list.');
      return null;
    }

    final lines = [
      for (final candidate in _rows)
        candidate.line(_quantities[candidate.itemId] ?? 0),
    ];
    if (lines.isEmpty) {
      _say('The list is empty — add at least one item.');
      return null;
    }

    final install = await data.school.installIdentity();
    final store = await data.stores.defaultStore();

    return NeedListDocument(
      school: school,
      // A saved requisition and its printed list share one reference.
      documentNo: documentNo ?? await data.requisitions.nextCode(),
      preparedAt: DateTime.now(),
      lines: lines,
      department: _department.text.trim(),
      purpose: _purpose.text.trim(),
      preparedBy: _preparedBy.text.trim(),
      storeName: store?.name ?? '',
      machineLabel:
          '${Platform.localHostname} · ${_shorten(install.machineId)}',
    );
  }

  Future<void> _guard(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview() => _guard(() async {
    final document = await _document();
    if (document == null || !mounted) return;

    if (!await _canPreview()) {
      if (mounted) {
        _say(
          'PDF preview is not available in this build. Use Save PDF instead.',
        );
      }
      return;
    }

    final Uint8List bytes;
    try {
      bytes = await _build(document);
    } on Object catch (error, stack) {
      AppLogger.error(
        'Need list PDF preview failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) _say('Could not build the PDF: $error');
      return;
    }
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PdfViewPage(
          title: document.documentNo,
          bytes: bytes,
          fileName: _fileName(document),
        ),
      ),
    );
  });

  /// The printing plugin rasterizes the PDF for the preview. A build that
  /// shipped without it (or a web build without pdf.js) cannot show pages, so
  /// say that plainly instead of leaving an endless spinner.
  Future<bool> _canPreview() async {
    try {
      return (await Printing.info()).canRaster;
    } on Object catch (error) {
      AppLogger.warning('PDF preview is unavailable: $error');
      return false;
    }
  }

  Future<void> _saveFile() => _guard(() async {
    final document = await _document();
    if (document == null || !mounted) return;

    final path = await withBusyOverlay(context, () async {
      final bytes = await _build(document);
      final directory = await appFilesDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}${_fileName(document)}',
      );
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    }, message: 'Saving PDF…');

    if (!mounted) return;
    _say(
      'Saved to $path',
      actionLabel: 'Show file',
      onAction: () => revealSavedFile(path),
    );
  });

  Future<void> _share() => _guard(() async {
    final document = await _document();
    if (document == null || !mounted) return;

    final bytes = await withBusyOverlay(
      context,
      () => _build(document),
      message: 'Building PDF…',
    );
    if (!mounted) return;
    await Printing.sharePdf(bytes: bytes, filename: _fileName(document));
  });

  Future<void> _saveDraft() => _guard(() async {
    if (!ensureLicenceWritable(context, ref)) return;

    final data = await ref.read(appDataProvider.future);
    final code = await data.requisitions.nextCode();
    final document = await _document(documentNo: code);
    if (document == null || !mounted) return;

    final requisition = await withBusyOverlay(
      context,
      () => saveNeedListDraft(
        data,
        code: document.documentNo,
        rows: _rows,
        quantities: _quantities,
        department: document.department,
        purpose: document.purpose,
        requestedBy: ref.read(sessionProvider).user?.id ?? '',
      ),
      message: 'Saving requisition…',
    );

    ref.invalidate(requisitionBoardProvider);
    if (!mounted) return;
    Navigator.of(context).pop();
    _notify(context, '${requisition.code} saved as a draft requisition.');
  });

  String _fileName(NeedListDocument document) {
    final prefix = _variant == RequisitionFormVariant.food
        ? 'food-requisition'
        : 'need-list';
    final ref = document.documentNo.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
    return '$prefix-$ref.pdf';
  }

  String _shorten(String value) =>
      value.length <= 8 ? value : value.substring(0, 8);

  void _say(
    String message, {
    String? actionLabel,
    Future<void> Function()? onAction,
  }) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        action: actionLabel == null || onAction == null
            ? null
            : SnackBarAction(label: actionLabel, onPressed: () => onAction()),
      ),
    );
  }
}

/// The rows already on the list, each with its own quantity.
class _ItemsEditor extends StatelessWidget {
  const _ItemsEditor({
    required this.rows,
    required this.quantities,
    required this.onChanged,
    required this.onRemoved,
  });

  final List<NeedListCandidate> rows;
  final Map<String, int> quantities;
  final void Function(String itemId, int quantity) onChanged;
  final void Function(String itemId) onRemoved;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (rows.isEmpty) {
      return Text(
        'Nothing on the list yet — add an item below.',
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('On the list (${rows.length})', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        for (final row in rows)
          _ItemRow(
            candidate: row,
            quantity: quantities[row.itemId] ?? row.suggestedQuantity,
            onChanged: (quantity) => onChanged(row.itemId, quantity),
            onRemoved: () => onRemoved(row.itemId),
          ),
      ],
    );
  }
}

class _ItemRow extends StatefulWidget {
  const _ItemRow({
    required this.candidate,
    required this.quantity,
    required this.onChanged,
    required this.onRemoved,
  });

  final NeedListCandidate candidate;
  final int quantity;
  final ValueChanged<int> onChanged;
  final VoidCallback onRemoved;

  @override
  State<_ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<_ItemRow> {
  late final _controller = TextEditingController(text: '${widget.quantity}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _value => int.tryParse(_controller.text.trim()) ?? 1;

  void _set(int value) {
    final quantity = value < 1 ? 1 : value;
    _controller.text = '$quantity';
    widget.onChanged(quantity);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final candidate = widget.candidate;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(candidate.itemName, style: theme.textTheme.bodyMedium),
                Text(
                  '${candidate.itemCode} · on hand ${candidate.onHand}'
                  '${candidate.reorderLevel > 0 ? ' · reorder at ${candidate.reorderLevel}' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: candidate.isShort ? AppColors.warning : null,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Less',
            onPressed: () => _set(_value - 1),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          SizedBox(
            width: 56,
            child: TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              onChanged: (value) {
                final parsed = int.tryParse(value.trim());
                if (parsed != null && parsed >= 1) widget.onChanged(parsed);
              },
            ),
          ),
          IconButton(
            tooltip: 'More',
            onPressed: () => _set(_value + 1),
            icon: const Icon(Icons.add_circle_outline),
          ),
          IconButton(
            tooltip: 'Take off the list',
            onPressed: widget.onRemoved,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// Search over the items that are not already on the list, with a category
/// filter so a long catalogue is easy to narrow down.
class _AddItemSearch extends StatefulWidget {
  const _AddItemSearch({
    required this.options,
    required this.selectedIds,
    required this.term,
    required this.onSearch,
    required this.onPick,
  });

  final NeedListOptions options;
  final Set<String> selectedIds;
  final String term;
  final ValueChanged<String> onSearch;
  final ValueChanged<NeedListCandidate> onPick;

  @override
  State<_AddItemSearch> createState() => _AddItemSearchState();
}

class _AddItemSearchState extends State<_AddItemSearch> {
  /// null = every category.
  String? _category;

  /// How many matches to show before asking the searcher to narrow down.
  static const int _cap = 40;

  List<String> get _categories {
    final names = <String>{
      for (final candidate in widget.options.others)
        if (candidate.category.trim().isNotEmpty) candidate.category.trim(),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = widget.term.trim().toLowerCase();
    final categories = _categories;
    // Drop a category chip that no longer has any pickable item.
    if (_category != null && !categories.contains(_category)) _category = null;

    final matches = <NeedListCandidate>[
      for (final candidate in widget.options.others)
        if (!widget.selectedIds.contains(candidate.itemId) &&
            (_category == null || candidate.category.trim() == _category) &&
            (needle.isEmpty ||
                candidate.itemName.toLowerCase().contains(needle) ||
                candidate.itemCode.toLowerCase().contains(needle) ||
                candidate.category.toLowerCase().contains(needle)))
          candidate,
    ];
    final shown = matches.take(_cap).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Add item', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        TextField(
          onChanged: widget.onSearch,
          decoration: const InputDecoration(
            hintText: 'Search by name, code or category',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        if (categories.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _category == null,
                  onSelected: (_) => setState(() => _category = null),
                ),
                for (final name in categories) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(name),
                    selected: _category == name,
                    onSelected: (_) => setState(
                      () => _category = _category == name ? null : name,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              needle.isNotEmpty || _category != null
                  ? 'No item matches this search.'
                  : 'Every item is already on the list.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final candidate in shown)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(candidate.itemName),
            subtitle: Text(
              [
                candidate.itemCode,
                if (candidate.category.trim().isNotEmpty) candidate.category,
                'on hand ${candidate.onHand}',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.add),
            onTap: () => widget.onPick(candidate),
          ),
        if (matches.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '${matches.length - shown.length} more — keep typing or pick a '
              'category to narrow down.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}
