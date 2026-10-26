import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/data/local/dao/department_dao.dart';
import 'package:kontaa/domain/enums.dart';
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
        ? const <DepartmentApprover>[]
        : await data.departments.approvers.forDepartment(id);
    final users = await data.users.activeUsers();
    if (!context.mounted) return;

    final byId = {for (final user in users) user.id: user};
    final signers = <SignerDraft>[
      for (final (index, row) in current.indexed)
        if (byId[row.userId] case final user?)
          SignerDraft(
            signLabel: row.signLabel.isEmpty
                ? FormSignerPlaces.forIndex(index).label
                : row.signLabel,
            title: row.title.isEmpty
                ? FormSignerPlaces.forIndex(index).title
                : row.title,
            fullName: user.fullName,
            email: user.email,
            userId: user.id,
          ),
    ];

    final draft = await showModalBottomSheet<_DepartmentDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _DepartmentForm(
        department: department,
        // A new department starts with the signers of the school's paper
        // form, so the admin only fills in names and emails.
        signers: department == null && signers.isEmpty
            ? SignerDraft.paperDefaults()
            : signers,
        users: users,
      ),
    );
    if (draft == null || !context.mounted) return;

    var created = 0;
    final promoted = <String>[];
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

        // Everyone named on the form needs an account. People the school
        // already has keep theirs; anyone new is added with the department
        // head role and no password: the first time they sign in with this
        // email, the app emails them a code to choose one.
        final signerRole = await data.roles.findByCode(
          UserRoleCode.departmentHead.storageKey,
        );
        final staffRole = await data.roles.findByCode(
          UserRoleCode.normalStaff.storageKey,
        );
        final canManageUsers = session.can('users.manage');
        final ids = <String>[];
        final places = <String, ApproverPlace>{};
        for (final signer in draft.signers) {
          var user = signer.userId == null
              ? null
              : await data.users.findById(signer.userId!);
          user ??= await data.users.findByEmail(signer.email);
          if (user != null && !user.isActive) {
            throw ArgumentError(
              "${user.fullName}'s account is turned off. Turn it back on in "
              'Users, or choose someone else.',
            );
          }
          if (user == null) {
            if (!canManageUsers) {
              throw ArgumentError(
                '${signer.fullName} has no account yet. Ask an administrator '
                'who manages users to add them.',
              );
            }
            if (signerRole == null) {
              throw ArgumentError('The department head role is missing.');
            }
            final address = signer.email.trim().toLowerCase();
            user = AppUser(
              id: data.newId(),
              username: address,
              fullName: signer.fullName.trim(),
              roleId: signerRole.id,
              email: address,
              department: draft.name,
              mustChangePassword: true,
              createdAt: now,
              updatedAt: now,
            );
            await data.users.save(user);
            created++;
          } else {
            // Normal Staff only ever see their own requests, so they could
            // never sign: a signer needs at least the department head role.
            final isStaff = staffRole != null && user.roleId == staffRole.id;
            final needsEmail = user.email.isEmpty && signer.email.isNotEmpty;
            if ((isStaff || needsEmail) && !canManageUsers) {
              throw ArgumentError(
                isStaff
                    ? '${user.fullName} is Normal Staff and cannot sign. Ask '
                          'an administrator who manages users to change '
                          'their role.'
                    : '${user.fullName} has no email. Ask an administrator '
                          'who manages users to add it.',
              );
            }
            if (isStaff || needsEmail) {
              if (isStaff && signerRole == null) {
                throw ArgumentError('The department head role is missing.');
              }
              user = user.copyWith(
                roleId: isStaff ? signerRole!.id : null,
                // Without an email the person cannot sign in online to sign.
                email: needsEmail ? signer.email.trim().toLowerCase() : null,
                updatedAt: now,
              );
              await data.users.save(user);
              if (isStaff) promoted.add(user.fullName);
            }
          }
          if (ids.contains(user.id)) continue;
          ids.add(user.id);
          places[user.id] = ApproverPlace(
            signLabel: signer.signLabel,
            title: signer.title,
          );
        }

        await data.departments.save(saved);
        await data.departments.setApprovers(
          saved.id,
          ids,
          assignedBy: session.user?.id ?? '',
          places: places,
        );
      }, message: 'Saving department…');
    } on ArgumentError catch (error) {
      if (context.mounted) _say(context, error.message.toString());
      return;
    }
    ref.invalidate(departmentOverviewProvider);
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    if (context.mounted) {
      _say(
        context,
        [
          '${draft.name} saved.',
          if (created > 0)
            '$created new ${created == 1 ? 'person was' : 'people were'} '
                'added: they sign in with their email and choose a password.',
          if (promoted.isNotEmpty)
            '${promoted.join(', ')} can now sign as Department Head.',
        ].join(' '),
      );
    }
  }
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

