import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:kontaa/services/licence/phone_pairing_code.dart';
import 'package:kontaa/services/licence/server_licence_api.dart';

/// Phones join a computer's licence by scanning a QR code it shows.
bool get isPhone => Platform.isAndroid || Platform.isIOS;

/// On a licensed computer: show a QR code that activates a phone.
class AddPhoneCard extends StatelessWidget {
  const AddPhoneCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      title: 'Use this licence on a phone',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Show a QR code here and scan it with Kontaa on the phone '
            '(Licence → Scan the computer\'s QR code). The phone joins this '
            'licence without using a computer seat, and the administrator '
            'sees it on the admin panel.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const _PairingQrDialog(),
            ),
            icon: const Icon(LucideIcons.qrCode, size: 18),
            label: const Text('Show QR code for a phone'),
          ),
        ],
      ),
    );
  }
}

class _PairingQrDialog extends ConsumerStatefulWidget {
  const _PairingQrDialog();

  @override
  ConsumerState<_PairingQrDialog> createState() => _PairingQrDialogState();
}

class _PairingQrDialogState extends ConsumerState<_PairingQrDialog> {
  PhonePairingTicket? _ticket;
  String? _error;
  bool _loading = true;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    // Counts the code's minutes down, and offers a new one when it runs out.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final service = await ref.read(licenceServiceProvider.future);
    final result = await service.startPhonePairing();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _ticket = result.ticket;
      _error = switch (result.error) {
        null => null,
        LicenceKeyError.reactivationRequired =>
          'Phones can be added only from a licence activated with a six-digit '
              'code or a Mobile Money payment.',
        final error => error.message,
      };
    });
  }

  Duration? get _left {
    final expires = _ticket?.expiresAt;
    if (expires == null) return null;
    final left = expires.difference(DateTime.now().toUtc());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ticket = _ticket;
    final left = _left;
    final expired = left == Duration.zero;

    final Widget body;
    if (_loading) {
      body = const SizedBox(
        height: 260,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (_error != null || ticket == null) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(_error ?? 'The QR code could not be created.'),
      );
    } else {
      final data = PhonePairingCode.encode(
        token: ticket.token,
        schoolCode: ticket.schoolCode,
        schoolName: ticket.schoolName,
      );
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SizedBox(
              width: 240,
              height: 240,
              child: Opacity(
                opacity: expired ? 0.15 : 1,
                child: PrettyQrView.data(
                  data: data,
                  errorCorrectLevel: QrErrorCorrectLevel.M,
                  decoration: const PrettyQrDecoration(
                    shape: PrettyQrSmoothSymbol(color: Color(0xFF111111)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(ticket.schoolName, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            expired
                ? 'This code has expired.'
                : 'Works once, for ${left!.inMinutes}:'
                      '${(left.inSeconds % 60).toString().padLeft(2, '0')} more.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: expired ? AppColors.danger : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Phones on this licence: ${ticket.phonesUsed} of '
            '${ticket.phonesAllowed}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Text('Scan with the phone'),
      content: SizedBox(width: 320, child: body),
      actions: [
        TextButton(
          onPressed: _loading ? null : _load,
          child: const Text('New code'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// On a phone: activate by scanning the QR code a licensed computer shows.
class ScanComputerCard extends ConsumerStatefulWidget {
  const ScanComputerCard({super.key, required this.hasLicence});

  final bool hasLicence;

  @override
  ConsumerState<ScanComputerCard> createState() => _ScanComputerCardState();
}

class _ScanComputerCardState extends ConsumerState<ScanComputerCard> {
  bool _busy = false;

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scan() async {
    final scanned = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));
    if (scanned == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final service = await ref.read(licenceServiceProvider.future);
      final result = await service.activateFromPairing(scanned);
      if (!mounted) return;
      if (!result.succeeded) {
        _snack(result.message);
        return;
      }
      ref.invalidate(licenceStateProvider);
      ref.read(sessionProvider.notifier).applyLicence(result.state!);
      final school = PhonePairingCode.schoolNameFrom(scanned);
      _snack(
        school.isEmpty
            ? 'This phone now uses the computer\'s licence.'
            : 'This phone now uses $school\'s licence.',
      );
    } catch (_) {
      if (mounted) _snack('The phone could not be activated. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      title: widget.hasLicence
          ? 'Move to another computer\'s licence'
          : 'Activate from a computer',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'On the school\'s computer, open Licence and choose "Show QR code '
            'for a phone". Then scan it here. This phone joins that '
            'computer\'s licence.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _scan,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.surface,
                    ),
                  )
                : const Icon(LucideIcons.scanLine, size: 18),
            label: const Text('Scan the computer\'s QR code'),
          ),
        ],
      ),
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _done = false;
  String? _hint;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final value = code.rawValue ?? '';
      if (PhonePairingCode.tokenFrom(value) != null) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
    if (_hint == null) {
      setState(() => _hint = 'That is not a Kontaa licence code.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan the computer\'s QR code')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Kontaa needs the camera to scan the code. Allow it in '
                            'the phone\'s settings.'
                      : 'The camera could not start: '
                            '${error.errorDetails?.message ?? error.errorCode.name}',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.center,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              _hint ?? 'Point the camera at the QR code on the computer.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ],
      ),
    );
  }
}
