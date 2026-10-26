import 'package:flutter/material.dart';
import 'package:kontaa/features/users/sessions_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/security/password_hasher.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/features/auth/email_verification_dialog.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

class StaffSnapshot {
  const StaffSnapshot({required this.users, required this.roles});

  final List<AppUser> users;
  final List<Role> roles;
}

final staffProvider = FutureProvider<StaffSnapshot>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return StaffSnapshot(
    users: await data.users.findAll(orderBy: 'full_name ASC'),
    roles: await data.roles.assignable(),
  );
});

final _staffSearchProvider = StateProvider<String>((ref) => '');
final _staffRoleFilterProvider = StateProvider<String?>((ref) => null);
final _staffStatusFilterProvider = StateProvider<bool?>((ref) => null);

class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(staffProvider);
    final session = ref.watch(sessionProvider);
    final canManage = session.can('users.manage');
    final search = ref.watch(_staffSearchProvider);
    final roleFilter = ref.watch(_staffRoleFilterProvider);
    final statusFilter = ref.watch(_staffStatusFilterProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  onChanged: (value) =>
                      ref.read(_staffSearchProvider.notifier).state = value,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(LucideIcons.search, size: 18),
                    hintText: 'Search name, username or email',
                    isDense: true,
                  ),
                ),
              ),
              staff.maybeWhen(
                data: (snapshot) => DropdownButton<String?>(
                  value: roleFilter,
                  hint: const Text('All roles'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All roles'),
                    ),
                    for (final role in snapshot.roles)
                      DropdownMenuItem<String?>(
                        value: role.id,
                        child: Text(role.name),
                      ),
                  ],
                  onChanged: (value) =>
                      ref.read(_staffRoleFilterProvider.notifier).state = value,
                ),
                orElse: () => const SizedBox.shrink(),
              ),
              DropdownButton<bool?>(
                value: statusFilter,
                items: const [
                  DropdownMenuItem<bool?>(
                    value: null,
                    child: Text('All statuses'),
                  ),
                  DropdownMenuItem<bool?>(value: true, child: Text('Active')),
                  DropdownMenuItem<bool?>(
                    value: false,
                    child: Text('Disabled'),
                  ),
                ],
                onChanged: (value) =>
                    ref.read(_staffStatusFilterProvider.notifier).state = value,
              ),
              FilledButton.icon(
                onPressed: canManage ? () => _add(context, ref) : null,
                icon: const Icon(LucideIcons.userPlus),
                label: const Text('Add staff'),
              ),
              if (session.can('users.sessions'))
                OutlinedButton.icon(
                  onPressed: () => openSignedInDevices(context),
                  icon: const Icon(LucideIcons.monitorSmartphone),
                  label: const Text('Signed-in devices'),
                ),
            ],
          ),
        ),
        if (!canManage)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Only an administrator can change accounts.',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          ),
        Expanded(
          child: AsyncPanel(
            value: staff,
            onRetry: () => ref.invalidate(staffProvider),
            builder: (data) {
              final users = data.users.where((user) {
                if (roleFilter != null && user.roleId != roleFilter) {
                  return false;
                }
                if (statusFilter != null && user.isActive != statusFilter) {
                  return false;
                }
                final term = search.trim().toLowerCase();
                if (term.isEmpty) return true;
                return user.fullName.toLowerCase().contains(term) ||
                    user.username.toLowerCase().contains(term) ||
                    user.email.toLowerCase().contains(term);
              }).toList();

              if (data.users.isEmpty) {
                return const EmptyState(
                  illustration: Illustrations.onboard,
                  title: 'No staff accounts',
                  message:
                      'Add the people who will use this installation. Each one '
                      'needs an email address to sign in online.',
                );
              }

              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _StaffSummary(users: data.users),
                  const SizedBox(height: 12),
                  SectionCard(
                    title: 'Staff (${users.length} of ${data.users.length})',
                    child: users.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: Text(
                                'No staff match these filters.',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          )
                        : Column(
                            children: [
                              for (final user in users)
                                EntryRow(
                                  title: user.fullName,
                                  subtitle: _subtitle(data.roles, user),
                                  trailing: canManage
                                      ? Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Switch(
                                              value: user.isActive,
                                              onChanged: (value) => _toggle(
                                                context,
                                                ref,
                                                session.user,
                                                user,
                                                value,
                                              ),
                                            ),
                                            PopupMenuButton<String>(
                                              tooltip: 'Account actions',
                                              onSelected: (value) {
                                                if (value == 'reset') {
                                                  _resetPassword(
                                                    context,
                                                    ref,
                                                    user,
                                                  );
                                                }
                                              },
                                              itemBuilder: (context) => const [
                                                PopupMenuItem(
                                                  value: 'reset',
                                                  child: ListTile(
                                                    dense: true,
                                                    leading: Icon(
                                                      LucideIcons.keyRound,
                                                      size: 18,
                                                    ),
                                                    title: Text(
                                                      'Reset password',
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        )
                                      : null,
                                ),
                            ],
                          ),
                  ),
                ],
              );
            },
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

  static String _subtitle(List<Role> roles, AppUser user) {
    final parts = <String>[
      _roleName(roles, user.roleId),
      if (user.email.isNotEmpty) user.email,
      user.isActive ? 'active' : 'disabled',
      'last login ${formatStamp(user.lastLoginAt)}',
    ];
    return parts.join(' · ');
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

    final data = await ref.read(appDataProvider.future);
    final accounts = await ref.read(cloudAccountRepositoryProvider.future);
    final hasCloud = await accounts.hasCloudSession();
    final role = await data.roles.findById(draft.roleId);

    if (!context.mounted) return;
    if (hasCloud) {
      // The new account works on any device, so the address has to belong to
      // the person: the code we email them is what proves it. A server with no
      // mail relay falls back to "continue without code" inside the dialog.
      final verification = await showEmailVerificationDialog(
        context,
        accounts: accounts,
        email: draft.email,
        purpose: EmailVerificationPurpose.staffInvite,
        name: draft.fullName,
      );
      if (!context.mounted) return;
      if (verification == EmailVerificationResult.cancelled) return;
    }

    String? error;
    await withBusyOverlay(context, () async {
      if (hasCloud) {
        // Provision the PocketBase auth account first. A staff member must be
        // able to sign in from any device, not just this one.
        error = await accounts.createStaff(
          fullName: draft.fullName,
          username: draft.username,
          email: draft.email,
          password: draft.password,
          roleCode: role?.code ?? UserRoleCode.viewer.storageKey,
        );
      } else {
        await data.users.createUser(
          username: draft.username,
          fullName: draft.fullName,
          roleId: draft.roleId,
          passwordHash: PasswordHasher.hash(draft.password),
          passwordSalt: '',
          email: draft.email,
        );
      }

      if (error == null) ref.invalidate(staffProvider);
    }, message: 'Creating staff account…');

    if (!context.mounted) return;
    if (error != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(error!), backgroundColor: AppColors.danger),
      );
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('${draft.fullName} can now sign in.')),
    );
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    AppUser? currentUser,
    AppUser user,
    bool isActive,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    if (currentUser?.id == user.id && !isActive) {
      _snack(context, 'You cannot disable the account you are using.');
      return;
    }

    final data = await ref.read(appDataProvider.future);
    if (!isActive) {
      final adminRole = await data.roles.findByCode(
        UserRoleCode.schoolAdmin.storageKey,
      );
      if (adminRole != null && user.roleId == adminRole.id) {
        final others = await data.users.otherActiveAdmins(
          adminRole.id,
          exceptUserId: user.id,
        );
        if (others == 0) {
          _snack(
            context,
            'This is the last active administrator. Promote someone else '
            'first.',
          );
          return;
        }
      }
    }

    await data.users.setActive(user.id, isActive);
    ref.invalidate(staffProvider);
  }

  Future<void> _resetPassword(
    BuildContext context,
    WidgetRef ref,
    AppUser user,
  ) async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Reset ${user.fullName}\'s password'),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'New password',
            helperText: 'At least 8 characters',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.length < 8) return;
              Navigator.of(context).pop(controller.text);
            },
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (password == null || !context.mounted) return;

    String? error;
    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final accounts = await ref.read(cloudAccountRepositoryProvider.future);
      if (await accounts.hasCloudSession()) {
        error = await accounts.resetStaffPassword(
          localUserId: user.id,
          newPassword: password,
        );
      } else {
        await data.users.setPassword(
          user.id,
          passwordHash: PasswordHasher.hash(password),
          passwordSalt: '',
        );
      }
      if (error == null) ref.invalidate(staffProvider);
    }, message: 'Resetting password…');

    if (!context.mounted) return;
    if (error != null) {
      _snack(context, error!);
      return;
    }
    _snack(context, 'Password reset. Share it with ${user.fullName}.');
  }

  static void _snack(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }
}

