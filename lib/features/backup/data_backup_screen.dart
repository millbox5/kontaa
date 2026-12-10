import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/services/backup/kontaa_backup.dart';

class DataBackupScreen extends ConsumerStatefulWidget {
  const DataBackupScreen({super.key});

  @override
  ConsumerState<DataBackupScreen> createState() => _DataBackupScreenState();
}

class _DataBackupScreenState extends ConsumerState<DataBackupScreen> {
  final _passphrase = TextEditingController();
  final _confirmPassphrase = TextEditingController();
  bool _busy = false;
  String? _message;
  String? _error;

  @override
  void dispose() {
    _passphrase.dispose();
    _confirmPassphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canManageSettings = ref.watch(sessionProvider).can('settings.edit');
    return Scaffold(
      appBar: AppBar(title: const Text('School data backup')),
      body: !canManageSettings
          ? const Center(
              child: Text('Only a school administrator can manage backups.'),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Card(
                  elevation: 0,
                  color: AppColors.surface,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          LucideIcons.shieldCheck,
                          color: AppColors.primary,
                          size: 32,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Encrypted, portable school records',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Backups include school, stock, requisitions, staff profiles '
                          'and audit records. Choose a strong passphrase and keep it '
                          'somewhere safe: Kontaa cannot recover it.',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Login passwords, device identity, licences and session '
                          'tokens are not included. Restoring replaces the school '
                          'records on this installation; sign in online afterwards '
                          'to refresh account details. Re-create any user accounts '
                          'that had not synced before the backup.',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passphrase,
                  obscureText: true,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Backup passphrase',
                    helperText:
                        'Use at least 10 characters; required to restore.',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmPassphrase,
                  obscureText: true,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Confirm passphrase',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _export,
                      icon: const Icon(LucideIcons.download),
                      label: const Text('Create encrypted backup'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _restore,
                      icon: const Icon(LucideIcons.upload),
                      label: const Text('Restore from backup'),
                    ),
                  ],
                ),
                if (_busy) ...[
                  const SizedBox(height: 20),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  const Text('Preparing school records…'),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  _ResultCard(error: true, message: _error!),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 16),
                  _ResultCard(message: _message!),
                ],
              ],
            ),
    );
  }

  Future<void> _export() async {
    if (!_validatePassphrase(confirm: true)) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final data = await ref.read(appDataProvider.future);
      final bytes = await KontaaBackup.create(data, _passphrase.text);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save encrypted Kontaa backup',
        fileName: 'kontaa-school-backup.kontaa',
        type: FileType.custom,
        allowedExtensions: const ['kontaa'],
        bytes: bytes,
      );
      if (path == null) return;
      if (mounted) {
        setState(() => _message = 'Encrypted backup saved to $path');
      }
    } on KontaaBackupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) setState(() => _error = 'Backup failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (!_validatePassphrase(confirm: false)) return;
    try {
      final selection = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose a Kontaa backup',
        type: FileType.custom,
        allowedExtensions: const ['kontaa'],
        withData: true,
      );
      if (selection == null || selection.files.isEmpty) return;
      final selected = selection.files.single;
      final bytes =
          selected.bytes ??
          (selected.path == null
              ? null
              : await File(selected.path!).readAsBytes());
      if (bytes == null) {
        throw const KontaaBackupException(
          'The selected file could not be read.',
        );
      }
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace this installation’s school records?'),
          content: Text(
            'Restoring “${selected.name}” replaces local school records. '
            'A private encrypted safety copy will be saved first. '
            'Device identity, licence and sign-in settings stay on this device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Back up and restore'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      setState(() {
        _busy = true;
        _error = null;
        _message = null;
      });
      final data = await ref.read(appDataProvider.future);
      final safetyCopy = await KontaaBackup.saveSafetyCopy(
        data,
        _passphrase.text,
      );
      final summary = await KontaaBackup.restore(data, bytes, _passphrase.text);
      ref.read(dataVersionProvider.notifier).state++;
      ref.read(sessionProvider.notifier).signOut();
      ref.read(schoolProvider.notifier).state = await data.school.current();
      if (mounted) {
        setState(
          () => _message =
              'Restored ${summary.recordCount} records for '
              '${summary.schoolName.isEmpty ? 'the school' : summary.schoolName}. '
              'Safety copy: ${safetyCopy.path}. Sign in online to refresh '
              'account details.',
        );
      }
    } on KontaaBackupException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) setState(() => _error = 'Restore failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _validatePassphrase({required bool confirm}) {
    if (_passphrase.text.trim().length < 10) {
      setState(() {
        _error = 'Use a backup passphrase with at least 10 characters.';
        _message = null;
      });
      return false;
    }
    if (confirm && _passphrase.text != _confirmPassphrase.text) {
      setState(() {
        _error = 'The passphrases do not match.';
        _message = null;
      });
      return false;
    }
    return true;
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.message, this.error = false});

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: error ? AppColors.danger.withValues(alpha: 0.08) : AppColors.surface,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: SelectableText(message),
    ),
  );
}
