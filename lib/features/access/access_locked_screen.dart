import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/access/access_providers.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart'
    show cloudAccountRepositoryProvider;
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/access/access_guard.dart';

/// Shown instead of the whole app while an operator has paused the school or
/// deactivated this account. Lifts by itself within minutes of being restored.
class AccessLockedScreen extends ConsumerStatefulWidget {
  const AccessLockedScreen({super.key, required this.block});

  final AccessBlock block;

  @override
  ConsumerState<AccessLockedScreen> createState() => _AccessLockedScreenState();
}

class _AccessLockedScreenState extends ConsumerState<AccessLockedScreen> {
  bool _checking = false;
  String _note = '';

  Future<void> _checkAgain() async {
    setState(() {
      _checking = true;
      _note = '';
    });
    final result = await ref.read(accessGuardProvider.notifier).checkNow();
    if (!mounted) return;
    final time = TimeOfDay.now().format(context);
    setState(() {
      _checking = false;
      _note = switch (result) {
        AccessCheck.blocked => 'Still blocked (checked at $time).',
        AccessCheck.unknown =>
          widget.block.scope == AccessScope.account
              ? 'Could not confirm with the server. If you were reactivated, '
                    'sign in again.'
              : 'The server could not be reached. Check the internet '
                    'connection.',
        AccessCheck.allowed => '',
      };
    });
  }

  Future<void> _signOut() async {
    final accounts = await ref.read(cloudAccountRepositoryProvider.future);
    await accounts.signOut();
    ref.read(sessionProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final school = block.scope == AccessScope.school;
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            elevation: 0,
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.dividerColor),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.10),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      school ? LucideIcons.building2 : LucideIcons.userX,
                      color: AppColors.danger,
                      size: 30,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    block.title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    block.message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Everything recorded on this computer is kept and will '
                    'sync again once access is restored. This screen checks '
                    'every few seconds and opens the app by itself the moment '
                    'that happens.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _checking ? null : _checkAgain,
                        icon: _checking
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(LucideIcons.refreshCw, size: 18),
                        label: const Text('Check again'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _signOut,
                        icon: const Icon(LucideIcons.logOut, size: 18),
                        label: Text(
                          school ? 'Sign out' : 'Sign in as someone else',
                        ),
                      ),
                    ],
                  ),
                  if (_note.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      _note,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
