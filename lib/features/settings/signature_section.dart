import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/images/image_tools.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/sync_controller.dart';
import 'package:kontaa/services/profile/profile_uploads.dart';

/// The signed-in person's own row, read fresh so a new signature shows at once.
final myProfileProvider = FutureProvider<AppUser?>((ref) async {
  ref.watch(dataVersionProvider);
  final id = ref.watch(sessionProvider.select((s) => s.user?.id));
  if (id == null) return null;
  final data = await ref.watch(appDataProvider.future);
  return data.users.findById(id);
});

/// "My signature": the image printed above the person's name on the
/// requisition form, and the position printed under it.
class SignatureSection extends ConsumerWidget {
  const SignatureSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(myProfileProvider);
    final user = profile.value;
    if (user == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final signature = _decode(user.signature);

    return SectionCard(
      title: 'My signature',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Printed above your name on requisition forms you raise or sign. '
            'Sign on white paper, take a clear photo, and upload it: the paper '
            'is removed automatically.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(12),
            child: signature == null
                ? Text(
                    'No signature yet',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  )
                : Image.memory(signature, fit: BoxFit.contain),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _upload(context, ref, user),
                icon: const Icon(LucideIcons.upload, size: 16),
                label: Text(
                  signature == null ? 'Upload signature' : 'Replace signature',
                ),
              ),
              if (signature != null)
                TextButton.icon(
                  onPressed: () => _save(context, ref, user, null),
                  icon: const Icon(LucideIcons.trash2, size: 16),
                  label: const Text('Remove'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          EntryRow(
            title: 'Position on documents',
            subtitle: user.jobTitle.isEmpty
                ? 'Not set — e.g. Workshop Assistant'
                : user.jobTitle,
            trailing: const Text('Change'),
            onTap: () => _editTitle(context, ref, user),
          ),
        ],
      ),
    );
  }

  static Uint8List? _decode(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }

  Future<void> _upload(
    BuildContext context,
    WidgetRef ref,
    AppUser user,
  ) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null) return;
    final bytes =
        file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null) {
      if (context.mounted) _say(context, 'That file could not be read.');
      return;
    }
    if (bytes.length > 15 * 1024 * 1024) {
      if (context.mounted) _say(context, 'Use an image under 15 MB.');
      return;
    }

    Uint8List cleaned;
    try {
      cleaned = await ImageTools.cleanSignature(bytes);
    } on Object catch (error) {
      if (context.mounted) {
        _say(
          context,
          error is FormatException
              ? '${error.message} Sign with a dark pen on white paper.'
              : 'Could not read that image.',
        );
      }
      return;
    }
    if (!context.mounted) return;

    final keep = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Use this signature?'),
        content: Container(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 200),
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: Image.memory(cleaned, fit: BoxFit.contain),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Try another photo'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Use it'),
          ),
        ],
      ),
    );
    if (keep != true || !context.mounted) return;
    await _save(context, ref, user, base64Encode(cleaned));
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    AppUser user,
    String? signature,
  ) async {
    final failure = await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final accounts = await ref.read(cloudAccountRepositoryProvider.future);
      return ProfileUploads.saveSignature(
        data,
        accounts,
        userId: user.id,
        signature: signature,
      );
    }, message: 'Saving signature…');
    ref.invalidate(myProfileProvider);
    ref.read(dataVersionProvider.notifier).state++;
    if (!context.mounted) return;
    _say(
      context,
      failure == null
          ? (signature == null ? 'Signature removed.' : 'Signature saved.')
          : 'Saved on this computer. $failure',
    );
  }

  Future<void> _editTitle(
    BuildContext context,
    WidgetRef ref,
    AppUser user,
  ) async {
    final values = await showFormDialog(
      context,
      title: 'Position on documents',
      fields: [
        FormFieldSpec(
          'title',
          'Your position',
          initial: user.jobTitle,
          hint: 'e.g. Workshop Assistant',
          required: false,
        ),
      ],
      submitLabel: 'Save',
    );
    if (values == null || !context.mounted) return;
    final data = await ref.read(appDataProvider.future);
    final current = await data.users.findById(user.id);
    if (current == null) return;
    await data.users.save(
      current.copyWith(
        jobTitle: values['title']!.trim(),
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    ref.invalidate(myProfileProvider);
    ref.read(syncCoordinatorProvider).triggerAutoSync();
  }

  void _say(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }
}

/// "My account": the signature and position of whoever is signed in. Open to
/// every role — a teacher or a department head who cannot see Settings still
/// signs requisition forms.
Future<void> openMyAccountSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final session = ref.watch(sessionProvider);
        final theme = Theme.of(context);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.of(context).viewPadding.bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(session.displayName, style: theme.textTheme.titleLarge),
              if (session.role != null)
                Text(
                  session.role!.name,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              const SizedBox(height: 12),
              const SignatureSection(),
            ],
          ),
        );
      },
    ),
  );
}
