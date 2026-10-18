import 'package:flutter/material.dart';

/// Visual style of a [BusyButton].
enum BusyButtonVariant { filled, outlined, tonal, text }

/// A button that shows a spinner and ignores taps while its async action runs.
///
/// Prevents double-submits and gives immediate feedback on any action:
/// approvals, sync runs, retries, and so on.
class BusyButton extends StatefulWidget {
  const BusyButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.variant = BusyButtonVariant.filled,
    this.busyLabel,
  });

  /// Runs the action; the button is busy until the future completes.
  final Future<void> Function()? onPressed;
  final Widget label;
  final Widget? icon;
  final BusyButtonVariant variant;

  /// Shown in place of [label] while busy (e.g. "Syncing…").
  final String? busyLabel;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() async {
    final action = widget.onPressed;
    if (action == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.onPressed != null && !_busy;

    final spinnerColor = switch (widget.variant) {
      BusyButtonVariant.filled => theme.colorScheme.onPrimary,
      _ => theme.colorScheme.primary,
    };
    final icon = _busy
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: spinnerColor,
            ),
          )
        : widget.icon;

    final label = _busy && widget.busyLabel != null
        ? Text(widget.busyLabel!)
        : widget.label;

    final onPressed = enabled ? _run : null;

    final ButtonStyle? style = switch (widget.variant) {
      BusyButtonVariant.filled => FilledButton.styleFrom(
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
        ),
      _ => null,
    };

    return switch (widget.variant) {
      BusyButtonVariant.filled =>
        icon != null ? FilledButton.icon(
          onPressed: onPressed,
          style: style,
          icon: icon,
          label: label,
        ) : FilledButton(
          onPressed: onPressed,
          style: style,
          child: label,
        ),
      BusyButtonVariant.outlined =>
        icon != null ? OutlinedButton.icon(
          onPressed: onPressed,
          icon: icon,
          label: label,
        ) : OutlinedButton(
          onPressed: onPressed,
          child: label,
        ),
      BusyButtonVariant.tonal =>
        icon != null ? FilledButton.tonalIcon(
          onPressed: onPressed,
          icon: icon,
          label: label,
        ) : FilledButton.tonal(
          onPressed: onPressed,
          child: label,
        ),
      BusyButtonVariant.text =>
        icon != null ? TextButton.icon(
          onPressed: onPressed,
          icon: icon,
          label: label,
        ) : TextButton(
          onPressed: onPressed,
          child: label,
        ),
    };
  }
}

/// Runs [action] while a full-screen loader blocks the UI behind it.
///
/// Use after a sheet or dialog closes and the real work (saving, syncing)
/// starts, so the user sees a proper loader instead of a dead-looking app.
Future<T> withBusyOverlay<T>(
  BuildContext context,
  Future<T> Function() action, {
  String message = 'Working…',
}) async {
  final entry = OverlayEntry(
    builder: (_) => _BusyOverlay(message: message),
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
  try {
    return await action();
  } finally {
    entry.remove();
  }
}

class _BusyOverlay extends StatelessWidget {
  const _BusyOverlay({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Stack(
      fit: StackFit.expand,
      children: [
        ModalBarrier(
          dismissible: false,
          color: Colors.black.withValues(alpha: 0.35),
        ),
        Center(
          child: Material(
            color: theme.brightness == Brightness.dark
                ? theme.colorScheme.surfaceContainerHigh
                : theme.colorScheme.surface,
            elevation: 8,
            borderRadius: BorderRadius.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(height: 18),
                  Text(message, style: theme.textTheme.titleSmall),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