/// One signer on the department's requisition form, as typed by the admin.
class SignerDraft {
  SignerDraft({
    this.signLabel = 'Verified by',
    this.title = '',
    this.fullName = '',
    this.email = '',
    this.userId,
  });

  /// The five signers of the school's paper requisition form, in order.
  static List<SignerDraft> paperDefaults() => [
    for (final place in FormSignerPlaces.defaults)
      SignerDraft(signLabel: place.label, title: place.title),
  ];

  /// What the form prints above the signer.
  static const List<String> labels = FormSignerPlaces.labels;

  String signLabel;
  String title;
  String fullName;
  String email;

  /// Set when the signer is someone the school already has.
  String? userId;
}

class _DepartmentDraft {
  const _DepartmentDraft({
    required this.name,
    required this.description,
    required this.signers,
    required this.approvalsRequired,
  });

  final String name;
  final String description;
  final List<SignerDraft> signers;
  final int approvalsRequired;
}

class _DepartmentForm extends StatefulWidget {
  const _DepartmentForm({
    required this.department,
    required this.signers,
    required this.users,
  });

  final Department? department;
  final List<SignerDraft> signers;
  final List<AppUser> users;

  @override
  State<_DepartmentForm> createState() => _DepartmentFormState();
}

class _DepartmentFormState extends State<_DepartmentForm> {
  late final _name = TextEditingController(text: widget.department?.name ?? '');
  late final _description = TextEditingController(
    text: widget.department?.description ?? '',
  );
  late final List<_SignerRow> _rows = [
    for (final signer in widget.signers) _SignerRow(signer),
  ];
  late int _required = widget.department?.approvalsRequired ?? 0;
  String? _error;

  int get _max =>
      widget.department?.maxApprovers ?? Department.defaultMaxApprovers;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  void _add() {
    if (_rows.length >= _max) {
      setState(() => _error = 'A department can have at most $_max signers.');
      return;
    }
    setState(() {
      _error = null;
      // A new row takes the next named place on the paper form.
      final place = FormSignerPlaces.forIndex(_rows.length);
      _rows.add(
        _SignerRow(SignerDraft(signLabel: place.label, title: place.title)),
      );
    });
  }

  void _remove(int index) {
    setState(() {
      _rows.removeAt(index).dispose();
      if (_required > _rows.length) _required = 0;
    });
  }

