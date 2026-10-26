import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/sync_controller.dart';

/// Departments with their approver and item counts.
final departmentOverviewProvider = FutureProvider<List<Map<String, Object?>>>((
  ref,
) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.departments.overview();
});

/// Opens the department manager, where an administrator creates departments
/// and chooses who approves their requests.
Future<void> openDepartmentManager(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _DepartmentManagerSheet(),
  );
}

class _DepartmentManagerSheet extends ConsumerWidget {
  const _DepartmentManagerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final overview = ref.watch(departmentOverviewProvider);
    final canManage = ref.watch(sessionProvider).can('departments.manage');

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
                child: Text('Departments', style: theme.textTheme.titleLarge),
              ),
              if (canManage)
                FilledButton.tonalIcon(
                  onPressed: () => _edit(context, ref, null),
                  icon: const Icon(LucideIcons.plus, size: 16),
                  label: const Text('New'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Each department owns items and names the people who approve '
            'requests for them.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: overview.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => Text('Could not load departments: $error'),
              data: (rows) => rows.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: EmptyState(
                        icon: LucideIcons.building2,
                        title: 'No departments yet',
                        message:
                            'Add one, choose its approvers, then pick it on '
                            'the items it owns.',
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final row in rows)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(LucideIcons.building2),
                            title: Text(row['name']?.toString() ?? ''),
                            subtitle: Text(_summary(row)),
                            trailing: canManage
                                ? const Icon(LucideIcons.pencil, size: 18)
                                : null,
                            onTap: canManage
                                ? () =>
                                      _edit(context, ref, row['id'].toString())
                                : null,
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  static String _summary(Map<String, Object?> row) {
    final approvers = (row['approver_count'] as num?)?.toInt() ?? 0;
    final items = (row['item_count'] as num?)?.toInt() ?? 0;
    final needed = (row['approvals_required'] as num?)?.toInt() ?? 0;
    final rule = approvers == 0
        ? 'no approvers yet'
        : needed <= 0 || needed >= approvers
        ? 'all $approvers must approve'
        : '$needed of $approvers must approve';
    return '${row['code']} · $rule · $items item${items == 1 ? '' : 's'}';
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, String? id) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final data = await ref.read(appDataProvider.future);
    final department = id == null ? null : await data.departments.findById(id);
    final current = id == null
        ? const <String>[]
        : await data.departments.approverIds(id);
    final users = await data.users.activeUsers();
    if (!context.mounted) return;

    final draft = await showModalBottomSheet<_DepartmentDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _DepartmentForm(
        department: department,
        approverIds: current,
        users: users,
      ),
    );
    if (draft == null || !context.mounted) return;

    try {
      await withBusyOverlay(context, () async {
        final session = ref.read(sessionProvider);
        final now = DateTime.now().toUtc();
        final saved = department == null
            ? Department(
                id: data.newId(),
                code: await data.departments.nextCode(),
                name: draft.name,
                description: draft.description,
                approvalsRequired: draft.approvalsRequired,
                createdAt: now,
                updatedAt: now,
              )
            : department.copyWith(
                name: draft.name,
                description: draft.description,
                approvalsRequired: draft.approvalsRequired,
                updatedAt: now,
              );
        await data.departments.save(saved);
        await data.departments.setApprovers(
          saved.id,
          draft.approverIds,
          assignedBy: session.user?.id ?? '',
        );
      }, message: 'Saving department…');
    } on ArgumentError catch (error) {
      if (context.mounted) _say(context, error.message.toString());
      return;
    }
    ref.invalidate(departmentOverviewProvider);
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    if (context.mounted) _say(context, '${draft.name} saved.');
  }
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

class _DepartmentDraft {
  const _DepartmentDraft({
    required this.name,
    required this.description,
    required this.approverIds,
    required this.approvalsRequired,
  });

  final String name;
  final String description;
  final List<String> approverIds;
  final int approvalsRequired;
}

class _DepartmentForm extends StatefulWidget {
  const _DepartmentForm({
    required this.department,
    required this.approverIds,
    required this.users,
  });

  final Department? department;
  final List<String> approverIds;
  final List<AppUser> users;

  @override
  State<_DepartmentForm> createState() => _DepartmentFormState();
}

class _DepartmentFormState extends State<_DepartmentForm> {
  late final _name = TextEditingController(text: widget.department?.name ?? '');
  late final _description = TextEditingController(
    text: widget.department?.description ?? '',
  );
  late final List<String> _approvers = [
    for (final id in widget.approverIds)
      if (widget.users.any((u) => u.id == id)) id,
  ];
  late int _required = widget.department?.approvalsRequired ?? 0;
  String? _error;

  int get _max =>
      widget.department?.maxApprovers ?? Department.defaultMaxApprovers;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _toggle(String userId, bool on) {
    setState(() {
      _error = null;
      if (on) {
        if (_approvers.length >= _max) {
          _error = 'A department can have at most $_max approvers.';
          return;
        }
        _approvers.add(userId);
      } else {
        _approvers.remove(userId);
      }
      if (_required > _approvers.length) _required = 0;
    });
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the department a name.');
      return;
    }
    if (_approvers.isEmpty) {
      setState(() => _error = 'Choose at least one approver.');
      return;
    }
    Navigator.of(context).pop(
      _DepartmentDraft(
        name: name,
        description: _description.text.trim(),
        approverIds: List.of(_approvers),
        approvalsRequired: _required,
      ),
    );
  }

  String _nameOf(String id) {
    final user = widget.users.where((u) => u.id == id);
    return user.isEmpty ? id : user.first.fullName;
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
          Text(
            widget.department == null ? 'New department' : 'Edit department',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _name,
                    autofocus: widget.department == null,
                    decoration: const InputDecoration(
                      labelText: 'Department name',
                      hintText: 'e.g. Science, Kitchen, Sports',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _description,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Approvers (${_approvers.length} of up to $_max)',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    'They are asked in this order and see the requests for '
                    'this department\'s items.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (_approvers.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (index, id) in _approvers.indexed)
                          InputChip(
                            avatar: CircleAvatar(child: Text('${index + 1}')),
                            label: Text(_nameOf(id)),
                            onDeleted: () => _toggle(id, false),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  for (final user in widget.users)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _approvers.contains(user.id),
                      title: Text(user.fullName),
                      subtitle: Text(
                        [
                          user.username,
                          if (user.department.isNotEmpty) user.department,
                        ].join(' · '),
                      ),
                      onChanged: (on) => _toggle(user.id, on ?? false),
                    ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _required,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Signatures needed',
                      helperText:
                          'A request is ready to issue once this many approve. '
                          'One rejection rejects it.',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: 0,
                        child: Text('All approvers'),
                      ),
                      for (var n = 1; n < _approvers.length; n++)
                        DropdownMenuItem(
                          value: n,
                          child: Text('$n of ${_approvers.length}'),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _required = value ?? 0),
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
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
