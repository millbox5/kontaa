import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:rssms/core/security/password_hasher.dart';
import 'package:rssms/core/theme/app_colors.dart';
import 'package:rssms/domain/models/user.dart';
import 'package:rssms/features/common/illustration.dart';
import 'package:rssms/features/common/loaders.dart';
import 'package:rssms/features/common/ui.dart';
import 'package:rssms/features/shell/providers/shell_providers.dart';

class StaffSnapshot {
  const StaffSnapshot({required this.users, required this.roles});

  final List<AppUser> users;
  final List<Role> roles;
}

final staffProvider = FutureProvider<StaffSnapshot>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return StaffSnapshot(
    users: await data.users.findAll(orderBy: 'full_name ASC'),
    roles: await data.roles.assignable(),
  );
});

class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(staffProvider);
    final session = ref.watch(sessionProvider);
    final canManage = session.can('users.manage');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              if (!canManage)
                const Expanded(
                  child: Text(
                    'Only an administrator can change accounts.',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              const Spacer(),
              FilledButton.icon(
                onPressed: canManage ? () => _add(context, ref) : null,
                icon: const Icon(LucideIcons.userPlus),
                label: const Text('Account'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: staff,
            onRetry: () => ref.invalidate(staffProvider),
            builder: (data) => data.users.isEmpty
                ? const EmptyState(
                    illustration: Illustrations.onboard,
                    title: 'No accounts',
                    message: 'Create the people who will use this installation.',
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      SectionCard(
                        title: 'Accounts (${data.users.length})',
                        child: Column(
                          children: [
                            for (final user in data.users)
                              EntryRow(
                                title: '${user.fullName} · ${user.username}',
                                subtitle: '${_roleName(data.roles, user.roleId)}'
                                    '${user.isActive ? '' : ' · disabled'}'
                                    '${user.email.isEmpty ? '' : ' · ${user.email}'}',
                                trailing: canManage
                                    ? Switch(
                                        value: user.isActive,
                                        onChanged: (value) => _toggle(
                                          context,
                                          ref,
                                          user,
                                          value,
                                        ),
                                      )
                                    : null,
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
  }

  static String _roleName(List<Role> roles, String roleId) {
    for (final role in roles) {
      if (role.id == roleId) return role.name;
    }
    return 'No role';
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final staff = await ref.read(staffProvider.future);
    if (!context.mounted) return;

    final draft = await showModalBottomSheet<_StaffDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _StaffSheet(roles: staff.roles),
    );
    if (draft == null || !context.mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      await data.users.createUser(
        username: draft.username,
        fullName: draft.fullName,
        roleId: draft.roleId,
        passwordHash: PasswordHasher.hash(draft.password),
        passwordSalt: '',
        email: draft.email,
      );

      ref.invalidate(staffProvider);
    }, message: 'Creating staff account…');
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('${draft.fullName} can now sign in.')),
      );
    }
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    AppUser user,
    bool isActive,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final data = await ref.read(appDataProvider.future);
    await data.users.setActive(user.id, isActive);
    ref.invalidate(staffProvider);
  }
}

class _StaffDraft {
  const _StaffDraft({
    required this.fullName,
    required this.username,
    required this.password,
    required this.roleId,
    required this.email,
  });

  final String fullName;
  final String username;
  final String password;
  final String roleId;
  final String email;
}

class _StaffSheet extends StatefulWidget {
  const _StaffSheet({required this.roles});

  final List<Role> roles;

  @override
  State<_StaffSheet> createState() => _StaffSheetState();
}

class _StaffSheetState extends State<_StaffSheet> {
  final _fullName = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  late String _roleId = widget.roles.isEmpty ? '' : widget.roles.first.id;
  String? _error;

  @override
  void dispose() {
    _fullName.dispose();
    _username.dispose();
    _password.dispose();
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        MediaQuery.of(context).viewPadding.bottom + 16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New account', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _fullName,
                    decoration: const InputDecoration(labelText: 'Full name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _username,
                    decoration: const InputDecoration(labelText: 'Username'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _email,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      hintText: 'Optional, but needed for cloud sign-in',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      helperText: 'At least 8 characters',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _roleId.isEmpty ? null : _roleId,
                    decoration: const InputDecoration(labelText: 'Role'),
                    items: [
                      for (final role in widget.roles)
                        DropdownMenuItem(value: role.id, child: Text(role.name)),
                    ],
                    onChanged: (value) => setState(() => _roleId = value ?? _roleId),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.danger),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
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
                  onPressed: () {
                    if (_fullName.text.trim().isEmpty ||
                        _username.text.trim().isEmpty) {
                      setState(() => _error = 'Name and username are required.');
                      return;
                    }
                    if (_password.text.length < 8) {
                      setState(() => _error = 'Use at least 8 characters.');
                      return;
                    }
                    if (_roleId.isEmpty) {
                      setState(() => _error = 'Choose a role.');
                      return;
                    }
                    Navigator.of(context).pop(
                      _StaffDraft(
                        fullName: _fullName.text.trim(),
                        username: _username.text.trim().toLowerCase(),
                        password: _password.text,
                        roleId: _roleId,
                        email: _email.text.trim(),
                      ),
                    );
                  },
                  child: const Text('Create'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
