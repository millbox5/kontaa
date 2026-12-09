import 'dart:typed_data';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/features/common/file_view_pages.dart';
import 'package:kontaa/services/documents/requisition_form.dart';
import 'package:kontaa/services/documents/requisition_form_pdf.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/domain/requisition_workflow.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/needs/need_list_sheet.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/sync_controller.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';

/// The tabs of the requisitions board.
enum BoardTab {
  toApprove('Waiting on me', LucideIcons.signature),
  ready('Ready to issue', LucideIcons.packageCheck),
  mine('My requests', LucideIcons.user),
  all('All', LucideIcons.list);

  const BoardTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

final requisitionServiceProvider = FutureProvider<RequisitionService>((
  ref,
) async {
  return RequisitionService(await ref.watch(appDataProvider.future));
});

final requisitionSearchProvider = StateProvider<String>((ref) => '');
final requisitionTabProvider = StateProvider<BoardTab?>((ref) => null);

/// Whether the signed-in user approves for any department.
final isDepartmentApproverProvider = FutureProvider<bool>((ref) async {
  ref.watch(dataVersionProvider);
  final me = ref.watch(sessionProvider).user?.id;
  if (me == null) return false;
  final data = await ref.watch(appDataProvider.future);
  return (await data.departments.approvers.departmentsFor(me)).isNotEmpty;
});

/// The tabs this user can use, in order.
final boardTabsProvider = Provider<List<BoardTab>>((ref) {
  final session = ref.watch(sessionProvider);
  final approver = ref.watch(isDepartmentApproverProvider).value ?? false;
  return [
    if (approver ||
        session.can('requisitions.approve') ||
        session.can('requisitions.override'))
      BoardTab.toApprove,
    if (session.can('requisitions.fulfil')) BoardTab.ready,
    if (session.can('requisitions.create')) BoardTab.mine,
    if (session.can('requisitions.view')) BoardTab.all,
  ];
});

/// Rows for one tab. Kept as a family so the counts and the list share it.
final requisitionBoardProvider =
    FutureProvider.family<List<Map<String, Object?>>, BoardTab>((
      ref,
      tab,
    ) async {
      ref.watch(dataVersionProvider);
      final data = await ref.watch(appDataProvider.future);
      final session = ref.watch(sessionProvider);
      final me = session.user?.id ?? '';
      final search = ref.watch(requisitionSearchProvider);
      switch (tab) {
        case BoardTab.toApprove:
          if (session.can('requisitions.override')) {
            // Administrators see every request still waiting, so they can
            // step in.
            final rows = await data.requisitions.board(search: search);
            return [
              for (final row in rows)
                if (row['status'] == 'submitted') row,
            ];
          }
          return data.requisitions.board(
            waitingOn: me,
            legacyApprover: session.can('requisitions.approve'),
            search: search,
          );
        case BoardTab.ready:
          return data.requisitions.board(readyOnly: true, search: search);
        case BoardTab.mine:
          return data.requisitions.board(requestedBy: me, search: search);
        case BoardTab.all:
          return data.requisitions.board(search: search);
      }
    });

final requisitionItemsProvider = FutureProvider<List<Item>>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.items.active();
});

