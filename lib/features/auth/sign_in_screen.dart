import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/auth/cloud_account_repository.dart';
import 'package:kontaa/features/auth/email_verification_dialog.dart';
import 'package:kontaa/features/auth/password_setup_dialog.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/shell/workspace_switcher.dart';
import 'package:kontaa/features/sync/realtime_controller.dart';
import 'package:kontaa/features/sync/sync_controller.dart';
import 'package:kontaa/services/auth/auth_service.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';
import 'package:kontaa/services/licence/licence_providers.dart';

/// The account this installation needs before anything else works.
final authServiceProvider = FutureProvider<AuthService>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return AuthService(data);
});

/// PocketBase sign-in: the school account that also carries sync.
final cloudAccountRepositoryProvider = FutureProvider<CloudAccountRepository>((
  ref,
) async {
  final data = await ref.watch(appDataProvider.future);
  final config = ref.watch(appConfigProvider);
  final client = DioClient(
    config: config,
    timeout: const Duration(seconds: 15),
  );
  WorkspaceRegistry? registry;
  try {
    registry = await WorkspaceRegistry.forApplication();
  } on Object {
    registry = null;
  }
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
    config: config,
    registry: registry,
  );
});

/// How the user wants to get in.
enum SignInMethod { schoolAccount, password }

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, this.setupMode = false});

  final bool setupMode;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _fullName = TextEditingController();
  final _schoolName = TextEditingController();

  SignInMethod _method = SignInMethod.schoolAccount;
  bool _busy = false;
  bool _obscure = true;
  bool _showSetup = false;

  /// Overrides [SignInScreen.setupMode] after the user says they already have
  /// an account. Without this, a first-run screen cannot leave setup: the
  /// widget's `setupMode` is true, so setting `_showSetup` false changes
  /// nothing on screen.
  bool _forceSignIn = false;
  String? _error;
  String? _notice;

  /// What the server said about the typed email address.
  AccountExistence _existing = AccountExistence.unknown;
  Timer? _probeTimer;

  bool get _setup => !_forceSignIn && (widget.setupMode || _showSetup);

  /// A sign-up refused because the email is taken: the fix is to sign in, not
  /// to start over, so the form offers that as a single tap.
  bool get _duplicateAccountError => (_error ?? '').contains('already exists');

  /// Asks, in the background, whether this email already has an account.
  ///
  /// Debounced and never blocking: an answer only ever adds a hint, and no
  /// answer at all leaves the form exactly as it was.
  void _probeExisting(String rawEmail) {
    _probeTimer?.cancel();
    final email = rawEmail.trim().toLowerCase();
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _existing = AccountExistence.unknown);
      return;
    }
    _probeTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final repository = await ref.read(
          cloudAccountRepositoryProvider.future,
        );
        final answer = await repository.probeExistingAccount(email);
        // The field may have moved on while the probe was in flight.
        if (!mounted || email != _email.text.trim().toLowerCase()) return;
        setState(() => _existing = answer);
      } catch (error) {
        AppLogger.debug('Account probe skipped: $error');
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _showSetup = widget.setupMode;
    // Say why the user is here, e.g. "signed in on another computer".
    final notice = ref.read(signedOutNoticeProvider);
    if (notice != null && notice.isNotEmpty) {
      _notice = notice;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => ref.read(signedOutNoticeProvider.notifier).state = null,
      );
    }
  }

  @override
  void didUpdateWidget(covariant SignInScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // While signing in, a switch to another school's (possibly new) database
    // briefly reports "no accounts": do not flip the form to first-time setup.
    if (_busy) return;
    if (oldWidget.setupMode != widget.setupMode) {
      _showSetup = widget.setupMode;
      _forceSignIn = false;
    }
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _email.dispose();
    _username.dispose();
    _password.dispose();
    _fullName.dispose();
    _schoolName.dispose();
    super.dispose();
  }

  /// Lets someone choose their password with an emailed code — on their
  /// first sign-in after an administrator added them, or when they forgot
  /// it — then signs them in with it.
  Future<void> _choosePassword(PasswordSetupReason reason) async {
    final email = _email.text.trim().toLowerCase();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter your email address first.');
      return;
    }
    setState(() {
      _error = null;
      _notice = null;
    });
    final repository = await ref.read(cloudAccountRepositoryProvider.future);
    if (!mounted) return;
    final password = await showPasswordSetupDialog(
      context,
      accounts: repository,
      email: email,
      reason: reason,
    );
    if (password == null || !mounted) return;
    _password.text = password;
    setState(() => _existing = AccountExistence.exists);
    await _signInWithSchoolAccount();
  }

  Future<void> _signInWithSchoolAccount() async {
    final email = _email.text.trim().toLowerCase();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    if (!_setup && _existing == AccountExistence.needsPassword) {
      return _choosePassword(PasswordSetupReason.firstSignIn);
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    if (_setup && _schoolName.text.trim().isEmpty) {
      setState(() => _error = 'Enter the school name.');
      return;
    }
    if (_setup && _fullName.text.trim().isEmpty) {
      setState(() => _error = 'Enter the administrator full name.');
      return;
    }
    if (_setup && _password.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters for the password.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });

    try {
      var repository = await ref.read(cloudAccountRepositoryProvider.future);
      var result = _setup
          ? await repository.signUp(
              schoolName: _schoolName.text,
              fullName: _fullName.text,
              email: email,
              password: _password.text,
            )
          : await repository.signIn(email: email, password: _password.text);

      if (!mounted) return;
      // The account's school keeps its records in its own database on this
      // computer: open that one and finish signing in there.
      String? switchedFrom;
      if (result.needsOtherSchool) {
        switchedFrom = (await ref.read(appDataProvider.future)).workspaceId;
        await switchWorkspace(ref, result.workspaceId!);
        repository = await ref.read(cloudAccountRepositoryProvider.future);
        // A new school was already created by the sign-up: sign in to it.
        result = await repository.signIn(
          email: email,
          password: _password.text,
        );
        if (!mounted) return;
      }
      if (result.isSessionConflict) {
        final takeOver = await showConfirmSheet(
          context,
          title: 'Already signed in on ${result.activeDevice}',
          message:
              'One person can be signed in on one computer at a time. Sign in '
              'here instead? ${result.activeDevice} will be signed out and '
              'stop syncing; nothing it saved is lost.',
          confirmLabel: 'Sign in here',
        );
        if (!mounted) return;
        if (!takeOver) {
          await _undoSwitch(switchedFrom);
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = result.message;
          });
          return;
        }
        result = await repository.signIn(
          email: email,
          password: _password.text,
          takeOver: true,
        );
        if (!mounted) return;
      }
      if (!result.isSuccess) {
        await _undoSwitch(switchedFrom);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = result.message;
        });
        return;
      }

      // Ask a first-time administrator to prove they can read the inbox the
      // school account is registered under. Once a code was emailed, dismissing
      // the prompt aborts the sign-in: skipping would leave the address
      // unconfirmed. Only a server with no mail relay may be skipped.
      final verification = await _promptForEmailVerification(repository, email);
      if (!mounted) return;
      if (verification == EmailVerificationResult.cancelled) {
        setState(() {
          _busy = false;
          _error = 'Confirm the code we emailed you to finish signing in.';
        });
        return;
      }

      ref.read(sessionProvider.notifier).signIn(result.user!, result.role!);
      // Signing in swaps this screen for the shell, so everything that touches
      // `ref` has to happen before the first await: afterwards the widget is
      // gone and `ref` would throw.
      ref.invalidate(hasUsersProvider);
      // A returning user wants the data that is already in the cloud: download
      // first, then push whatever this machine changed. Everything after this
      // point is background work — the shell paints from the local database.
      final coordinator = ref.read(syncCoordinatorProvider);
      unawaited(() async {
        try {
          await coordinator.pullNow();
          await coordinator.syncNow(silent: true);
        } on Object catch (error) {
          AppLogger.warning('Post sign-in sync failed: $error');
        }
      }());
      unawaited(ref.read(realtimeCoordinatorProvider).start());
      await _refreshLicence();
      if (mounted) {
        setState(() {
          _busy = false;
          _notice =
              'Signed in as ${result.role!.name}. Your school data will sync '
              'in the background.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendlyError(error);
      });
    }
  }

  /// Returns to the school database that was open before a sign-in switched
  /// away and then did not finish.
  Future<void> _undoSwitch(String? from) async {
    if (from == null) return;
    final current = (await ref.read(appDataProvider.future)).workspaceId;
    if (current == from) return;
    await abandonWorkspaceSwitch(ref, backTo: from, abandoned: current);
  }

  /// Shows the code prompt only once per address per installation.
  ///
  /// Returns [EmailVerificationResult.cancelled] when the prompt was dismissed
  /// after a code had been sent, so the caller can stop the sign-in.
  Future<EmailVerificationResult> _promptForEmailVerification(
    CloudAccountRepository repository,
    String email,
  ) async {
    try {
      if (await repository.isEmailVerifiedLocally(email)) {
        return EmailVerificationResult.verified;
      }
    } on Object catch (error) {
      AppLogger.debug('Could not read the verification flag: $error');
      return EmailVerificationResult.skipped;
    }
    if (!mounted) return EmailVerificationResult.cancelled;
    return showEmailVerificationDialog(
      context,
      accounts: repository,
      email: email,
      purpose: EmailVerificationPurpose.verifyEmail,
      name: _fullName.text.trim(),
    );
  }

  Future<void> _signInWithPassword() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    if (!_setup) {
      // Someone who signed in on this computer before for another school:
      // open that school's database before checking the password.
      final owner = await _workspaceFor(_username.text);
      final current = (await ref.read(appDataProvider.future)).workspaceId;
      if (owner != null && owner != current) {
        await switchWorkspace(ref, owner);
        if (!mounted) return;
      }
    }
    final auth = await ref.read(authServiceProvider.future);
    final result = await (_setup
        ? auth.createFirstAdministrator(
            schoolName: _schoolName.text,
            fullName: _fullName.text,
            username: _username.text,
            password: _password.text,
          )
        : auth.signIn(username: _username.text, password: _password.text));

    if (!mounted) return;
    if (!result.isSuccess) {
      setState(() {
        _busy = false;
        _error = result.message;
      });
      return;
    }

    final data = await ref.read(appDataProvider.future);
    if (!mounted) return;
    ref.read(sessionProvider.notifier).signIn(result.user!, result.role!);
    // The shell replaces this screen, so `ref` is only usable until the first
    // await below.
    ref.invalidate(hasUsersProvider);
    unawaited(
      _rememberAccount(data.workspaceId, [
        result.user!.username,
        result.user!.email,
      ]),
    );
    await _refreshLicence();
    if (mounted) setState(() => _busy = false);
  }

  void _goToSignIn() {
    setState(() {
      _forceSignIn = true;
      _showSetup = false;
      _method = SignInMethod.schoolAccount;
      _error = null;
      _notice = null;
    });
  }

  void _goToSetup() {
    setState(() {
      _forceSignIn = false;
      _showSetup = true;
      _method = SignInMethod.schoolAccount;
      _error = null;
      _notice = null;
    });
  }

  Future<void> _refreshLicence() async {
    try {
      // A sign-in may be the first moment this computer has an account token,
      // so the cached "not activated" answer must not survive it.
      ref.invalidate(licenceStateProvider);
      ref.invalidate(activationStatusProvider);
      final licence = await ref.read(licenceStateProvider.future);
      if (mounted) ref.read(sessionProvider.notifier).applyLicence(licence);
    } catch (_) {
      // A licence that cannot be read leaves the app read-only; never fatal.
    }
  }

  final _formKey = GlobalKey<FormState>();

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('Could not reach the server')) {
      return 'Could not reach the school server. Check the connection, or use '
          'a local password instead.';
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cloud = _method == SignInMethod.schoolAccount;
    final hasUsersSnapshot = ref.watch(hasUsersProvider);
    final firstRun = hasUsersSnapshot.maybeWhen(
      data: (exists) => !exists,
      orElse: () => false,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              elevation: 0,
              color: AppColors.surface,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          height: 96,
                          width: 96,
                          decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(16),
                          child: Image.asset(
                            AppConstants.logoAsset,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _setup
                            ? 'Set up this installation'
                            : AppConstants.appName,
                        style: theme.textTheme.titleLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        cloud
                            ? (_setup
                                  ? 'Create the school account. It is stored in PocketBase and keeps working offline.'
                                  : 'Sign in with the school account. The data syncs in the background.')
                            : (_setup
                                  ? 'Create a username and password that work with no internet.'
                                  : 'Sign in with the username and password stored on this computer.'),
                        style: theme.textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      if (cloud)
                        ..._schoolAccountFields(theme)
                      else
                        ..._passwordFields(theme),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.danger,
                          ),
                        ),
                      ],
                      if (_duplicateAccountError) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () {
                              setState(
                                () => _existing = AccountExistence.exists,
                              );
                              _goToSignIn();
                            },
                            icon: const Icon(LucideIcons.logIn, size: 16),
                            label: const Text('Sign in instead'),
                          ),
                        ),
                      ],
                      if (_notice != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _notice!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.info,
                          ),
                        ),
                      ],
                      // A returning user is offered the door they came in by,
                      // and told plainly that nothing on this machine is lost.
                      if (cloud &&
                          !_setup &&
                          _existing == AccountExistence.needsPassword) ...[
                        const SizedBox(height: 12),
                        Text(
                          'Welcome! Your school added you to Kontaa. Choose '
                          'your password to continue — we will email you a '
                          'code.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.info,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ] else if (cloud &&
                          _existing == AccountExistence.exists) ...[
                        const SizedBox(height: 12),
                        Text(
                          _setup
                              ? 'An account already exists for this email. '
                                    'Sign in instead of creating another one.'
                              : 'We found an account for this email — sign in '
                                    'to continue. Your data on this computer '
                                    'stays.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.info,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ] else if (cloud &&
                          _existing == AccountExistence.absent &&
                          _setup) ...[
                        const SizedBox(height: 12),
                        Text(
                          'No account exists for this email yet. Everything '
                          'recorded here will be kept and merged.',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
                      const SizedBox(height: 20),
                      _primaryButton(cloud),
                      if (firstRun && !_setup) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _goToSetup,
                          child: const Text(
                            'No account yet? Create the school account',
                          ),
                        ),
                      ],
                      if (_setup) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: _goToSignIn,
                          child: const Text('Already have an account? Sign in'),
                        ),
                      ],
                      // A school with no connection still has to be able to
                      // create its first administrator, so the local-password
                      // path is offered during first-run setup too.
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _method = cloud
                                    ? SignInMethod.password
                                    : SignInMethod.schoolAccount;
                                _error = null;
                                _notice = null;
                              }),
                        child: Text(
                          cloud
                              ? 'Use a local username and password instead'
                              : 'Use the school account instead',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _primaryButton(bool cloud) {
    // In setup mode the label names what is actually created: a PocketBase
    // school account, or the local administrator that works offline.
    final label = _setup
        ? (cloud ? 'Create school account' : 'Create account')
        : (cloud && _existing == AccountExistence.needsPassword
              ? 'Choose my password'
              : 'Sign in');

    return FilledButton(
      onPressed: _busy
          ? null
          : (cloud ? _signInWithSchoolAccount : _signInWithPassword),
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.surface,
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
      child: _busy
          ? const SizedBox(
              height: 18,
              width: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.surface,
              ),
            )
          : Text(label),
    );
  }

  List<Widget> _schoolAccountFields(ThemeData theme) {
    return [
      if (_setup) ...[
        TextFormField(
          controller: _schoolName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'School name'),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _fullName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Administrator full name',
          ),
        ),
        const SizedBox(height: 12),
      ],
      TextFormField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        textInputAction: TextInputAction.next,
        onChanged: _probeExisting,
        decoration: const InputDecoration(labelText: 'Email address'),
      ),
      if (_setup || _existing != AccountExistence.needsPassword) ...[
        const SizedBox(height: 12),
        TextFormField(
          controller: _password,
          obscureText: _obscure,
          autofillHints: const [AutofillHints.password],
          onFieldSubmitted: (_) => _signInWithSchoolAccount(),
          decoration: InputDecoration(
            labelText: 'Password',
            suffixIcon: IconButton(
              icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        if (!_setup)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => _choosePassword(PasswordSetupReason.reset),
              child: const Text('Forgot password?'),
            ),
          ),
      ],
      const SizedBox(height: 8),
      Text(
        _setup
            ? 'The school and administrator are created in PocketBase. You can '
                  'still sign in offline after the first successful sign-in.'
            : 'The account is saved on this computer, so later sign-ins work '
                  'offline.',
        style: theme.textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
    ];
  }

  List<Widget> _passwordFields(ThemeData theme) {
    return [
      if (_setup) ...[
        TextFormField(
          controller: _schoolName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'School name'),
          validator: (value) => (value == null || value.trim().isEmpty)
              ? 'Enter the school name'
              : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _fullName,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Administrator full name',
          ),
          validator: (value) => (value == null || value.trim().isEmpty)
              ? 'Enter the full name'
              : null,
        ),
        const SizedBox(height: 12),
      ],
      TextFormField(
        controller: _username,
        autofillHints: const [AutofillHints.username],
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: _setup ? 'Choose a username' : 'Username',
        ),
        validator: (value) => (value == null || value.trim().isEmpty)
            ? 'Enter your username'
            : null,
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _password,
        obscureText: _obscure,
        autofillHints: const [AutofillHints.password],
        onFieldSubmitted: (_) => _signInWithPassword(),
        decoration: InputDecoration(
          labelText: 'Password',
          suffixIcon: IconButton(
            icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        validator: (value) {
          if (value == null || value.isEmpty) return 'Enter your password';
          if (_setup && value.length < 8) return 'Use at least 8 characters';
          return null;
        },
      ),
      const SizedBox(height: 8),
      Text(
        _setup
            ? 'This account lives on this computer only and works offline.'
            : 'Forgot the password? An administrator can reset it.',
        style: theme.textTheme.bodySmall,
        textAlign: TextAlign.center,
      ),
    ];
  }
}

/// Whether an account has been created on this installation yet.
final hasUsersProvider = FutureProvider<bool>((ref) async {
  final auth = await ref.watch(authServiceProvider.future);
  if (await auth.hasUsers()) return true;

  final cloud = await ref.watch(cloudAccountRepositoryProvider.future);
  return await cloud.hasCloudSession();
});

/// The school database [handle] signed in to before on this computer, if any.
Future<String?> _workspaceFor(String handle) async {
  try {
    final registry = await WorkspaceRegistry.forApplication();
    return (await registry.forAccount(handle))?.id;
  } on Object {
    return null;
  }
}

/// Records which school database an account signs in to on this computer.
Future<void> _rememberAccount(String workspaceId, List<String> handles) async {
  try {
    final registry = await WorkspaceRegistry.forApplication();
    await registry.recordAccount(workspaceId, handles: handles);
  } on Object {
    // Only a convenience for the next offline sign-in.
  }
}
