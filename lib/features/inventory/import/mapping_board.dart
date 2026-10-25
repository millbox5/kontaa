import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../core/theme/app_colors.dart';
import 'import_models.dart';

/// A two-column wiring board: app fields on the left, spreadsheet columns on
/// the right. Drag a column onto a field, or tap both, to connect them.
class ImportMappingBoard extends StatefulWidget {
  const ImportMappingBoard({
    super.key,
    required this.columns,
    required this.mapping,
    required this.onChanged,
    this.enabled = true,
  });

  final List<ImportColumn> columns;
  final ImportMapping mapping;
  final ValueChanged<ImportMapping> onChanged;
  final bool enabled;

  @override
  State<ImportMappingBoard> createState() => _ImportMappingBoardState();
}

class _ImportMappingBoardState extends State<ImportMappingBoard>
    with SingleTickerProviderStateMixin {
  static const double _nodeHeight = 64;
  static const double _nodeGap = 10;

  final GlobalKey _boardKey = GlobalKey();
  final Map<ImportField, GlobalKey> _fieldKeys = {
    for (final field in ImportField.values) field: GlobalKey(),
  };
  final Map<int, GlobalKey> _columnKeys = {};

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  List<_Wire> _wires = const [];
  int? _dragColumn;
  Offset? _dragStartPoint;
  Offset? _dragPoint;
  ImportField? _hoverField;
  int? _selectedColumn;
  bool _anchorScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleAnchors();
  }

  @override
  void didUpdateWidget(covariant ImportMappingBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.columns.length != widget.columns.length ||
        oldWidget.mapping.asMap != widget.mapping.asMap) {
      _scheduleAnchors();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _scheduleAnchors() {
    if (_anchorScheduled) return;
    _anchorScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorScheduled = false;
      if (mounted) _refreshAnchors();
    });
  }

  void _refreshAnchors() {
    final board = _boardKey.currentContext?.findRenderObject() as RenderBox?;
    if (board == null) return;

    final next = <_Wire>[];
    for (final entry in widget.mapping.asMap.entries) {
      final sourceBox =
          _columnKeys[entry.value]?.currentContext?.findRenderObject()
              as RenderBox?;
      final targetBox =
          _fieldKeys[entry.key]?.currentContext?.findRenderObject()
              as RenderBox?;
      if (sourceBox == null || targetBox == null) continue;
      next.add(
        _Wire(
          field: entry.key,
          start: board.globalToLocal(
            sourceBox.localToGlobal(
              Offset(sourceBox.size.width, sourceBox.size.height / 2),
            ),
          ),
          end: board.globalToLocal(
            targetBox.localToGlobal(Offset(0, targetBox.size.height / 2)),
          ),
        ),
      );
    }
    if (_sameWires(next, _wires)) return;
    setState(() => _wires = next);
  }

  static bool _sameWires(List<_Wire> a, List<_Wire> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].field != b[i].field ||
          a[i].start != b[i].start ||
          a[i].end != b[i].end) {
        return false;
      }
    }
    return true;
  }

  Offset? _toBoard(Offset global) {
    final board = _boardKey.currentContext?.findRenderObject() as RenderBox?;
    if (board == null) return null;
    return board.globalToLocal(global);
  }

  ImportField? _fieldAt(Offset point) {
    for (final entry in _fieldKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) continue;
      final origin = box.localToGlobal(Offset.zero);
      final board = _boardKey.currentContext?.findRenderObject() as RenderBox?;
      if (board == null) continue;
      final local = board.globalToLocal(origin);
      final rect = local & box.size;
      if (rect.contains(point)) return entry.key;
    }
    return null;
  }

  void _connect(int column, ImportField field) {
    if (!widget.enabled) return;
    widget.onChanged(widget.mapping.withField(field, column));
    setState(() {
      _selectedColumn = null;
      _dragColumn = null;
      _dragStartPoint = null;
      _dragPoint = null;
      _hoverField = null;
    });
  }

  void _startDrag(int column, Offset global) {
    if (!widget.enabled) return;
    setState(() {
      _dragColumn = column;
      _dragStartPoint = _columnAnchor(column);
      _dragPoint = _toBoard(global);
      _selectedColumn = null;
      _hoverField = null;
    });
  }

  Offset? _columnAnchor(int column) {
    final board = _boardKey.currentContext?.findRenderObject() as RenderBox?;
    final box =
        _columnKeys[column]?.currentContext?.findRenderObject() as RenderBox?;
    if (board == null || box == null) return null;
    return board.globalToLocal(
      box.localToGlobal(Offset(box.size.width, box.size.height / 2)),
    );
  }

  void _updateDrag(Offset global) {
    if (_dragColumn == null) return;
    final point = _toBoard(global);
    setState(() {
      _dragPoint = point;
      _hoverField = point == null ? null : _fieldAt(point);
    });
  }

  void _endDrag(Offset global) {
    if (_dragColumn == null) return;
    final point = _toBoard(global);
    final field = point == null ? null : _fieldAt(point);
    if (field != null) {
      _connect(_dragColumn!, field);
      return;
    }
    setState(() {
      _dragColumn = null;
      _dragStartPoint = null;
      _dragPoint = null;
      _hoverField = null;
    });
  }

  void _tapColumn(int column) {
    if (!widget.enabled) return;
    setState(() {
      _selectedColumn = _selectedColumn == column ? null : column;
    });
  }

  void _tapField(ImportField field) {
    if (!widget.enabled) return;
    if (_selectedColumn != null) {
      _connect(_selectedColumn!, field);
    }
  }

  void _clearField(ImportField field) {
    if (!widget.enabled) return;
    widget.onChanged(widget.mapping.withField(field, null));
  }

  @override
  Widget build(BuildContext context) {
    for (var i = 0; i < widget.columns.length; i++) {
      _columnKeys.putIfAbsent(i, GlobalKey.new);
    }
    _columnKeys.removeWhere((index, _) => index >= widget.columns.length);
    _scheduleAnchors();

    final rows = math.max(ImportField.values.length, widget.columns.length);
    final height = rows * (_nodeHeight + _nodeGap) + 2;

    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = math.max(72.0, constraints.maxWidth * 0.16);
        return SizedBox(
          key: _boardKey,
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) => CustomPaint(
                      painter: _WirePainter(
                        wires: _wires,
                        phase: _pulse.value,
                        dragStart: _dragStartPoint,
                        dragEnd: _dragPoint,
                        primary: AppColors.primary,
                        accent: AppColors.accent,
                        onSurface: AppColors.surface,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Column(
                        children: [
                          for (final field in ImportField.values)
                            Expanded(
                              key: _fieldKeys[field],
                              child: Align(
                                alignment: Alignment.center,
                                child: _TargetNode(
                                  field: field,
                                  mappedColumn: widget.mapping.columnFor(field),
                                  columnName: _columnName(
                                    widget.mapping.columnFor(field),
                                  ),
                                  highlighted: _hoverField == field,
                                  selected: _selectedColumn != null,
                                  enabled: widget.enabled,
                                  height: _nodeHeight,
                                  onTap: () => _tapField(field),
                                  onClear: () => _clearField(field),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SizedBox(width: gap),
                    Expanded(
                      flex: 5,
                      child: Column(
                        children: [
                          for (var i = 0; i < widget.columns.length; i++)
                            Expanded(
                              child: Align(
                                alignment: Alignment.center,
                                child: _SourceNode(
                                  key: _columnKeys[i],
                                  column: widget.columns[i],
                                  mappedField: widget.mapping.fieldFor(i),
                                  selected: _selectedColumn == i,
                                  dragging: _dragColumn == i,
                                  enabled: widget.enabled,
                                  height: _nodeHeight,
                                  onTap: () => _tapColumn(i),
                                  onPanStart: (details) =>
                                      _startDrag(i, details.globalPosition),
                                  onPanUpdate: (details) =>
                                      _updateDrag(details.globalPosition),
                                  onPanEnd: (details) =>
                                      _endDrag(details.globalPosition),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String? _columnName(int? index) {
    if (index == null || index < 0 || index >= widget.columns.length) {
      return null;
    }
    return widget.columns[index].name;
  }
}

class _TargetNode extends StatelessWidget {
  const _TargetNode({
    required this.field,
    required this.mappedColumn,
    required this.columnName,
    required this.highlighted,
    required this.selected,
    required this.enabled,
    required this.height,
    required this.onTap,
    required this.onClear,
  });

  final ImportField field;
  final int? mappedColumn;
  final String? columnName;
  final bool highlighted;
  final bool selected;
  final bool enabled;
  final double height;
  final VoidCallback onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mapped = mappedColumn != null;
    final accent = highlighted
        ? AppColors.accent
        : mapped
        ? AppColors.success
        : selected
        ? AppColors.primary
        : AppColors.border;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: highlighted
                ? AppColors.accent.withValues(alpha: 0.08)
                : AppColors.surface,
            border: Border.all(color: accent, width: mapped ? 1.5 : 1),
            borderRadius: BorderRadius.zero,
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.35),
                      blurRadius: 16,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                color: (mapped ? AppColors.success : AppColors.primary)
                    .withValues(alpha: 0.1),
                child: Icon(
                  _iconFor(field),
                  size: 16,
                  color: mapped ? AppColors.success : AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            field.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (field.required) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            color: AppColors.primary.withValues(alpha: 0.1),
                            child: Text(
                              'Required',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: AppColors.primary,
                                fontSize: 9,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      columnName == null ? field.hint : 'Wired to $columnName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mapped
                            ? AppColors.success
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (mapped && enabled)
                IconButton(
                  tooltip: 'Disconnect ${field.label}',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.unlink, size: 15),
                  onPressed: onClear,
                ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _iconFor(ImportField field) => switch (field) {
    ImportField.name => LucideIcons.package,
    ImportField.code => LucideIcons.hash,
    ImportField.category => LucideIcons.layers,
    ImportField.unit => LucideIcons.ruler,
    ImportField.barcode => LucideIcons.scanBarcode,
    ImportField.supplier => LucideIcons.truck,
    ImportField.reorderLevel => LucideIcons.triangleAlert,
    ImportField.reorderQuantity => LucideIcons.shoppingCart,
    ImportField.unitCost => LucideIcons.wallet,
    ImportField.description => LucideIcons.fileText,
    ImportField.openingQuantity => LucideIcons.warehouse,
  };
}

class _SourceNode extends StatelessWidget {
  const _SourceNode({
    super.key,
    required this.column,
    required this.mappedField,
    required this.selected,
    required this.dragging,
    required this.enabled,
    required this.height,
    required this.onTap,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
  });

  final ImportColumn column;
  final ImportField? mappedField;
  final bool selected;
  final bool dragging;
  final bool enabled;
  final double height;
  final VoidCallback onTap;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mapped = mappedField != null;
    final active = selected || dragging;

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.grab : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onPanStart: enabled ? onPanStart : null,
        onPanUpdate: enabled ? onPanUpdate : null,
        onPanEnd: enabled ? onPanEnd : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary.withValues(alpha: 0.06)
                : AppColors.surface,
            border: Border.all(
              color: active
                  ? AppColors.primary
                  : mapped
                  ? AppColors.success
                  : AppColors.border,
              width: active ? 1.6 : 1,
            ),
            borderRadius: BorderRadius.zero,
            boxShadow: active
                ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.22),
                      blurRadius: 16,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                color: AppColors.surfaceAlt,
                child: const Icon(
                  LucideIcons.table2,
                  size: 15,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      column.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      mapped
                          ? 'Feeds ${mappedField!.label}'
                          : column.sample.isEmpty
                          ? 'Drag me to a field'
                          : 'e.g. ${column.sample}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mapped
                            ? AppColors.success
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                active ? LucideIcons.move : LucideIcons.gripVertical,
                size: 16,
                color: active ? AppColors.primary : AppColors.textDisabled,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Wire {
  const _Wire({required this.field, required this.start, required this.end});

  final ImportField field;
  final Offset start;
  final Offset end;
}

class _WirePainter extends CustomPainter {
  const _WirePainter({
    required this.wires,
    required this.phase,
    required this.primary,
    required this.accent,
    required this.onSurface,
    this.dragStart,
    this.dragEnd,
  });

  final List<_Wire> wires;
  final double phase;
  final Offset? dragStart;
  final Offset? dragEnd;
  final Color primary;
  final Color accent;
  final Color onSurface;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < wires.length; i++) {
      _paintWire(
        canvas,
        _path(wires[i].start, wires[i].end),
        color: primary,
        progress: (phase + i * 0.19) % 1,
      );
    }

    if (dragStart != null && dragEnd != null) {
      _paintWire(
        canvas,
        _path(dragStart!, dragEnd!),
        color: accent,
        progress: phase,
        preview: true,
      );
    }
  }

  Path _path(Offset start, Offset end) {
    final dx = math.max(
      42.0,
      math.min(180.0, (end.dx - start.dx).abs() * 0.55),
    );
    return Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(start.dx + dx, start.dy, end.dx - dx, end.dy, end.dx, end.dy);
  }

  void _paintWire(
    Canvas canvas,
    Path path, {
    required Color color,
    required double progress,
    bool preview = false,
  }) {
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = preview ? 1.8 : 2.4
      ..color = color.withValues(alpha: preview ? 0.35 : 0.22);
    canvas.drawPath(path, base);

    if (preview) {
      final metrics = path.computeMetrics();
      final metric = metrics.isEmpty ? null : metrics.first;
      if (metric != null) {
        final head = metric.getTangentForOffset(metric.length * progress);
        if (head != null) {
          _dot(canvas, head.position, color, 4.5);
        }
      }
      return;
    }

    final metrics = path.computeMetrics();
    final metric = metrics.isEmpty ? null : metrics.first;
    if (metric == null || metric.length <= 1) return;
    final head = metric.length * progress;
    final tail = math.max(0.0, head - metric.length * 0.16);
    final segment = metric.extractPath(tail, head);

    canvas.drawPath(
      segment,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 5
        ..color = color.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawPath(
      segment,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.6
        ..color = color.withValues(alpha: 0.92),
    );

    final point = metric.getTangentForOffset(head)?.position;
    if (point != null) {
      _dot(canvas, point, color, 4.2);
    }
  }

  void _dot(Canvas canvas, Offset point, Color color, double radius) {
    canvas.drawCircle(
      point,
      radius * 2.4,
      Paint()
        ..color = color.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(point, radius, Paint()..color = color);
    canvas.drawCircle(
      point,
      radius * 0.42,
      Paint()..color = onSurface.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant _WirePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.wires != wires ||
      oldDelegate.dragStart != dragStart ||
      oldDelegate.dragEnd != dragEnd;
}
