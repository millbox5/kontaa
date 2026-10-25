import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/auth/cloud_account_repository.dart';

/// What the user did with the verification prompt.
enum EmailVerificationResult {
  /// The code was accepted; the address is now marked verified on this device.
  verified,

  /// The user declined, or the server could not send a code. The caller may
  /// continue, but must not treat the address as verified.
  skipped,

  /// The caller must abort (used when a staff email could not be confirmed).
  cancelled,
}

/// Why a code is being sent. Matches the wording the backend uses.
enum EmailVerificationPurpose {
  verifyEmail('verify_email'),
  staffInvite('staff_invite');

  const EmailVerificationPurpose(this.wireName);

  final String wireName;
}

/// Asks the user for the six-digit code sent to [email].
///
/// The code is requested as soon as the dialog opens, so the person can switch
/// to their inbox while it is on screen. A failed request is reported inside
/// the dialog rather than thrown at the caller: a school server that cannot
/// send mail must not stop a sign-in that already succeeded.
Future<EmailVerificationResult> showEmailVerificationDialog(
  BuildContext context, {
  required EmailVerifier accounts,
  required String email,
  required EmailVerificationPurpose purpose,
  String name = '',
}) async {
  final result = await showDialog<EmailVerificationResult>(
    context: context,
    barrierDismissible: false,
    builder: (context) => EmailVerificationDialog(
      accounts: accounts,
      email: email,
      purpose: purpose,
      name: name,
    ),
  );
  return result ?? EmailVerificationResult.cancelled;
}

class EmailVerificationDialog extends StatefulWidget {
  const EmailVerificationDialog({
    super.key,
    required this.accounts,
    required this.email,
    required this.purpose,
    this.name = '',
  });

  final EmailVerifier accounts;
  final String email;
  final EmailVerificationPurpose purpose;
  final String name;

  @override
  State<EmailVerificationDialog> createState() =>
      _EmailVerificationDialogState();
}

class _EmailVerificationDialogState extends State<EmailVerificationDialog> {
  static const int _resendCooldownSeconds = 45;

  final _code = TextEditingController();
  Timer? _ticker;

  VerificationCodeTicket? _ticket;
  bool _sending = false;
  bool _verifying = false;
  bool _sendFailed = false;
  int _cooldown = 0;
  String? _error;

  bool get _inviting => widget.purpose == EmailVerificationPurpose.staffInvite;

  /// Whether the caller can go on without a code.
  ///
  /// Once a code request is on its way, entering it is the only way forward:
  /// skipping would let an unconfirmed address through and defeat the point of
  /// the prompt. The bypass appears only when the server could not send a code
  /// at all, where blocking would make the app unusable.
  bool get _canContinueWithoutCode =>
      _sendFailed || (_ticket != null && !_ticket!.emailed);

  String get _secondaryLabel {
    if (_canContinueWithoutCode) {
      return _ticket == null ? 'Continue without code' : 'Not now';
    }
    return 'Cancel';
  }

  @override
  void initState() {
    super.initState();
    _requestCode();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _requestCode() async {
    if (_sending || _cooldown > 0) return;
    setState(() {
      _sending = true;
      _sendFailed = false;
      _error = null;
    });

    try {
      final ticket = await widget.accounts.requestVerificationCode(
        email: widget.email,
        purpose: widget.purpose.wireName,
        name: widget.name,
      );
      if (!mounted) return;
      setState(() {
        _ticket = ticket;
        _sending = false;
      });
      _startCooldown();
    } on ServerException catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _sendFailed = true;
        _error = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _sendFailed = true;
        _error = 'Could not ask the server for a code. Check the connection.';
      });
    }
  }

  void _startCooldown() {
    _ticker?.cancel();
    setState(() => _cooldown = _resendCooldownSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _cooldown = _cooldown > 0 ? _cooldown - 1 : 0);
      if (_cooldown == 0) timer.cancel();
    });
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length < 4) {
      setState(() => _error = 'Enter the code from the email.');
      return;
    }

    setState(() {
      _verifying = true;
      _error = null;
    });

    final failure = await widget.accounts.verifyEmailCode(
      email: widget.email,
      code: code,
    );
    if (!mounted) return;

    if (failure != null) {
      setState(() {
        _verifying = false;
        _error = failure;
      });
      return;
    }

    await widget.accounts.markEmailVerifiedLocally(widget.email);
    if (!mounted) return;
    Navigator.of(context).pop(EmailVerificationResult.verified);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ticket = _ticket;
    final minutes = ticket == null
        ? 5
        : (ticket.expiresInSeconds / 60).ceil().clamp(1, 60);

    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _BrandHeader(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _inviting
                            ? 'Confirm the staff email'
                            : 'Verify your email',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _inviting
                            ? 'Ask ${widget.name.isEmpty ? 'your new staff member' : widget.name} '
                                  'for the 6-digit code we sent to '
                                  '${widget.email}, then enter it here.'
                            : 'We sent a 6-digit code to ${widget.email}. '
                                  'Enter it to confirm this is your inbox.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: _code,
                        autofocus: true,
                        enabled: !_sending && ticket != null && !_verifying,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        maxLength: 6,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: theme.textTheme.headlineSmall?.copyWith(
                          letterSpacing: 10,
                          fontWeight: FontWeight.w700,
                        ),
                        onSubmitted: (_) => _verify(),
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: '000000',
                          hintStyle: const TextStyle(
                            letterSpacing: 10,
                            color: AppColors.textDisabled,
                          ),
                          filled: true,
                          fillColor: AppColors.surfaceAlt,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (ticket?.devCode != null) ...[
                        const SizedBox(height: 10),
                        _Notice(
                          icon: LucideIcons.terminal,
                          color: AppColors.info,
                          message:
                              'Development server. No email was sent; the code '
                              'is ${ticket!.devCode}.',
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        _Notice(
                          icon: LucideIcons.alertCircle,
                          color: AppColors.danger,
                          message: _error!,
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ticket == null
                                  ? 'Waiting for the server to send a code.'
                                  : 'The code expires in $minutes minutes.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          if (ticket != null)
                            TextButton(
                              onPressed: _sending || _cooldown > 0
                                  ? null
                                  : _requestCode,
                              child: Text(
                                _cooldown > 0
                                    ? 'Resend in ${_cooldown}s'
                                    : 'Resend code',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _verifying
                                    ? null
                                    : () => Navigator.of(context).pop(
                                        _canContinueWithoutCode
                                            ? EmailVerificationResult.skipped
                                            : EmailVerificationResult.cancelled,
                                      ),
                                child: Text(
                                  _secondaryLabel,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: _sending || _verifying
                                ? null
                                : (ticket == null ? _requestCode : _verify),
                            icon: _sending || _verifying
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Icon(
                                    ticket == null
                                        ? LucideIcons.refreshCw
                                        : LucideIcons.check,
                                    size: 18,
                                  ),
                            label: Text(
                              ticket == null ? 'Try again' : 'Verify',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.logoGreen, Color(0xFF4E8311)],
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Image.asset(
              AppConstants.markAsset,
              height: 30,
              width: 30,
              filterQuality: FilterQuality.high,
              errorBuilder: (context, error, stackTrace) => const Icon(
                LucideIcons.shieldCheck,
                size: 30,
                color: AppColors.logoGreen,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'KONTAA',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.4,
                  ),
                ),
                Text(
                  'Rwanda Schools Stock Management',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 11.5,
                    letterSpacing: 0.2,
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

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontSize: 12.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