class _StaffSummary extends StatelessWidget {
  const _StaffSummary({required this.users});

  final List<AppUser> users;

  @override
  Widget build(BuildContext context) {
    final active = users.where((user) => user.isActive).length;
    final disabled = users.where((user) => !user.isActive).length;
    return Row(
      children: [
        Expanded(
          child: _Metric(
            label: 'Total staff',
            value: '${users.length}',
            icon: LucideIcons.users,
            color: AppColors.primary,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Metric(
            label: 'Active',
            value: '$active',
            icon: LucideIcons.userCheck,
            color: AppColors.success,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _Metric(
            label: 'Disabled',
            value: '$disabled',
            icon: LucideIcons.userX,
            color: AppColors.danger,
          ),
        ),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: AppColors.surface,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: theme.textTheme.titleLarge),
                  Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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
        MediaQuery.of(context).viewPadding.bottom +
            16 +
            MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New staff account', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'The account is created in PocketBase, so it works on any device.',
            style: theme.textTheme.bodySmall,
          ),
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
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      helperText: 'Used for local sign-in on this computer',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      helperText: 'Required for PocketBase sign-in',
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
                        DropdownMenuItem(
                          value: role.id,
                          child: Text(role.name),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _roleId = value ?? _roleId),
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
                      setState(
                        () => _error = 'Name and username are required.',
                      );
                      return;
                    }
                    if (_email.text.trim().isEmpty ||
                        !_email.text.contains('@')) {
                      setState(
                        () => _error =
                            'Enter the email address the staff member will use.',
                      );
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
                        email: _email.text.trim().toLowerCase(),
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
