import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'cloudinary_pdf_service.dart';
import 'firebase_order_repository.dart';
import 'firebase_setup.dart';
import 'form_validation.dart';
import 'print_pal_layout.dart';
import 'print_pal_logo.dart';

class FirebaseSession extends StatefulWidget {
  const FirebaseSession({super.key, required this.app, required this.builder});

  final FirebaseApp app;
  final Widget Function(
    BuildContext context,
    FirebaseOrderRepository repository,
    bool isStaff,
    Future<void> Function() signOut,
    bool isGuest,
  )
  builder;

  @override
  State<FirebaseSession> createState() => _FirebaseSessionState();
}

class _FirebaseSessionState extends State<FirebaseSession> {
  late final _auth = FirebaseAuth.instanceFor(app: widget.app);
  late final _firestore = FirebaseFirestore.instanceFor(app: widget.app);
  late final _storage = widget.app.options.storageBucket == null
      ? null
      : FirebaseStorage.instanceFor(app: widget.app);
  late Stream<User?> _accountChanges = _auth.userChanges();
  String? _registeredEmail;
  Future<void>? _googleInitialization;

  bool get _googleAvailable =>
      !useFirebaseEmulator &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      googleServerClientId.isNotEmpty;

  Future<void> _register(String email, String password) async {
    _registeredEmail = email.toLowerCase();
    try {
      await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (_) {
      _registeredEmail = null;
      rethrow;
    }
  }

  Future<void> _signInWithGoogle() async {
    final google = GoogleSignIn.instance;
    await (_googleInitialization ??= google.initialize(
      serverClientId: googleServerClientId,
    ));
    final account = await google.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw FirebaseAuthException(code: 'missing-google-id-token');
    }
    await _auth.signInWithCredential(
      GoogleAuthProvider.credential(idToken: idToken),
    );
  }

  Future<void> _signOut() async {
    _registeredEmail = null;
    if (_googleInitialization != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } on GoogleSignInException {
        // A Google session error should not prevent signing out of Firebase.
      }
    }
    await _auth.signOut();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _accountChanges,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _SessionError(
          message: 'Could not check your sign-in.',
          retry: () => setState(() => _accountChanges = _auth.userChanges()),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const _SessionLoading();
      }
      final user = snapshot.data;
      if (user == null) {
        return _SignInScreen(
          auth: _auth,
          register: _register,
          signInWithGoogle: _googleAvailable ? _signInWithGoogle : null,
        );
      }
      if (!useFirebaseEmulator && !user.isAnonymous && !user.emailVerified) {
        return _VerifyEmailScreen(
          key: ValueKey(user.uid),
          auth: _auth,
          user: user,
          sendOnOpen:
              _registeredEmail != null &&
              user.email?.toLowerCase() == _registeredEmail,
          signOut: _signOut,
        );
      }

      return _SignedInAccount(
        key: ValueKey((user.uid, user.isAnonymous)),
        user: user,
        firestore: _firestore,
        storage: _storage,
        signOut: _signOut,
        builder: widget.builder,
      );
    },
  );
}

class _SignedInAccount extends StatefulWidget {
  const _SignedInAccount({
    super.key,
    required this.user,
    required this.firestore,
    required this.storage,
    required this.signOut,
    required this.builder,
  });

  final User user;
  final FirebaseFirestore firestore;
  final FirebaseStorage? storage;
  final Future<void> Function() signOut;
  final Widget Function(
    BuildContext context,
    FirebaseOrderRepository repository,
    bool isStaff,
    Future<void> Function() signOut,
    bool isGuest,
  )
  builder;

  @override
  State<_SignedInAccount> createState() => _SignedInAccountState();
}

class _SignedInAccountState extends State<_SignedInAccount> {
  late Future<({FirebaseOrderRepository repository, bool isStaff})> _account =
      _openAccount();

  Future<({FirebaseOrderRepository repository, bool isStaff})>
  _openAccount() async {
    final isGuest = widget.user.isAnonymous;
    final staff = isGuest
        ? null
        : await widget.firestore
              .collection('staff')
              .doc(widget.user.uid)
              .get(const GetOptions(source: Source.server));
    final isStaff = staff?.exists ?? false;
    final pdfService = cloudinaryServiceUri;
    return (
      repository: FirebaseOrderRepository(
        firestore: widget.firestore,
        storage: widget.storage,
        uid: widget.user.uid,
        isStaff: isStaff,
        isGuest: isGuest,
        cloudinary: pdfService == null
            ? null
            : CloudinaryPdfService(pdfService, widget.user),
      ),
      isStaff: isStaff,
    );
  }