  void _pick(_SignerRow row, AppUser user) {
    setState(() {
      row.userId = user.id;
      row.name.text = user.fullName;
      row.email.text = user.email;
    });
  }

  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the department a name.');
      return;
    }
    final signers = <SignerDraft>[];
    final emails = <String>{};
    for (final (index, row) in _rows.indexed) {
      final fullName = row.name.text.trim();
      final email = row.email.text.trim().toLowerCase();
      if (fullName.isEmpty && email.isEmpty && row.userId == null) continue;
      if (fullName.isEmpty) {
        setState(() => _error = 'Enter the name of signer ${index + 1}.');
        return;
      }
      if (!_emailPattern.hasMatch(email)) {
        setState(
          () => _error =
              'Enter a valid email for $fullName: they sign in with it.',
        );
        return;
      }
      if (!emails.add(email)) {
        setState(() => _error = '$email is listed twice.');
        return;
      }
      signers.add(
        SignerDraft(
          signLabel: row.signLabel,
          title: row.title.text.trim(),
          fullName: fullName,
          email: email,
          // A typed email that is not the picked person's means someone else.
          userId: _matches(row.userId, email) ? row.userId : null,
        ),
      );
    }
    if (signers.isEmpty) {
      setState(() => _error = 'Add at least one signer.');
      return;
    }
    Navigator.of(context).pop(
      _DepartmentDraft(
        name: name,
        description: _description.text.trim(),
        signers: signers,
        approvalsRequired: _required > signers.length ? 0 : _required,
      ),
    );
  }

  bool _matches(String? userId, String email) {
    if (userId == null) return false;
    final user = widget.users.where((u) => u.id == userId);
    return user.isNotEmpty &&
        (user.first.email.isEmpty || user.first.email.toLowerCase() == email);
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
                      hintText: 'e.g. Science, Kitchen, WOT',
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
                    'Signers on the requisition form (${_rows.length} of up '
                    'to $_max)',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    'They approve in this order and their signatures print on '
                    'the form. Someone new gets an account: they sign in with '
                    'this email and choose a password.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final (index, row) in _rows.indexed)
                    _SignerCard(
                      key: ObjectKey(row),
                      number: index + 1,
                      row: row,
                      users: widget.users,
                      onPick: (user) => _pick(row, user),
                      onRemove: () => _remove(index),
                      onLabel: (label) => setState(() => row.signLabel = label),
                    ),
                  if (_rows.length < _max)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _add,
                        icon: const Icon(LucideIcons.userPlus, size: 16),
                        label: const Text('Add a signer'),
                      ),
                    ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _required > _rows.length ? 0 : _required,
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
                        child: Text('All signers'),
                      ),
                      for (var n = 1; n < _rows.length; n++)
                        DropdownMenuItem(
                          value: n,
                          child: Text('$n of ${_rows.length}'),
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

/// Text fields for one signer while the form is open.
class _SignerRow {
  _SignerRow(SignerDraft draft)
    : signLabel = SignerDraft.labels.contains(draft.signLabel)
          ? draft.signLabel
          : SignerDraft.labels.first,
      title = TextEditingController(text: draft.title),
      name = TextEditingController(text: draft.fullName),
      email = TextEditingController(text: draft.email),
      userId = draft.userId;

  String signLabel;
  final TextEditingController title;
  final TextEditingController name;
  final TextEditingController email;
  String? userId;

  void dispose() {
    title.dispose();
    name.dispose();
    email.dispose();
  }
}

class _SignerCard extends StatelessWidget {
  const _SignerCard({
    super.key,
    required this.number,
    required this.row,
    required this.users,
    required this.onPick,
    required this.onRemove,
    required this.onLabel,
  });

  final int number;
  final _SignerRow row;
  final List<AppUser> users;
  final ValueChanged<AppUser> onPick;
  final VoidCallback onRemove;
  final ValueChanged<String> onLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(radius: 12, child: Text('$number')),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: row.signLabel,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Signs as'),
                  items: [
                    for (final label in SignerDraft.labels)
                      DropdownMenuItem(value: label, child: Text(label)),
                  ],
                  onChanged: (value) {
                    if (value != null) onLabel(value);
                  },
                ),
              ),
              PopupMenuButton<AppUser>(
                tooltip: 'Choose from staff',
                icon: const Icon(LucideIcons.contact, size: 18),
                onSelected: onPick,
                itemBuilder: (_) => [
                  for (final user in users)
                    PopupMenuItem(
                      value: user,
                      child: Text(
                        user.email.isEmpty
                            ? user.fullName
                            : '${user.fullName} · ${user.email}',
                      ),
                    ),
                ],
              ),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(LucideIcons.x, size: 18),
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextField(
              controller: row.title,
              decoration: const InputDecoration(
                labelText: 'Position on the form',
                hintText: 'e.g. Head of Department/Sector',
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: row.name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Full name'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: row.email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'Email'),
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
