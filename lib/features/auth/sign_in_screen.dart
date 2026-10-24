import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:rssms/core/config/constants.dart';
import 'package:rssms/core/network/dio_client.dart';
import 'package:rssms/core/theme/app_colors.dart';
import 'package:rssms/features/auth/cloud_account_repository.dart';
import 'package:rssms/features/shell/providers/shell_providers.dart';
import 'package:rssms/features/sync/sync_controller.dart';
import 'package:rssms/services/auth/auth_service.dart';
import 'package:rssms/services/auth/cloud_auth_service.dart';
import 'package:rssms/services/licence/licence_providers.dart';

/// The account this installation needs before anything else works.
final authServiceProvider = FutureProvider<AuthService>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return AuthService(data);
});

/// PocketBase sign-in: the school account that also carries sync.
final cloudAccountRepositoryProvider =
    FutureProvider<CloudAccountRepository>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  final config = ref.watch(appConfigProvider);
  final client = DioClient(config: config, timeout: const Duration(seconds: 15));
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
  );
});

/// How the user wants to get in.
enum SignInMethod {
  /// PocketBase email and password: the everyday path, and the one that
  /// carries the account and the data to the server.
  schoolAccount,

  /// Local username and password: works with no server at all.
  password,
}

/// Signs in with a PocketBase school account, or with a local password.
///
/// The first-run path can be reached from the login form when there is no
/// existing account on this machine yet.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, this.setupMode = false});

  /// True on a brand-new installation: also asks for the school name.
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
  String? _error;
  String? _notice;

  bool get _setup => widget.setupMode || _showSetup;

  @override
  void initState() {
    super.initState();
    _showSetup = widget.setupMode;
  }

  @override
  void dispose() {
    _email.dispose();
    _username.dispose();
    _password.dispose();
    _fullName.dispose();
    _schoolName.dispose();
    super.dispose();
  }

  Future<void> _signInWithSchoolAccount() async {
    final email = _email.text.trim().toLowerCase();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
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
      final repository = await ref.read(cloudAccountRepositoryProvider.future);
      final result = _setup
          ? await repository.signUp(
              schoolName: _schoolName.text,
              fullName: _fullName.text,
              email: email,
              password: _password.text,
            )
          : await repository.signIn(
              email: email,
              password: _password.text,
            );

      if (!mounted) return;
      if (!result.isSuccess) {
        setState(() {
          _busy = false;
          _error = result.message;
        });
        return;
      }

      ref.read(sessionProvider.notifier).signIn(result.user!, result.role!);
      await _refreshLicence();
      ref.invalidate(hasUsersProvider);
      if (mounted) {
        setState(() {
          _busy = false;
          _notice = 'Signed in. Your school data will sync in the background.';
        });
      }

      unawaited(ref.read(syncCoordinatorProvider).syncNow(silent: true));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendlyError(error);
      });
    }
  }

  Future<void> _signInWithPassword() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _busy = true;
      _error = null;
    });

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

    ref.read(sessionProvider.notifier).signIn(result.user!, result.role!);
    await _refreshLicence();
    ref.invalidate(hasUsersProvider);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _refreshLicence() async {
    try {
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
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.danger),
                        ),
                      ],
                      if (_notice != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _notice!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.info),
                        ),
                      ],
                      const SizedBox(height: 20),
                      _primaryButton(cloud),
                      if (firstRun && !_setup) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => setState(() => _showSetup = true),
                          child: const Text('No account yet? Create the school account'),
                        ),
                      ],
                      if (_setup) ...[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () => setState(() {
                            _showSetup = false;
                            _method = SignInMethod.schoolAccount;
                            _error = null;
                            _notice = null;
                          }),
                          child: const Text('Already have an account? Sign in'),
                        ),
                      ],
                      if (!_setup) ...[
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
    final label = _setup
        ? 'Create school account'
        : (cloud ? 'Sign in' : 'Sign in');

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
          decoration:
              const InputDecoration(labelText: 'Administrator full name'),
        ),
        const SizedBox(height: 12),
      ],
      TextFormField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(labelText: 'Email address'),
      ),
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
          decoration:
              const InputDecoration(labelText: 'Administrator full name'),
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
  return auth.hasUsers();
});