class RequisitionsScreen extends ConsumerWidget {
  const RequisitionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final tabs = ref.watch(boardTabsProvider);
    if (tabs.isEmpty) {
      return const EmptyState(
        illustration: Illustrations.requisitions,
        title: 'No access to requisitions',
        message: 'Ask an administrator for access.',
      );
    }
    final picked = ref.watch(requisitionTabProvider);
    final tab = picked != null && tabs.contains(picked) ? picked : tabs.first;
    final rows = ref.watch(requisitionBoardProvider(tab));
    final canCreate = session.can('requisitions.create');
    final canExport = session.can('reports.export');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (value) =>
                      ref.read(requisitionSearchProvider.notifier).state =
                          value,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(LucideIcons.search, size: 18),
                    hintText: 'Search by number, person or department',
                  ),
                ),
              ),
              if (canExport) ...[
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Need list',
                  onPressed: () => openNeedListSheet(context, ref),
                  icon: const Icon(LucideIcons.clipboardList),
                ),
              ],
              if (canCreate) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _raise(context, ref),
                  icon: const Icon(LucideIcons.plus),
                  label: const Text('New request'),
                ),
              ],
            ],
          ),
        ),
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            children: [
              for (final t in tabs) ...[
                _TabChip(
                  tab: t,
                  selected: t == tab,
                  onTap: () =>
                      ref.read(requisitionTabProvider.notifier).state = t,
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: rows,
            onRetry: () => ref.invalidate(requisitionBoardProvider(tab)),
            builder: (list) => list.isEmpty
                ? EmptyState(
                    illustration: Illustrations.requisitions,
                    title: switch (tab) {
                      BoardTab.toApprove => 'Nothing waiting for you',
                      BoardTab.ready => 'Nothing to issue',
                      BoardTab.mine => 'You have not asked for anything yet',
                      BoardTab.all => 'No requisitions yet',
                    },
                    message: switch (tab) {
                      BoardTab.toApprove =>
                        'Requests for your department\'s items appear here.',
                      BoardTab.ready =>
                        'Requests appear here once every approver has signed.',
                      BoardTab.mine =>
                        'Tap New request to ask the store for items.',
                      BoardTab.all =>
                        'Staff raise requests here; approvers sign them; the '
                            'store issues them.',
                    },
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: list.length,
                    itemBuilder: (context, index) => _RequisitionCard(
                      row: list[index],
                      onTap: () => openRequisitionDetails(
                        context,
                        ref,
                        list[index]['id'].toString(),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _raise(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final items = await ref.read(requisitionItemsProvider.future);
    if (!context.mounted) return;
    if (items.isEmpty) {
      _say(context, 'There are no items to ask for yet.');
      return;
    }
    final data = await ref.read(appDataProvider.future);
    final categories = await data.categories.active();
    final categoryNames = {for (final c in categories) c.id: c.name};
    if (!context.mounted) return;
    final draft = await showModalBottomSheet<_RequestDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _RequestSheet(items: items, categoryNames: categoryNames),
    );
    if (draft == null || !context.mounted) return;

    final session = ref.read(sessionProvider);
    try {
      final created = await withBusyOverlay(context, () async {
        final service = await ref.read(requisitionServiceProvider.future);
        return service.raise(
          requesterId: session.user?.id ?? '',
          lines: draft.lines,
          purpose: draft.purpose,
          requesterDepartment: session.user?.department ?? '',
        );
      }, message: 'Sending request…');
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refreshBoard(ref);
      if (context.mounted) {
        _say(
          context,
          created.length == 1
              ? '${created.first.code} sent for approval.'
              : '${created.length} requests sent, one per department.',
        );
      }
    } on RequisitionException catch (error) {
      if (context.mounted) _say(context, error.message);
    }
  }
}

void _refreshBoard(WidgetRef ref) {
  ref.invalidate(requisitionBoardProvider);
  ref.invalidate(notificationsProvider);
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

class _TabChip extends ConsumerWidget {
  const _TabChip({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final BoardTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = switch (tab) {
      BoardTab.toApprove ||
      BoardTab.ready => ref.watch(requisitionBoardProvider(tab)).value?.length,
      _ => null,
    };
    return ChoiceChip(
      avatar: Icon(tab.icon, size: 16),
      label: Text(
        count == null || count == 0 ? tab.label : '${tab.label} ($count)',
      ),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
    );
  }
}

class _RequisitionCard extends StatelessWidget {
  const _RequisitionCard({required this.row, required this.onTap});

  final Map<String, Object?> row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = RequisitionStatus.fromStorage(
      row['status']?.toString() ?? '',
    );
    final approvers = _approverIds(row);
    final given = _asInt(row['approvals_given']);
    final needed = _needed(approvers.length, _asInt(row['approvals_required']));
    final requested = _asInt(row['total_requested']);
    final issued = _asInt(row['total_issued']);
    final lines = _asInt(row['line_count']);

    final progress = switch (status) {
      RequisitionStatus.submitted when approvers.isNotEmpty =>
        'Signed $given of $needed',
      RequisitionStatus.approved when issued > 0 =>
        'Issued $issued of $requested',
      _ => '',
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        row['code']?.toString() ?? '',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _StatusBadge(status: status),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    row['requester_name']?.toString() ?? 'Unknown',
                    if ((row['department']?.toString() ?? '').isNotEmpty)
                      row['department'].toString(),
                    '$lines item${lines == 1 ? '' : 's'}',
                    formatStamp(_asDate(row['requested_at'])),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                if (progress.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        status == RequisitionStatus.submitted
                            ? LucideIcons.signature
                            : LucideIcons.packageOpen,
                        size: 14,
                        color: AppColors.info,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        progress,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: AppColors.info,
                        ),
                      ),
                      if (status == RequisitionStatus.submitted &&
                          needed > 0) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: (given / needed).clamp(0, 1).toDouble(),
                            minHeight: 4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<String> _approverIds(Map<String, Object?> row) {
  final raw = row['approver_ids'];
  if (raw is! String || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    return decoded is List ? decoded.map((e) => e.toString()).toList() : [];
  } on FormatException {
    return const [];
  }
}

int _needed(int approvers, int wanted) {
  if (approvers == 0) return 0;
  return wanted <= 0 ? approvers : wanted.clamp(1, approvers);
}

// ---------------------------------------------------------------------------
// Details and actions
// ---------------------------------------------------------------------------

/// Opens a requisition with everything recorded against it and the actions
/// the signed-in user may take.
Future<void> openRequisitionDetails(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  final _Loaded loaded;
  try {
    loaded = await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final rows = await data.requisitions.board(search: null, limit: 100000);
      final row = rows.firstWhere((r) => r['id'] == id);
      final requisition = (await data.requisitions.withLines(id))!;
      final names = <String, String>{};
      for (final userId in requisition.approverIds) {
        final user = await data.users.findById(userId);
        names[userId] = user?.fullName ?? 'Unknown approver';
      }
      return _Loaded(
        row: row,
        requisition: requisition,
        lines: await data.requisitions.lineDetails(id),
        approvals: await data.requisitions.approvals.detailed(id),
        approverNames: names,
      );
    }, message: 'Loading requisition…');
  } on Object {
    if (context.mounted) _say(context, 'Could not load this requisition.');
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _DetailWithActions(loaded: loaded),
  );
}

class _Loaded {
  const _Loaded({
    required this.row,
    required this.requisition,
    required this.lines,
    required this.approvals,
    required this.approverNames,
  });

  final Map<String, Object?> row;
  final Requisition requisition;
  final List<Map<String, Object?>> lines;
  final List<Map<String, Object?>> approvals;
  final Map<String, String> approverNames;
}

class _DetailWithActions extends ConsumerWidget {
  const _DetailWithActions({required this.loaded});

  final _Loaded loaded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final me = session.user?.id ?? '';
    final r = loaded.requisition;
    final canOverride = session.can('requisitions.override');
    final canDecide = RequisitionWorkflow.canDecide(
      r,
      userId: me,
      canOverride: canOverride,
      canApproveLegacy: session.can('requisitions.approve'),
    );
    final alreadyDecided = loaded.approvals.any(
      (a) => a['approver_id'] == me && (a['superseded'] as num? ?? 0) == 0,
    );
    final isApprover = r.approverIds.contains(me) || !r.usesApprovalChain;
    final canIssue =
        session.can('requisitions.fulfil') &&
        (r.status == RequisitionStatus.approved ||
            (r.status == RequisitionStatus.submitted &&
                session.can('requisitions.bypass')));
    final canCancel =
        r.requestedBy == me &&
        (r.status == RequisitionStatus.draft ||
            r.status == RequisitionStatus.submitted);

    final actions = <Widget>[
      if (canDecide && isApprover && !alreadyDecided) ...[
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: AppColors.success),
          onPressed: () => _approve(context, ref),
          icon: const Icon(LucideIcons.check, size: 16),
          label: const Text('Approve'),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
          onPressed: () => _reject(context, ref),
          icon: const Icon(LucideIcons.x, size: 16),
          label: const Text('Reject'),
        ),
      ],
      if (canDecide && canOverride && r.usesApprovalChain)
        OutlinedButton.icon(
          onPressed: () => _override(context, ref),
          icon: const Icon(LucideIcons.shieldCheck, size: 16),
          label: const Text('Approve for everyone'),
        ),
      if (canIssue)
        FilledButton.icon(
          onPressed: () => _issue(context, ref),
          icon: const Icon(LucideIcons.packageOpen, size: 16),
          label: Text(
            r.status == RequisitionStatus.submitted
                ? 'Issue before approval'
                : 'Issue',
          ),
        ),
      OutlinedButton.icon(
        onPressed: () => _printForm(context, ref),
        icon: const Icon(LucideIcons.printer, size: 16),
        label: const Text('Print form'),
      ),
      if (canCancel)
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          onPressed: () => _cancel(context, ref),
          icon: const Icon(LucideIcons.ban, size: 16),
          label: const Text('Cancel request'),
        ),
    ];

    return RequisitionDetailSheet(
      row: loaded.row,
      lines: loaded.lines,
      approverIds: r.approverIds,
      approverNames: loaded.approverNames,
      approvals: loaded.approvals,
      actions: actions,
    );
  }

  /// Shows the request on the school's paper requisition form, with the
  /// signatures collected so far, ready to print, save or share.
  Future<void> _printForm(BuildContext context, WidgetRef ref) async {
    final r = loaded.requisition;
    final Uint8List? bytes;
    try {
      bytes = await withBusyOverlay(context, () async {
        final data = await ref.read(appDataProvider.future);
        final form = await RequisitionForm.forRequisition(data, r.id);
        if (form == null) return null;
        return RequisitionFormPdf().build(form);
      }, message: 'Preparing the form…');
    } on Object catch (error, stack) {
      AppLogger.error(
        'Requisition form failed',
        error: error,
        stackTrace: stack,
      );
      if (context.mounted) _say(context, 'Could not build the form: $error');
      return;
    }
    if (!context.mounted) return;
    if (bytes == null) {
      _say(context, 'Finish the school setup before printing forms.');
      return;
    }
    final safe = r.code.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PdfViewPage(
          title: 'Requisition ${r.code}',
          bytes: bytes!,
          fileName: 'requisition-$safe.pdf',
        ),
      ),
    );
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<String> Function(RequisitionService service) action,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    try {
      final message = await withBusyOverlay(context, () async {
        final service = await ref.read(requisitionServiceProvider.future);
        return action(service);
      });
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refreshBoard(ref);
      if (context.mounted) {
        Navigator.of(context).pop();
        _say(context, message);
      }
    } on RequisitionException catch (error) {
      if (context.mounted) _say(context, error.message);
    }
  }

  Future<void> _approve(BuildContext context, WidgetRef ref) async {
    final quantities = await showModalBottomSheet<Map<String, int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _QuantitySheet(
        title: 'Approve ${loaded.requisition.code}',
        hint: 'Lower a quantity to approve less than was asked for.',
        confirmLabel: 'Approve',
        lines: loaded.lines,
        initial: {
          for (final line in loaded.lines)
            line['id'].toString(): _asInt(line['quantity_requested']),
        },
        maximum: {
          for (final line in loaded.lines)
            line['id'].toString(): _asInt(line['quantity_requested']),
        },
      ),
    );
    if (quantities == null || !context.mounted) return;
    final session = ref.read(sessionProvider);
    await _run(context, ref, (service) async {
      final after = await service.decide(
        requisitionId: loaded.requisition.id,
        userId: session.user?.id ?? '',
        decision: ApprovalDecision.approved,
        lineQuantities: quantities,
        canOverride: session.can('requisitions.override'),
        canApproveLegacy: session.can('requisitions.approve'),
      );
      return after.status == RequisitionStatus.approved
          ? '${after.code} approved. The store has been told to issue it.'
          : 'Your approval is recorded. Waiting for the other approvers.';
    });
  }

  Future<void> _reject(BuildContext context, WidgetRef ref) async {
    final values = await showFormDialog(
      context,
      title: 'Reject ${loaded.requisition.code}?',
      fields: const [FormFieldSpec('reason', 'Why? (the requester sees this)')],
      submitLabel: 'Reject',
    );
    final reason = values?['reason']?.trim() ?? '';
    if (reason.isEmpty || !context.mounted) return;
    final session = ref.read(sessionProvider);
    await _run(context, ref, (service) async {
      await service.decide(
        requisitionId: loaded.requisition.id,
        userId: session.user?.id ?? '',
        decision: ApprovalDecision.rejected,
        comment: reason,
        canOverride: session.can('requisitions.override'),
        canApproveLegacy: session.can('requisitions.approve'),
      );
      return '${loaded.requisition.code} rejected.';
    });
  }

  Future<void> _override(BuildContext context, WidgetRef ref) async {
    final values = await showFormDialog(
      context,
      title: 'Approve for everyone?',
      fields: const [FormFieldSpec('reason', 'Reason (kept in the record)')],
      submitLabel: 'Approve',
    );
    final reason = values?['reason']?.trim() ?? '';
    if (reason.isEmpty || !context.mounted) return;
    final session = ref.read(sessionProvider);
    await _run(context, ref, (service) async {
      await service.decide(
        requisitionId: loaded.requisition.id,
        userId: session.user?.id ?? '',
        decision: ApprovalDecision.override,
        comment: reason,
        canOverride: true,
        canApproveLegacy: true,
      );
      return '${loaded.requisition.code} approved by administrator.';
    });
  }

  Future<void> _issue(BuildContext context, WidgetRef ref) async {
    final service = await ref.read(requisitionServiceProvider.future);
    final early = loaded.requisition.status == RequisitionStatus.submitted;
    final allowed = await service.issuable(loaded.requisition, bypass: early);
    if (!context.mounted) return;
    if (allowed.values.every((q) => q == 0)) {
      _say(context, 'Nothing can be issued: the store has none of these.');
      return;
    }
    final quantities = await showModalBottomSheet<Map<String, int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _QuantitySheet(
        title: 'Issue ${loaded.requisition.code}',
        hint: early
            ? 'Not yet approved: you are issuing with your override '
                  'permission. This is recorded.'
            : 'Defaults to what is approved and still owed, up to what the '
                  'store holds.',
        confirmLabel: 'Issue',
        lines: loaded.lines,
        initial: allowed,
        maximum: allowed,
      ),
    );
    if (quantities == null || !context.mounted) return;
    final session = ref.read(sessionProvider);
    await _run(context, ref, (service) async {
      final after = await service.issue(
        requisitionId: loaded.requisition.id,
        quantities: quantities,
        userId: session.user?.id ?? '',
        bypass: early,
      );
      ref.invalidate(requisitionItemsProvider);
      return after.status == RequisitionStatus.fulfilled
          ? '${after.code} issued in full.'
          : 'Part of ${after.code} issued. The rest stays open.';
    });
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final ok = await showConfirmSheet(
      context,
      title: 'Cancel ${loaded.requisition.code}?',
      message: 'The approvers will no longer see it.',
      confirmLabel: 'Cancel request',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await _run(context, ref, (service) async {
      await service.cancel(loaded.requisition.id);
      return '${loaded.requisition.code} cancelled.';
    });
  }
}

