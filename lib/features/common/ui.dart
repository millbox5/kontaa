import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/skeleton.dart';
import 'package:kontaa/features/shell/destinations.dart';

/// Renders an [AsyncValue] with a shimmering skeleton while loading and one
/// consistent error panel on failure.
class AsyncPanel<T> extends StatelessWidget {
  const AsyncPanel({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.skeleton,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;

  /// Shown while loading; defaults to a list-shaped [ListSkeleton].
  final Widget? skeleton;

  @override
  Widget build(BuildContext context) {
    // Stale-while-refresh. A background reload would otherwise drop every
    // screen back to a skeleton for the length of a sync, which reads as a
    // crash to a user who was watching their data. Keep the previous value and
    // mark the refresh with a hairline strip; the skeleton is for a cold load
    // with nothing to show yet, and the error panel only when there is no
    // earlier value to fall back on.
    if (value.hasValue) {
      final child = builder(value.requireValue);
      if (!value.isLoading) return child;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          const PositionedDirectional(
            top: 0,
            start: 0,
            end: 0,
            child: LinearProgressIndicator(minHeight: 2),
          ),
        ],
      );
    }

    if (value.isLoading) return skeleton ?? const ListSkeleton();

    return EmptyState(
      illustration: Illustrations.error,
      title: 'Could not load this',
      message: 'Something went wrong. Please try again.',
      action: onRetry == null
          ? null
          : FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(LucideIcons.refreshCw),
              label: const Text('Retry'),
            ),
    );
  }
}

/// The "there is nothing here yet" panel, with an optional call to action.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.icon,
    required this.title,
    this.message = '',
    this.action,
    this.illustration,
  }) : assert(
         illustration != null || icon != null,
         'Provide an icon or an illustration',
       );

  final IconData? icon;

  /// Optional bundled SVG asset shown above the title instead of [icon].
  final String? illustration;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (illustration case final String asset)
              AppIllustration(asset)
            else
              Icon(icon, size: 48, color: AppColors.textDisabled),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.titleMedium),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// A titled card, so every list screen looks the same.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 0,
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                if (trailing case final Widget t) t,
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

/// One description of a text field in a [showFormDialog].
class FormFieldSpec {
  const FormFieldSpec(
    this.key,
    this.label, {
    this.required = true,
    this.obscure = false,
    this.initial = '',
    this.hint = '',
    this.numeric = false,
    this.maxLines = 1,
  });

  final String key;
  final String label;
  final bool required;
  final bool obscure;
  final String initial;
  final String hint;
  final bool numeric;
  final int maxLines;
}

/// A tiny form bottom sheet. Returns entered values, or null when backed out.
Future<Map<String, String>?> showFormDialog(
  BuildContext context, {
  required String title,
  required List<FormFieldSpec> fields,
  String submitLabel = 'Save',
  String description = '',
}) {
  return showModalBottomSheet<Map<String, String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _FormSheet(
      title: title,
      description: description,
      fields: fields,
      submitLabel: submitLabel,
    ),
  );
}

class _FormSheet extends StatefulWidget {
  const _FormSheet({
    required this.title,
    required this.description,
    required this.fields,
    required this.submitLabel,
  });

  final String title;
  final String description;
  final List<FormFieldSpec> fields;
  final String submitLabel;

  @override
  State<_FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<_FormSheet> {
  late final Map<String, TextEditingController> _controllers = {
    for (final field in widget.fields)
      field.key: TextEditingController(text: field.initial),
  };
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final values = <String, String>{};
    for (final field in widget.fields) {
      final text = _controllers[field.key]!.text.trim();
      if (field.required && text.isEmpty) {
        setState(() => _error = '${field.label} is required.');
        return;
      }
      values[field.key] = text;
    }
    Navigator.of(context).pop(values);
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
          Text(widget.title, style: theme.textTheme.titleLarge),
          if (widget.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(widget.description, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final field in widget.fields) ...[
                    TextField(
                      controller: _controllers[field.key],
                      obscureText: field.obscure,
                      keyboardType: field.numeric
                          ? const TextInputType.numberWithOptions(
                              signed: false,
                              decimal: false,
                            )
                          : TextInputType.text,
                      maxLines: field.maxLines,
                      decoration: InputDecoration(
                        labelText: field.label,
                        hintText: field.hint.isEmpty ? null : field.hint,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_error != null) ...[
                    Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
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
                  onPressed: _submit,
                  child: Text(widget.submitLabel),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Asks the user to confirm a destructive action, as a bottom sheet.
///
/// Returns true only when they explicitly confirm; anything else (backing out,
/// dragging the sheet away) counts as "no".
Future<bool> showConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final accent = destructive ? AppColors.danger : theme.colorScheme.primary;

      return Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.of(ctx).viewPadding.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(message, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: accent),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: Text(confirmLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
  return confirmed ?? false;
}

/// A one-line list row used by every register screen.
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.title,
    this.subtitle = '',
    this.trailing,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListTile(
      dense: true,
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(title, style: theme.textTheme.bodyMedium),
      subtitle: subtitle.isEmpty
          ? null
          : Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
      trailing: trailing,
    );
  }
}

/// Groups thousands so money stays readable.
String formatAmount(num value) {
  final rounded = value.round().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < rounded.length; i++) {
    if (i > 0 && (rounded.length - i) % 3 == 0) buffer.write(',');
    buffer.write(rounded[i]);
  }
  return buffer.toString();
}

/// `2026-10-17 09:12`, short enough for a table row.
String formatStamp(DateTime? value) {
  if (value == null) return '—';
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// A plain-language explanation of why writing is not allowed right now.
String licenceBlockedMessage(LicenceState? licence) {
  if (licence == null || licence.status == LicenseStatus.unlicensed) {
    return 'This installation is not activated. '
        'Activate the licence or contact your admin.';
  }
  if (licence.status == LicenseStatus.expired) {
    return 'The licence has expired. '
        'Activate a new licence or contact your admin.';
  }
  if (licence.message.isNotEmpty) return licence.message;
  return 'This action needs an active licence. '
      'Activate the licence or contact your admin.';
}

/// Runs before any create/update/delete action.
///
/// Returns true when the licence permits writing. When it does not, it shows a
/// sheet telling the user to activate the licence or contact their admin, and
/// returns false so the caller can abort the action.
bool ensureLicenceWritable(BuildContext context, WidgetRef ref) {
  final session = ref.read(sessionProvider);
  if (!context.mounted) return false;
  if (session.licenceAllowsWrite) return true;
  showLicenceBlockedSheet(context, ref, session.licence);
  return false;
}

/// The "activate the licence or contact your admin" sheet.
Future<void> showLicenceBlockedSheet(
  BuildContext context,
  WidgetRef ref,
  LicenceState? licence,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.of(ctx).viewPadding.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.lock, color: AppColors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Licence needed',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              licenceBlockedMessage(licence),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Not now'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      ref.read(shellDestinationProvider.notifier).state =
                          ShellDestination.licence;
                    },
                    icon: const Icon(LucideIcons.shieldCheck),
                    label: const Text('Activate'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
