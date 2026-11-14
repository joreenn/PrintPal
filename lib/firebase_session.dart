import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

import 'firebase_order_repository.dart';

class FirebaseSession extends StatefulWidget {
  const FirebaseSession({super.key, required this.app, required this.builder});

  final FirebaseApp app;
  final Widget Function(
    BuildContext context,
    FirebaseOrderRepository repository,
    bool isStaff,
    Future<void> Function() signOut,
  )
  builder;

  @override
  State<FirebaseSession> createState() => _FirebaseSessionState();
}

class _FirebaseSessionState extends State<FirebaseSession> {
  late final _auth = FirebaseAuth.instanceFor(app: widget.app);
  late final _firestore = FirebaseFirestore.instanceFor(app: widget.app);
  late final _storage = FirebaseStorage.instanceFor(app: widget.app);
  late Stream<User?> _accountChanges = _auth.authStateChanges();

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _accountChanges,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _SessionError(
          message: 'Could not check your sign-in.',
          retry: () =>
              setState(() => _accountChanges = _auth.authStateChanges()),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const _SessionLoading();
      }
      final user = snapshot.data;
      if (user == null) return _SignInScreen(auth: _auth);

      return _SignedInAccount(
        key: ValueKey(user.uid),
        uid: user.uid,
        firestore: _firestore,
        storage: _storage,
        signOut: _auth.signOut,
        builder: widget.builder,
      );
    },
  );
}

class _SignedInAccount extends StatefulWidget {
  const _SignedInAccount({
    super.key,
    required this.uid,
    required this.firestore,
    required this.storage,
    required this.signOut,
    required this.builder,
  });

  final String uid;
  final FirebaseFirestore firestore;
  final FirebaseStorage storage;
  final Future<void> Function() signOut;
  final Widget Function(
    BuildContext context,
    FirebaseOrderRepository repository,
    bool isStaff,
    Future<void> Function() signOut,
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
    final staff = await widget.firestore
        .collection('staff')
        .doc(widget.uid)
        .get(const GetOptions(source: Source.server));
    return (
      repository: FirebaseOrderRepository(
        firestore: widget.firestore,
        storage: widget.storage,
        uid: widget.uid,
        isStaff: staff.exists,
      ),
      isStaff: staff.exists,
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
          message:
              'Could not load your account. Check your connection and try again.',
          retry: () => setState(() => _account = _openAccount()),
          signOut: _signOut,
        );
      }
      return widget.builder(
        context,
        account.repository,
        account.isStaff,
        _signOut,
      );
    },
  );
}

class _SessionLoading extends StatelessWidget {
  const _SessionLoading();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: CircularProgressIndicator(semanticsLabel: 'Loading account'),
    ),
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
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: retry, child: const Text('Retry')),
            if (signOut != null)
              TextButton(onPressed: signOut, child: const Text('Sign out')),
          ],
        ),
      ),
    ),
  );
}

class _SignInScreen extends StatefulWidget {
  const _SignInScreen({required this.auth});

  final FirebaseAuth auth;

  @override
  State<_SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<_SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _registering = !_registering;
      _error = null;
      _showPassword = false;
      _password.clear();
    });
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final email = _email.text.trim();
      final password = _password.text;
      if (_registering) {
        await widget.auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      } else {
        await widget.auth.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) setState(() => _error = _authMessage(error.code));
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not connect. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final action = _registering ? 'Create account' : 'Sign in';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Card(
                color: colors.surface,
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AutofillGroup(
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(
                                    Icons.print_outlined,
                                    color: colors.onPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'PrintPal',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          Text(action, style: theme.textTheme.headlineSmall),
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _email,
                            enabled: !_busy,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Email address',
                            ),
                            validator: (value) =>
                                RegExp(
                                  r'^[^@\s]+@[^@\s]+$',
                                ).hasMatch(value?.trim() ?? '')
                                ? null
                                : 'Enter an email address.',
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _password,
                            enabled: !_busy,
                            obscureText: !_showPassword,
                            enableSuggestions: false,
                            autocorrect: false,
                            textInputAction: TextInputAction.done,
                            autofillHints: [
                              _registering
                                  ? AutofillHints.newPassword
                                  : AutofillHints.password,
                            ],
                            decoration: InputDecoration(
                              labelText: 'Password',
                              suffixIcon: IconButton(
                                tooltip: _showPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                icon: Icon(
                                  _showPassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => setState(
                                        () => _showPassword = !_showPassword,
                                      ),
                              ),
                            ),
                            validator: (value) {
                              if (value == null || value.isEmpty) {
                                return 'Enter a password.';
                              }
                              if (_registering && value.length < 6) {
                                return 'Use at least 6 characters.';
                              }
                              return null;
                            },
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          if (_error case final error?) ...[
                            const SizedBox(height: 12),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                error,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.error,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: _busy
                                ? const SizedBox.square(
                                    dimension: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      semanticsLabel: 'Signing in',
                                    ),
                                  )
                                : Text(action),
                          ),
                          TextButton(
                            onPressed: _busy ? null : _toggleMode,
                            child: Text(
                              _registering
                                  ? 'Back to sign in'
                                  : 'Create a customer account',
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
        ),
      ),
    );
  }
}

String _authMessage(String code) => switch (code) {
  'invalid-email' => 'Enter a valid email address.',
  'email-already-in-use' =>
    'An account already uses this email. Sign in instead.',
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