/// Everything recorded against one requisition.
class RequisitionDetailSheet extends StatelessWidget {
  const RequisitionDetailSheet({
    super.key,
    required this.row,
    required this.lines,
    this.approverIds = const [],
    this.approverNames = const {},
    this.approvals = const [],
    this.actions = const [],
  });

  final Map<String, Object?> row;
  final List<Map<String, Object?>> lines;
  final List<String> approverIds;
  final Map<String, String> approverNames;
  final List<Map<String, Object?>> approvals;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = RequisitionStatus.fromStorage(
      row['status']?.toString() ?? '',
    );
    final requester = row['requester_name']?.toString() ?? 'Unknown';
    final approver = row['approver_name']?.toString() ?? '';
    final purpose = row['purpose']?.toString() ?? '';
    final rejection = row['rejection_reason']?.toString() ?? '';
    final early = (row['issued_without_approval'] as num? ?? 0) == 1;
    final stockFlag = row['stock_flag']?.toString() ?? '';

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          row['code']?.toString() ?? 'Requisition',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      _StatusBadge(status: status),
                    ],
                  ),
                  if (stockFlag.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _Banner(
                      colour: AppColors.danger,
                      icon: LucideIcons.triangleAlert,
                      text:
                          'Stock went below zero after this was issued on '
                          'another computer. Count the item and adjust.',
                    ),
                  ],
                  if (early) ...[
                    const SizedBox(height: 8),
                    _Banner(
                      colour: AppColors.warning,
                      icon: LucideIcons.zap,
                      text: 'Issued before all approvals were in.',
                    ),
                  ],
                  const SizedBox(height: 16),
                  _DetailLine(label: 'Requested by', value: requester),
                  _DetailLine(
                    label: 'Department',
                    value: (row['department']?.toString() ?? '').isEmpty
                        ? '—'
                        : row['department'].toString(),
                  ),
                  if (purpose.isNotEmpty)
                    _DetailLine(label: 'Purpose', value: purpose),
                  _DetailLine(
                    label: 'Requested',
                    value: formatStamp(_asDate(row['requested_at'])),
                  ),
                  if (approverIds.isEmpty && approver.isNotEmpty)
                    _DetailLine(
                      label: status == RequisitionStatus.rejected
                          ? 'Rejected by'
                          : 'Approved by',
                      value:
                          '$approver · ${formatStamp(_asDate(row['approved_at']))}',
                    ),
                  if (rejection.isNotEmpty)
                    _DetailLine(label: 'Reason', value: rejection),
                  if (row['fulfilled_at'] != null)
                    _DetailLine(
                      label: 'Issued',
                      value: formatStamp(_asDate(row['fulfilled_at'])),
                    ),
                  if (approverIds.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('Approvals', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    for (final id in approverIds)
                      _ApproverRow(
                        name: approverNames[id] ?? 'Approver',
                        decision: approvals
                            .where(
                              (a) =>
                                  a['approver_id'] == id &&
                                  (a['superseded'] as num? ?? 0) == 0,
                            )
                            .firstOrNull,
                      ),
                    for (final a in approvals)
                      if (a['decision'] == ApprovalDecision.override.storageKey)
                        _ApproverRow(
                          name: '${a['approver_name']} (administrator)',
                          decision: a,
                        ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Items (${lines.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  if (lines.isEmpty)
                    Text(
                      'No items on this requisition.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    )
                  else
                    for (final line in lines) _LineTile(line: line),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              MediaQuery.of(context).viewPadding.bottom + 16,
            ),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                ...actions,
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.colour, required this.icon, required this.text});

  final Color colour;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    color: colour.withValues(alpha: 0.1),
    child: Row(
      children: [
        Icon(icon, size: 16, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(color: colour)),
        ),
      ],
    ),
  );
}

