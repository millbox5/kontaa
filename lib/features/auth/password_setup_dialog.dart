import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/auth/cloud_account_repository.dart';

/// Why someone is choosing a password.
enum PasswordSetupReason {
  /// An administrator added them (for example as a department signer) and
  /// they are signing in for the first time.
  firstSignIn('password_setup'),

  /// They forgot their password.
  reset('password_reset');

  const PasswordSetupReason(this.wireName);

  final String wireName;
}

/// Emails a code to [email], then lets its owner choose a password.
///
/// Returns the new password once the server accepted it, so the caller can
/// sign in straight away; null when the person gave up.
Future<String?> showPasswordSetupDialog(
  BuildContext context, {
  required CloudAccountRepository accounts,
  required String email,
  required PasswordSetupReason reason,
}) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _PasswordSetupDialog(accounts: accounts, email: email, reason: reason),
);

class _PasswordSetupDialog extends StatefulWidget {
  const _PasswordSetupDialog({
    required this.accounts,
    required this.email,
    required this.reason,
  });

  final CloudAccountRepository accounts;
  final String email;
  final PasswordSetupReason reason;

  @override
  State<_PasswordSetupDialog> createState() => _PasswordSetupDialogState();
}

class _PasswordSetupDialogState extends State<_PasswordSetupDialog> {
  static const int _resendCooldownSeconds = 45;

  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  Timer? _ticker;

  bool _sending = false;
  bool _saving = false;
  bool _obscure = true;
  int _cooldown = 0;
  String? _sentMessage;
  String? _error;

  bool get _firstSignIn => widget.reason == PasswordSetupReason.firstSignIn;

  @override
  void initState() {
    super.initState();
    _requestCode();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    if (_sending || _cooldown > 0) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final ticket = await widget.accounts.requestVerificationCode(
        email: widget.email,
        purpose: widget.reason.wireName,
      );
      if (!mounted) return;
      setState(() {
        _sending = false;
        _sentMessage = ticket.emailed
            ? 'We emailed a 6-digit code to ${widget.email}.'
            : (ticket.devCode != null
                  ? 'Test server: the code is ${ticket.devCode}.'
                  : ticket.message);
      });
      _startCooldown();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = error is AppException ? error.message : error.toString();
      });
    }
  }

  void _startCooldown() {
    _ticker?.cancel();
    setState(() => _cooldown = _resendCooldownSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    final password = _password.text;
    String? problem;
    if (code.length < 4) {
      problem = 'Enter the code from the email.';
    } else if (password.length < 8) {
      problem = 'Use at least 8 characters for the password.';
    } else if (password != _confirm.text) {
      problem = 'The two passwords are not the same.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final failure = await widget.accounts.choosePassword(
      email: widget.email,
      code: code,
      password: password,
    );
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saving = false;
        _error = failure;
      });
      return;
    }
    Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: Icon(
        _firstSignIn ? LucideIcons.userCheck : LucideIcons.keyRound,
        color: AppColors.primary,
      ),
      title: Text(
        _firstSignIn ? 'Choose your password' : 'Reset your password',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _firstSignIn
                    ? 'Your school added you to Kontaa. Enter the code we '
                          'email you and choose the password you will sign in '
                          'with.'
                    : 'Enter the code we email you and choose a new password.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (_sending)
                const LinearProgressIndicator()
              else if (_sentMessage != null)
                Text(
                  _sentMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.info,
                  ),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: const InputDecoration(labelText: 'Code'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: 'New password',
                  helperText: 'At least 8 characters',
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirm,
                obscureText: _obscure,
                onSubmitted: (_) => _save(),
                decoration: const InputDecoration(
                  labelText: 'Repeat the password',
                ),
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
              const SizedBox(height: 4),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _sending || _cooldown > 0 ? null : _requestCode,
                  child: Text(
                    _cooldown > 0
                        ? 'Send a new code in ${_cooldown}s'
                        : 'Send a new code',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 16,
                  width: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save password'),
        ),
      ],
    );
  }
}