  Future<void> _signOut() async {
    try {
      await widget.signOut();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not sign out. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _account,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const _SessionLoading();
      }
      final account = snapshot.data;
      if (account == null) {
        return _SessionError(
          message: 'Check your connection and try again.',
          retry: () => setState(() => _account = _openAccount()),
          signOut: _signOut,
        );
      }
      return widget.builder(
        context,
        account.repository,
        account.isStaff,
        _signOut,
        widget.user.isAnonymous,
      );
    },
  );
}

class _SessionLoading extends StatelessWidget {
  const _SessionLoading();

  @override
  Widget build(BuildContext context) => const _AuthPage(
    title: 'Loading your account',
    child: LinearProgressIndicator(semanticsLabel: 'Loading account'),
  );
}

class _SessionError extends StatelessWidget {
  const _SessionError({
    required this.message,
    required this.retry,
    this.signOut,
  });

  final String message;
  final VoidCallback retry;
  final VoidCallback? signOut;

  @override
  Widget build(BuildContext context) => _AuthPage(
    title: 'Could not open your account',
    description: message,
    icon: Icons.sync_problem_rounded,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: retry,
          child: const Text('Try again'),
        ),
        if (signOut != null) ...[
          const SizedBox(height: 8),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: signOut,
            child: const Text('Sign out'),
          ),
        ],
      ],
    ),
  );
}

class _AuthPage extends StatelessWidget {
  const _AuthPage({
    required this.title,
    required this.child,
    this.description,
    this.icon,
  });

  final String title;
  final String? description;
  final IconData? icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: PrintPalLayout.gutter,
              vertical: 32,
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 424),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PrintPalLogo(height: 36),
                  const SizedBox(height: 28),
                  if (icon case final leadingIcon?) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ExcludeSemantics(
                        child: Icon(
                          leadingIcon,
                          size: 32,
                          color: colors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.headlineLarge),
                  ),
                  if (description case final copy?) ...[
                    const SizedBox(height: 8),
                    Text(copy, style: theme.textTheme.bodyLarge),
                  ],
                  const SizedBox(height: 20),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignInScreen extends StatefulWidget {
  const _SignInScreen({
    required this.auth,
    required this.register,
    this.signInWithGoogle,
  });

  final FirebaseAuth auth;
  final Future<void> Function(String email, String password) register;
  final Future<void> Function()? signInWithGoogle;

  @override
  State<_SignInScreen> createState() => _SignInScreenState();
}

enum _SignInAction { email, google, guest }

const _staffUsername = 'printpal_admin';
const _staffEmail = 'printpal-admin@printpal.invalid';

final _emailParts = RegExp(r'^[^@\s.]+(?:\.[^@\s.]+)*@([^@\s]+)$');
final _domainLabel = RegExp(
  r'^[\p{L}\p{N}](?:[\p{L}\p{N}-]*[\p{L}\p{N}])?$',
  unicode: true,
);

bool _isEmailAddress(String value) {
  final domain = _emailParts.firstMatch(value)?[1];
  if (domain == null) return false;
  final labels = domain.split('.');
  return labels.length > 1 && labels.every(_domainLabel.hasMatch);
}

class _SignInScreenState extends State<_SignInScreen> {
  var _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  _SignInAction? _pendingAction;
  bool get _busy => _pendingAction != null;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toggleMode() {
    FocusScope.of(context).unfocus();
    setState(() {
      _registering = !_registering;
      _form = GlobalKey<FormState>();
      _error = null;
      _showPassword = false;
      _password.clear();
    });
  }

