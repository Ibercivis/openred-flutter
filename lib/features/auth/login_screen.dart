import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../api_service.dart';
import '../../config.dart';
import '../../ibercivis_account.dart';
import '../../l10n/app_localizations.dart';
import '../../main.dart';
import 'ibercivis_account_offer_dialog.dart';

/// [ibercivisAccountOnly]: as in [SignInOptions]. When it is true, the message
/// names no password and no Google.
SnackBar ibercivisSignInFailureSnackBar(
  AppLocalizations l10n,
  IbercivisSignInFailure failure, {
  required bool ibercivisAccountOnly,
}) {
  final (message, color, duration) = switch (failure) {
    IbercivisSignInFailure.cancelled => (
      l10n.snackIbercivisCancelled,
      Colors.orange,
      const Duration(seconds: 4),
    ),
    // Long enough to be read: this is where somebody who already has an
    // OpenRed account with that address is told what to do instead.
    IbercivisSignInFailure.emailInUse => (
      ibercivisAccountOnly
          ? l10n.snackIbercivisCannotLink
          : l10n.snackIbercivisEmailInUse,
      Colors.red,
      const Duration(seconds: 8),
    ),
    IbercivisSignInFailure.declined => (
      ibercivisAccountOnly
          ? l10n.snackIbercivisLinkDeclinedOnlyWayIn
          : l10n.snackIbercivisLinkDeclined,
      Colors.orange,
      const Duration(seconds: 6),
    ),
    IbercivisSignInFailure.newAccountDeclined => (
      l10n.snackIbercivisNewAccountDeclined,
      Colors.orange,
      const Duration(seconds: 6),
    ),
    IbercivisSignInFailure.failed => (
      l10n.snackIbercivisLoginFailed,
      Colors.red,
      const Duration(seconds: 4),
    ),
  };
  return SnackBar(
    content: Text(message),
    backgroundColor: color,
    duration: duration,
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final ApiService _apiService = ApiService();
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: Config.googleWebClientId,
    scopes: const ['email', 'profile'],
  );

  bool get _isGoogleSignInSupported {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  bool _isLoading = false;
  bool _showRegister = false;

  /// The ways in the server reports open, or null until it answers. When only
  /// an Ibercivis account is, the screen shows that one button, and no password
  /// form, Google button or sign-up. While it is null the screen shows no way
  /// in, so nobody starts a sign-up that the server then refuses.
  SignInOptions? _options;

  /// Whether the hidden gesture has added the Ibercivis button to the other
  /// ways in.
  bool _showIbercivisEarly = false;
  final _ibercivisEarlyKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _apiService.signInOptions().then((options) {
      if (mounted) setState(() => _options = options);
    });
  }

  /// The hidden gesture: pressing and holding the logo. The people who test the
  /// Ibercivis sign-in use it before the server accepts nothing else. Nothing
  /// on the screen mentions it.
  Future<void> _showIbercivisButtonEarly() async {
    final options = await _apiService.signInOptions();
    if (!mounted) return;
    if (options.ibercivisAccount == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).ibercivisNotAvailable)),
      );
      return;
    }
    setState(() {
      _options = options;
      _showIbercivisEarly = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final added = _ibercivisEarlyKey.currentContext;
      if (added != null) Scrollable.ensureVisible(added);
    });
  }

  /// A refused password, Google or sign-up attempt may mean that the server
  /// has accepted only an Ibercivis account since the screen asked, or that
  /// the screen never got its answer. Then the screen asks again.
  Future<void> _askWaysInAgain() async {
    final options = await _apiService.signInOptions();
    if (options.ibercivisAccountOnly && mounted) {
      setState(() {
        _options = options;
        _showRegister = false;
      });
    }
  }

  final _loginFormKey = GlobalKey<FormState>();
  final _registerFormKey = GlobalKey<FormState>();

  final _loginEmailController = TextEditingController();
  final _loginPasswordController = TextEditingController();

  final _registerNameController = TextEditingController();
  final _registerEmailController = TextEditingController();
  final _registerPasswordController = TextEditingController();

  @override
  void dispose() {
    _loginEmailController.dispose();
    _loginPasswordController.dispose();
    _registerNameController.dispose();
    _registerEmailController.dispose();
    _registerPasswordController.dispose();
    super.dispose();
  }

  void _goToMain() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MainScreen()),
      (_) => false,
    );
  }

  Future<void> _handleLogin() async {
    if (!_loginFormKey.currentState!.validate()) return;
    setState(() => _isLoading = true);

    final result = await _apiService.login(
      _loginEmailController.text.trim(),
      _loginPasswordController.text,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result['success'] == true) {
      _goToMain();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result['message'] ?? AppLocalizations.of(context).snackLoginFailed),
          backgroundColor: Colors.red,
        ),
      );
      _askWaysInAgain();
    }
  }

  Future<void> _handleRegister() async {
    if (!_registerFormKey.currentState!.validate()) return;
    setState(() => _isLoading = true);

    final result = await _apiService.register(
      _registerNameController.text.trim(),
      _registerEmailController.text.trim(),
      _registerPasswordController.text,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result['success'] == true) {
      _goToMain();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result['message'] ?? 'Registration failed'),
          backgroundColor: Colors.red,
        ),
      );
      _askWaysInAgain();
    }
  }

  Future<void> _handleIbercivisLogin() async {
    final options = _options!;
    setState(() => _isLoading = true);

    final failure = await _apiService.loginWithIbercivisAccount(
      options.ibercivisAccount!,
      confirmOffer: (offer) async =>
          mounted && await showIbercivisAccountOfferDialog(context, offer),
    );

    // This one waits on the system browser, so the screen may be gone by the
    // time it answers.
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (failure == null) {
      _goToMain();
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      ibercivisSignInFailureSnackBar(
        AppLocalizations.of(context),
        failure,
        ibercivisAccountOnly: options.ibercivisAccountOnly,
      ),
    );
  }

  Future<void> _handleGoogleLogin() async {
    if (!_isGoogleSignInSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).snackGoogleNotSupported),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      try { await _googleSignIn.signOut(); } catch (_) {}

      final user = await _googleSignIn.signIn();
      if (user == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final auth = await user.authentication;
      var accessToken = auth.accessToken;

      if (accessToken == null || accessToken.isEmpty) {
        try {
          final headers = await user.authHeaders;
          final headerValue = headers['Authorization'] ?? headers['authorization'];
          if (headerValue != null && headerValue.startsWith('Bearer ')) {
            accessToken = headerValue.substring('Bearer '.length).trim();
          }
        } catch (_) {}
      }

      if (accessToken == null || accessToken.isEmpty) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(AppLocalizations.of(context).snackGoogleNoAccessToken),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      final result = await _apiService.loginWithGoogleAccessToken(accessToken);
      if (!mounted) return;

      if (result['success'] == true) {
        _goToMain();
      } else {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result['message'] ?? AppLocalizations.of(context).snackGoogleLoginFailed),
            backgroundColor: Colors.red,
          ),
        );
        _askWaysInAgain();
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      final details = [
        if (e.code.isNotEmpty) e.code,
        if ((e.message ?? '').trim().isNotEmpty) e.message!.trim(),
      ].join(': ');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${AppLocalizations.of(context).snackGoogleLoginFailed}${details.isEmpty ? '' : ' ($details)'}'),
          backgroundColor: Colors.red,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Google login error: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      body: SafeArea(
        child: _isLoading || _options == null
            ? const Center(child: CircularProgressIndicator())
            : _showRegister
                ? _buildRegisterForm(l10n)
                : _buildLoginForm(l10n),
      ),
    );
  }

  Widget _buildLoginForm(AppLocalizations l10n) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _loginFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 32),
            Center(
              child: GestureDetector(
                onLongPress: _showIbercivisButtonEarly,
                excludeFromSemantics: true,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset(
                    'assets/icons/logo.jpg',
                    width: 80,
                    height: 80,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              l10n.appTitle,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.loginToYourAccount,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 36),
            if (_options!.ibercivisAccountOnly) ...[
              _ibercivisButton(l10n),
              const SizedBox(height: 8),
              Text(
                l10n.ibercivisOnlyWayIn,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ] else ...[
              ..._buildOwnWaysIn(l10n),
              if (_showIbercivisEarly)
                Column(
                  key: _ibercivisEarlyKey,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    Text(
                      l10n.ibercivisEarlyNote,
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 8),
                    _ibercivisButton(l10n),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _ibercivisButton(AppLocalizations l10n) {
    return FilledButton.icon(
      onPressed: _handleIbercivisLogin,
      icon: const Icon(Icons.badge_outlined),
      label: Text(l10n.continueWithIbercivis),
    );
  }

  /// The password form, Google and sign-up: what the screen shows while the
  /// server still accepts them. The Ibercivis button is not among them, so
  /// until the server accepts only an Ibercivis account the app looks as it
  /// always has, unless somebody uses the hidden gesture.
  List<Widget> _buildOwnWaysIn(AppLocalizations l10n) {
    return [
            TextFormField(
              controller: _loginEmailController,
              decoration: InputDecoration(
                labelText: l10n.email,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.email_outlined),
              ),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              validator: (v) {
                if (v == null || v.isEmpty) return l10n.validationEnterEmail;
                if (!v.contains('@')) return l10n.validationEnterValidEmail;
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _loginPasswordController,
              decoration: InputDecoration(
                labelText: l10n.password,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.lock_outlined),
              ),
              obscureText: true,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _handleLogin(),
              validator: (v) {
                if (v == null || v.isEmpty) return l10n.validationEnterPassword;
                if (v.length < 6) return l10n.validationPasswordMin(6);
                return null;
              },
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _handleLogin,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(l10n.login, style: const TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 16),
            _orDivider(l10n),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _handleGoogleLogin,
              icon: const Icon(Icons.account_circle_outlined),
              label: Text(l10n.continueWithGoogle),
            ),
            const SizedBox(height: 24),
            TextButton(
              onPressed: () => setState(() => _showRegister = true),
              child: Text(l10n.dontHaveAccountRegister),
            ),
    ];
  }

  Widget _buildRegisterForm(AppLocalizations l10n) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _registerFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 32),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Image.asset(
                  'assets/icons/logo.jpg',
                  width: 80,
                  height: 80,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Create Account',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Sign up to get started',
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 36),
            TextFormField(
              controller: _registerNameController,
              decoration: const InputDecoration(
                labelText: 'Full Name',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.person_outlined),
              ),
              textInputAction: TextInputAction.next,
              validator: (v) =>
                  (v == null || v.isEmpty) ? 'Please enter your name' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _registerEmailController,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email_outlined),
              ),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              validator: (v) {
                if (v == null || v.isEmpty) return 'Please enter your email';
                if (!v.contains('@')) return 'Please enter a valid email';
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _registerPasswordController,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock_outlined),
              ),
              obscureText: true,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _handleRegister(),
              validator: (v) {
                if (v == null || v.isEmpty) return 'Please enter a password';
                if (v.length < 6) return 'Password must be at least 6 characters';
                return null;
              },
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _handleRegister,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text('Register', style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => setState(() => _showRegister = false),
              child: const Text('Already have an account? Log in'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _orDivider(AppLocalizations l10n) {
    return Row(
      children: [
        const Expanded(child: Divider()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(l10n.or, style: TextStyle(color: Colors.grey.shade500)),
        ),
        const Expanded(child: Divider()),
      ],
    );
  }
}