class _ApproverRow extends StatelessWidget {
  const _ApproverRow({required this.name, required this.decision});

  final String name;
  final Map<String, Object?>? decision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = decision?['decision']?.toString();
    final (icon, colour, label) = switch (kind) {
      'approved' => (LucideIcons.circleCheck, AppColors.success, 'Approved'),
      'override' => (LucideIcons.shieldCheck, AppColors.success, 'Approved'),
      'rejected' => (LucideIcons.circleX, AppColors.danger, 'Rejected'),
      _ => (LucideIcons.clock, AppColors.textDisabled, 'Waiting'),
    };
    final comment = decision?['comment']?.toString() ?? '';
    final pending =
        decision != null &&
        decision!['sync_state']?.toString() != SyncState.synced.storageKey;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colour),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.bodyMedium),
                Text(
                  [
                    label,
                    if (decision != null)
                      formatStamp(_asDate(decision!['decided_at'])),
                    if (pending) 'not synced yet',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(color: colour),
                ),
                if (comment.isNotEmpty)
                  Text(
                    '“$comment”',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  const _LineTile({required this.line});

  final Map<String, Object?> line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = line['item_name']?.toString().trim() ?? '';
    final code = line['item_code']?.toString().trim() ?? '';
    final unit = ItemUnit.fromStorage(line['unit']?.toString() ?? '');
    final requested = _asInt(line['quantity_requested']);
    final approved = _asInt(line['quantity_approved']);
    final issued = _asInt(line['quantity_issued']);
    final note = line['note']?.toString().trim() ?? '';

    final details = <String>[
      if (code.isNotEmpty) code,
      '${unit.label}: requested $requested',
      'approved $approved',
      'issued $issued',
    ].join(' · ');

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(LucideIcons.package, size: 20),
      title: Text(
        name.isNotEmpty ? name : (code.isNotEmpty ? code : 'Item'),
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: Text(
        note.isEmpty ? details : '$details\n$note',
        style: theme.textTheme.bodySmall?.copyWith(
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final RequisitionStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      RequisitionStatus.draft => AppColors.textSecondary,
      RequisitionStatus.submitted => AppColors.info,
      RequisitionStatus.approved => AppColors.logoGreen,
      RequisitionStatus.rejected => AppColors.danger,
      RequisitionStatus.fulfilled => AppColors.success,
      RequisitionStatus.cancelled => AppColors.textDisabled,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status.label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

DateTime? _asDate(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

int _asInt(Object? value) => value is num ? value.toInt() : 0;

/// Per-line quantities, for approving less than asked or issuing.
class _QuantitySheet extends StatefulWidget {
  const _QuantitySheet({
    required this.title,
    required this.hint,
    required this.confirmLabel,
    required this.lines,
    required this.initial,
    required this.maximum,
  });

  final String title;
  final String hint;
  final String confirmLabel;
  final List<Map<String, Object?>> lines;
  final Map<String, int> initial;
  final Map<String, int> maximum;

  @override
  State<_QuantitySheet> createState() => _QuantitySheetState();
}

class _QuantitySheetState extends State<_QuantitySheet> {
  late final Map<String, TextEditingController> _controllers = {
    for (final line in widget.lines)
      line['id'].toString(): TextEditingController(
        text: '${widget.initial[line['id'].toString()] ?? 0}',
      ),
  };
  String? _error;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final result = <String, int>{};
    for (final entry in _controllers.entries) {
      final value = int.tryParse(entry.value.text.trim());
      final max = widget.maximum[entry.key] ?? 0;
      if (value == null || value < 0) {
        setState(() => _error = 'Enter whole numbers, 0 or more.');
        return;
      }
      if (value > max) {
        setState(
          () => _error = 'One quantity is above the most allowed ($max).',
        );
        return;
      }
      result[entry.key] = value;
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewPadding.bottom +
            16 +
            MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            widget.hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final line in widget.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(line['item_name']?.toString() ?? 'Item'),
                                Text(
                                  'Asked ${_asInt(line['quantity_requested'])}'
                                  ' · at most '
                                  '${widget.maximum[line['id'].toString()] ?? 0}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: 96,
                            child: TextField(
                              controller: _controllers[line['id'].toString()],
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: InputDecoration(
                                isDense: true,
                                suffixText: ItemUnit.fromStorage(
                                  line['unit']?.toString() ?? '',
                                ).label,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.danger,
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _submit,
                  child: Text(widget.confirmLabel),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Raising a request
// ---------------------------------------------------------------------------

class _RequestDraft {
  const _RequestDraft({required this.lines, required this.purpose});
  final List<RequestedLine> lines;
  final String purpose;
}

class _RequestSheet extends StatefulWidget {
  const _RequestSheet({required this.items, this.categoryNames = const {}});

  final List<Item> items;

  /// Category id -> name, so the item picker can filter by category.
  final Map<String, String> categoryNames;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _LineEntry {
  _LineEntry(this.itemId) : quantity = TextEditingController(text: '1');
  String itemId;
  final TextEditingController quantity;
}

class _RequestSheetState extends State<_RequestSheet> {
  final _purpose = TextEditingController();
  late final List<_LineEntry> _lines = [_LineEntry(widget.items.first.id)];
  String? _error;

  @override
  void dispose() {
    _purpose.dispose();
    for (final line in _lines) {
      line.quantity.dispose();
    }
    super.dispose();
  }

  Item _item(String id) => widget.items.firstWhere(
    (i) => i.id == id,
    orElse: () => widget.items.first,
  );

  Future<void> _pickItem(int index) async {
    final used = <String>{
      for (final (i, line) in _lines.indexed)
        if (i != index) line.itemId,
    };
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _ItemPickerSheet(
        items: widget.items,
        categoryNames: widget.categoryNames,
        excludeIds: used,
        selectedId: _lines[index].itemId,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _lines[index].itemId = picked);
  }

  void _submit() {
    final lines = <RequestedLine>[];
    for (final line in _lines) {
      final qty = int.tryParse(line.quantity.text.trim()) ?? 0;
      if (qty <= 0) {
        setState(() => _error = 'Every quantity must be more than zero.');
        return;
      }
      lines.add(RequestedLine(itemId: line.itemId, quantity: qty));
    }
    final ids = lines.map((l) => l.itemId).toList();
    if (ids.toSet().length != ids.length) {
      setState(() => _error = 'Each item can only be listed once.');
      return;
    }
    Navigator.of(
      context,
    ).pop(_RequestDraft(lines: lines, purpose: _purpose.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.of(context).viewPadding.bottom +
            16 +
            MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New request', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Each item goes to its department\'s approvers. Items from '
            'different departments become separate requests.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, line) in _lines.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () => _pickItem(index),
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  isDense: true,
                                  labelText: 'Item ${index + 1}',
                                  suffixIcon: const Icon(
                                    LucideIcons.search,
                                    size: 18,
                                  ),
                                ),
                                child: Text(
                                  '${_item(line.itemId).name} '
                                  '(${_item(line.itemId).unit.label})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 84,
                            child: TextField(
                              controller: line.quantity,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: InputDecoration(
                                isDense: true,
                                labelText: 'Qty',
                                suffixText: _item(line.itemId).unit.label,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove',
                            onPressed: _lines.length == 1
                                ? null
                                : () => setState(() {
                                    _lines.removeAt(index).quantity.dispose();
                                  }),
                            icon: const Icon(LucideIcons.trash2, size: 18),
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() {
                        final used = _lines.map((l) => l.itemId).toSet();
                        final next = widget.items.firstWhere(
                          (i) => !used.contains(i.id),
                          orElse: () => widget.items.first,
                        );
                        _lines.add(_LineEntry(next.id));
                      }),
                      icon: const Icon(LucideIcons.plus, size: 16),
                      label: const Text('Add another item'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _purpose,
                    decoration: const InputDecoration(
                      labelText: 'Purpose',
                      hintText: 'e.g. S3 chemistry practical',
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _submit,
                  child: const Text('Send request'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A searchable, category-filtered item chooser. Returns the picked item id.
class _ItemPickerSheet extends StatefulWidget {
  const _ItemPickerSheet({
    required this.items,
    required this.categoryNames,
    required this.excludeIds,
    required this.selectedId,
  });

  final List<Item> items;
  final Map<String, String> categoryNames;
  final Set<String> excludeIds;
  final String selectedId;

  @override
  State<_ItemPickerSheet> createState() => _ItemPickerSheetState();
}

class _ItemPickerSheetState extends State<_ItemPickerSheet> {
  final _search = TextEditingController();
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _categoryName(Item item) => widget.categoryNames[item.categoryId] ?? '';

  List<String> get _categories {
    final names = <String>{
      for (final item in widget.items)
        if (_categoryName(item).trim().isNotEmpty) _categoryName(item).trim(),
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = _search.text.trim().toLowerCase();
    final categories = _categories;
    if (_category != null && !categories.contains(_category)) _category = null;

    final matches = <Item>[
      for (final item in widget.items)
        if (!widget.excludeIds.contains(item.id) &&
            (_category == null || _categoryName(item).trim() == _category) &&
            (needle.isEmpty ||
                item.name.toLowerCase().contains(needle) ||
                item.code.toLowerCase().contains(needle) ||
                _categoryName(item).toLowerCase().contains(needle)))
          item,
    ];

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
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
            Text('Choose an item', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Search by name, code or category',
                prefixIcon: Icon(LucideIcons.search, size: 18),
              ),
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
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
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        'No item matches this search.',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, i) {
                        final item = matches[i];
                        final category = _categoryName(item);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            item.id == widget.selectedId
                                ? LucideIcons.checkCheck
                                : LucideIcons.package,
                            size: 20,
                            color: item.id == widget.selectedId
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                          title: Text(item.name),
                          subtitle: Text(
                            [
                              item.code,
                              if (category.trim().isNotEmpty) category,
                              item.unit.label,
                            ].join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                          onTap: () => Navigator.of(context).pop(item.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Notifications
// ---------------------------------------------------------------------------

/// The signed-in user's notifications, refreshed after every sync. Scanning
/// first adds any new ones this device owes them.
final notificationsProvider = FutureProvider<List<NotificationView>>((
  ref,
) async {
  ref.watch(dataVersionProvider);
  final session = ref.watch(sessionProvider);
  final me = session.user?.id;
  if (me == null) return const [];
  final data = await ref.watch(appDataProvider.future);
  final service = RequisitionService(data);
  await service.scanNotifications(me, session.permissions);
  final rows = await data.notifications.forUser(me, session.permissions);
  return [
    for (final n in rows)
      NotificationView(
        id: n.id,
        title: n.title,
        body: n.body,
        entityId: n.entityId,
        createdAt: n.createdAt,
        read: n.isRead,
        kind: n.kind,
      ),
  ];
});

class NotificationView {
  const NotificationView({
    required this.id,
    required this.title,
    required this.body,
    required this.entityId,
    required this.createdAt,
    required this.read,
    required this.kind,
  });

  final String id;
  final String title;
  final String body;
  final String entityId;
  final DateTime createdAt;
  final bool read;
  final String kind;
}

/// The bell in the top bar.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(notificationsProvider).value ?? const [];
    final unread = list.where((n) => !n.read).length;
    return IconButton(
      tooltip: unread == 0 ? 'Notifications' : '$unread new notifications',
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => const _NotificationsSheet(),
      ),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        child: const Icon(LucideIcons.bell),
      ),
    );
  }
}

class _NotificationsSheet extends ConsumerWidget {
  const _NotificationsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final list = ref.watch(notificationsProvider).value ?? const [];
    final session = ref.watch(sessionProvider);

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
          Row(
            children: [
              Expanded(
                child: Text('Notifications', style: theme.textTheme.titleLarge),
              ),
              if (list.any((n) => !n.read))
                TextButton(
                  onPressed: () async {
                    final data = await ref.read(appDataProvider.future);
                    await data.notifications.markAllRead(
                      session.user?.id ?? '',
                      session.permissions,
                    );
                    ref.invalidate(notificationsProvider);
                  },
                  child: const Text('Mark all read'),
                ),
            ],
          ),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: EmptyState(
                icon: LucideIcons.bellOff,
                title: 'All caught up',
                message: 'Requests that need you show up here.',
              ),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final n in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        switch (n.kind) {
                          'approval_needed' => LucideIcons.signature,
                          'ready_to_issue' => LucideIcons.packageCheck,
                          _ => LucideIcons.fileText,
                        },
                        color: n.read
                            ? AppColors.textDisabled
                            : AppColors.primary,
                      ),
                      title: Text(
                        n.title,
                        style: TextStyle(
                          fontWeight: n.read
                              ? FontWeight.normal
                              : FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        [
                          if (n.body.isNotEmpty) n.body,
                          formatStamp(n.createdAt),
                        ].join(' · '),
                      ),
                      onTap: () async {
                        final data = await ref.read(appDataProvider.future);
                        await data.notifications.markRead(n.id);
                        ref.invalidate(notificationsProvider);
                        if (!context.mounted) return;
                        Navigator.of(context).pop();
                        ref.read(shellDestinationProvider.notifier).state =
                            ShellDestination.requisitions;
                        if (n.entityId.isNotEmpty) {
                          await openRequisitionDetails(
                            context,
                            ref,
                            n.entityId,
                          );
                        }
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
