import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

/// Where the school's staff are signed in, from the server.
final signedInDevicesProvider =
    FutureProvider.autoDispose<List<Map<String, Object?>>>((ref) async {
      final client = _client(
        await ref.read(appDataProvider.future),
        ref.read(appConfigProvider),
      );
      final body = await client.getJson('/api/v1/sessions');
      final rows = body['sessions'];
      return rows is List
          ? [
              for (final row in rows)
                if (row is Map) row.map((k, v) => MapEntry(k.toString(), v)),
            ]
          : const [];
    });

DioClient _client(AppData data, AppConfig config) {
  return DioClient(
    config: config,
    timeout: const Duration(seconds: 15),
    tokenProvider: () => data.school.setting(AuthStorageKeys.token),
  );
}

/// Lists signed-in devices and lets an administrator sign one out.
Future<void> openSignedInDevices(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _SessionsSheet(),
  );
}

class _SessionsSheet extends ConsumerWidget {
  const _SessionsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sessions = ref.watch(signedInDevicesProvider);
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
          Text('Signed-in devices', style: theme.textTheme.titleLarge),
          Text(
            'Each account can be signed in on one computer at a time. Signing '
            'a device out stops it syncing until someone signs in again.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: sessions.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  error is AppException
                      ? error.message
                      : 'Could not reach the server. This list needs a '
                            'connection.',
                ),
              ),
              data: (rows) => rows.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('Nobody is signed in on another device.'),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final row in rows)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              LucideIcons.monitorSmartphone,
                              color: row['live'] == true
                                  ? AppColors.success
                                  : AppColors.textDisabled,
                            ),
                            title: Text(
                              '${row['userName'] ?? ''} · ${row['device'] ?? ''}',
                            ),
                            subtitle: Text(
                              [
                                row['email']?.toString() ?? '',
                                row['live'] == true
                                    ? 'active now'
                                    : 'last seen ${row['lastSeenAt']}',
                                if ((row['appVersion'] ?? '') != '')
                                  'v${row['appVersion']}',
                              ].where((s) => s.isNotEmpty).join(' · '),
                            ),
                            trailing: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.danger,
                              ),
                              onPressed: () => _signOut(context, ref, row),
                              child: const Text('Sign out'),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _signOut(
    BuildContext context,
    WidgetRef ref,
    Map<String, Object?> row,
  ) async {
    final ok = await showConfirmSheet(
      context,
      title: 'Sign out ${row['device']}?',
      message:
          '${row['userName']} will have to sign in again on that computer. '
          'Nothing saved there is lost.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      final client = _client(
        await ref.read(appDataProvider.future),
        ref.read(appConfigProvider),
      );
      await client.postJson('/api/v1/sessions/${row['id']}/revoke', const {});
      ref.invalidate(signedInDevicesProvider);
    } on AppException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}