  void _clearError(String _) {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _submit() async {
    if (_busy || !validateAndRevealFirstError(_form.currentState!)) return;
    setState(() {
      _pendingAction = _SignInAction.email;
      _error = null;
    });
    try {
      final identifier = _email.text.trim();
      final password = _password.text;
      if (_registering) {
        await widget.register(identifier, password);
      } else {
        await widget.auth.signInWithEmailAndPassword(
          email: identifier.toLowerCase() == _staffUsername
              ? _staffEmail
              : identifier,
          password: password,
        );
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) setState(() => _error = _authMessage(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not connect. Try again.');
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  Future<void> _submitGoogle() async {
    final signIn = widget.signInWithGoogle;
    if (signIn == null || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _pendingAction = _SignInAction.google;
      _error = null;
    });
    try {
      await signIn();
    } on GoogleSignInException catch (error) {
      if (mounted && error.code != GoogleSignInExceptionCode.canceled) {
        setState(() => _error = 'Could not sign in with Google. Try again.');
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) setState(() => _error = _authMessage(error.code));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not sign in with Google. Try again.');
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  Future<void> _submitGuest() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _pendingAction = _SignInAction.guest;
      _error = null;
    });
    try {
      await widget.auth.signInAnonymously();
    } on FirebaseAuthException catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error.code) {
            'operation-not-allowed' ||
            'admin-restricted-operation' => 'Guest sign-in is unavailable.',
            'network-request-failed' ||
            'too-many-requests' => _authMessage(error.code),
            _ => 'Could not continue as guest. Try again.',
          };
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not continue as guest. Try again.');
      }
    } finally {
      if (mounted) setState(() => _pendingAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = _registering ? 'Create account' : 'Sign in';
    return _AuthPage(
      title: action,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  _buildEmailForm(action),
                  if (!_registering && widget.signInWithGoogle != null)
                    _buildGoogleButton(),
                ],
              ),
            ),
          ),
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: 8,
            children: [
              if (!_registering)
                TextButton.icon(
                  onPressed: _busy ? null : _submitGuest,
                  icon: _pendingAction == _SignInAction.guest
                      ? const _AuthButtonProgress(
                          label: 'Starting guest session',
                        )
                      : const Icon(Icons.person_outline_rounded),
                  label: const Text('Continue as guest'),
                ),
              if (_registering)
                TextButton.icon(
                  onPressed: _busy ? null : _toggleMode,
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('Back to sign in'),
                )
              else
                TextButton(
                  onPressed: _busy ? null : _toggleMode,
                  child: const Text('Create account'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmailForm(String action) => AutofillGroup(
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _email,
            enabled: !_busy,
            keyboardType: _registering
                ? TextInputType.emailAddress
                : TextInputType.text,
            textInputAction: TextInputAction.next,
            autofillHints: [
              _registering ? AutofillHints.email : AutofillHints.username,
            ],
            autocorrect: false,
            enableSuggestions: false,
            autovalidateMode: AutovalidateMode.onUnfocus,
            onChanged: _clearError,
            decoration: InputDecoration(
              labelText: _registering
                  ? 'Email address'
                  : 'Email or staff username',
              prefixIcon: Icon(
                _registering
                    ? Icons.mail_outline_rounded
                    : Icons.person_outline_rounded,
              ),
            ),
            validator: (value) {
              final identifier = value?.trim() ?? '';
              if (!_registering && identifier.toLowerCase() == _staffUsername) {
                return null;
              }
              if (_isEmailAddress(identifier)) {
                return null;
              }
              return _registering
                  ? 'Enter a valid email address.'
                  : 'Enter a valid email address or staff username.';
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _password,
            enabled: !_busy,
            obscureText: !_showPassword,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            autovalidateMode: AutovalidateMode.onUnfocus,
            onChanged: _clearError,
            autofillHints: [
              _registering ? AutofillHints.newPassword : AutofillHints.password,
            ],
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip: _showPassword ? 'Hide password' : 'Show password',
                icon: Icon(
                  _showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                onPressed: _busy
                    ? null
                    : () => setState(() => _showPassword = !_showPassword),
              ),
            ),
            validator: (value) {
              if (value == null ||
                  value.isEmpty ||
                  (_registering && value.trim().isEmpty)) {
                return 'Enter a password.';
              }
              if (_registering && value.runes.length < 6) {
                return 'Use at least 6 characters.';
              }
              return null;
            },
            onFieldSubmitted: (_) => _submit(),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 16),
            _AuthNotice(message: error, isError: true),
          ],
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: _busy ? null : _submit,
            child: _pendingAction == _SignInAction.email
                ? _AuthButtonProgress(
                    label: _registering ? 'Creating account' : 'Signing in',
                  )
                : Text(action),
          ),
        ],
      ),
    ),
  );

  Widget _buildGoogleButton() => OutlinedButton(
    style: OutlinedButton.styleFrom(
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF1F1F1F),
      side: const BorderSide(color: Color(0xFF747775)),
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    onPressed: _busy ? null : _submitGoogle,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_pendingAction == _SignInAction.google)
          const _AuthButtonProgress(label: 'Signing in with Google')
        else
          Image.asset(
            'assets/google-g.png',
            width: 20,
            height: 20,
            excludeFromSemantics: true,
          ),
        const SizedBox(width: 10),
        const Flexible(
          child: Text('Continue with Google', textAlign: TextAlign.center),
        ),
      ],
    ),
  );
}

