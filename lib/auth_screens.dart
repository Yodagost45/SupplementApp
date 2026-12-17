import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:firebase_ui_oauth_google/firebase_ui_oauth_google.dart';
import 'package:flutter/material.dart';

/// Ways to sign in or create an account.
List<AuthProvider> authProviders() => [
  EmailAuthProvider(),
  GoogleProvider(
    clientId: "810199343458-n623368174itq43eb63602n2pb32ikjr.apps.googleusercontent.com",
  ),
];

/// The create account page, with [prompt] saying why it is worth it.
///
/// Opened when a guest taps a section that needs an account. The page can
/// switch to signing in for people who already have one. Pops with true once
/// the user is signed in either way, and with null if they back out.
class SignUpPromptScreen extends StatefulWidget {
  const SignUpPromptScreen({super.key, required this.prompt, this.authChanges, this.form});

  final String prompt;

  /// Null listens to Firebase. Tests pass their own.
  final Stream<Object?>? authChanges;

  /// Null shows FirebaseUI's create account form. Tests pass their own,
  /// since that form needs Firebase.
  final Widget? form;

  @override
  State<SignUpPromptScreen> createState() => _SignUpPromptScreenState();
}

class _SignUpPromptScreenState extends State<SignUpPromptScreen> {
  StreamSubscription<Object?>? _sub;
  var _done = false;

  @override
  void initState() {
    super.initState();
    final changes = widget.authChanges ?? FirebaseAuth.instance.authStateChanges();
    _sub = changes.listen((user) {
      if (user == null || _done || !mounted) return;
      _done = true;
      Navigator.of(context).pop(true);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Widget _prompt(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      widget.prompt,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create an account')),
      body:
          widget.form ??
          RegisterScreen(
            providers: authProviders(),
            headerBuilder: (context, constraints, shrinkOffset) => Padding(
              padding: const EdgeInsets.all(20),
              child: AspectRatio(aspectRatio: 1, child: Image.asset('assets/flutterfire_300x.png')),
            ),
            sideBuilder: (context, shrinkOffset) => Padding(
              padding: const EdgeInsets.all(20),
              child: AspectRatio(aspectRatio: 1, child: Image.asset('assets/flutterfire_300x.png')),
            ),
            subtitleBuilder: (context, action) => _prompt(context),
            footerBuilder: (context, action) => const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text(
                'By signing in, you agree to our terms and conditions.',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          ),
    );
  }
}

/// Opens [SignUpPromptScreen]; true once the user is signed in.
Future<bool> openSignUpPrompt(BuildContext context, String prompt) async {
  final signedIn = await Navigator.of(
    context,
  ).push<bool>(MaterialPageRoute<bool>(builder: (context) => SignUpPromptScreen(prompt: prompt)));
  return signedIn ?? false;
}