class _AuthButtonProgress extends StatelessWidget {
  const _AuthButtonProgress({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 20,
    child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: label),
  );
}

class _AuthNotice extends StatelessWidget {
  const _AuthNotice({required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = isError
        ? colors.onErrorContainer
        : colors.onPrimaryContainer;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isError ? colors.errorContainer : colors.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(
                  isError
                      ? Icons.error_outline_rounded
                      : Icons.info_outline_rounded,
                  size: 20,
                  color: foreground,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VerifyEmailScreen extends StatefulWidget {
  const _VerifyEmailScreen({
    super.key,
    required this.auth,
    required this.user,
    required this.sendOnOpen,
    required this.signOut,
  });

  final FirebaseAuth auth;
  final User user;
  final bool sendOnOpen;
  final Future<void> Function() signOut;

  @override
  State<_VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<_VerifyEmailScreen> {
  bool _busy = false;
  bool _emailSent = false;
  ({String message, bool isError})? _notice;

  @override
  void initState() {
    super.initState();
    if (widget.sendOnOpen) _sendEmail();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = (
          message: switch (error.code) {
            'too-many-requests' => 'Wait a moment before trying again.',
            'network-request-failed' =>
              'Check your internet connection and try again.',
            _ => 'Could not complete the request. Try again.',
          },
          isError: true,
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendEmail() => _perform(() async {
    await widget.user.sendEmailVerification();
    if (!mounted) return;
    setState(() {
      _emailSent = true;
      _notice = (
        message: 'Email sent. Check your spam folder too.',
        isError: false,
      );
    });
  });

  Future<void> _checkEmail() => _perform(() async {
    await widget.user.reload();
    if (!mounted) return;
    final currentUser = widget.auth.currentUser;
    if (currentUser != null &&
        currentUser.uid == widget.user.uid &&
        currentUser.emailVerified) {
      await currentUser.getIdToken(true);
    } else {
      setState(() {
        _notice = (
          message: 'Open the verification link, then try again.',
          isError: true,
        );
      });
    }
  });

  @override
  Widget build(BuildContext context) => _AuthPage(
    title: 'Verify your email',
    icon: Icons.mark_email_unread_outlined,
    description: 'Open the link in your verification email, then return here.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.user.email case final email?) ...[
          Text(
            email,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
        ],
        if (_notice case final notice?) ...[
          _AuthNotice(message: notice.message, isError: notice.isError),
          const SizedBox(height: 16),
        ],
        if (_busy) ...[
          const LinearProgressIndicator(semanticsLabel: 'Checking account'),
          const SizedBox(height: 12),
        ],
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _busy ? null : _checkEmail,
          child: const Text("I've verified my email"),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _busy ? null : _sendEmail,
          child: Text(_emailSent ? 'Resend email' : 'Send verification email'),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _busy ? null : () => _perform(widget.signOut),
          child: const Text('Sign out'),
        ),
      ],
    ),
  );
}

String _authMessage(String code) => switch (code) {
  'invalid-email' => 'Enter a valid email address.',
  'email-already-in-use' =>
    'An account already uses this email. Sign in instead.',
  'account-exists-with-different-credential' =>
    'Use the sign-in method you originally used for this email.',
  'weak-password' => 'Choose a stronger password and try again.',
  'user-disabled' => 'This account is disabled.',
  'invalid-credential' ||
  'invalid-login-credentials' ||
  'wrong-password' ||
  'user-not-found' => 'Check your email address and password.',
  'too-many-requests' => 'Too many attempts. Wait a moment and try again.',
  'network-request-failed' => 'Check your internet connection and try again.',
  'operation-not-allowed' => 'Email sign-in is unavailable for this project.',
  _ => 'Could not complete sign-in. Try again.',
};
