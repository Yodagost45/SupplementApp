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

/// The sign-up pop-up a guest sees over Calendar and Profile.
///
/// A card with [prompt] saying why an account is worth it, above
/// FirebaseUI's create account form. The form can switch to signing in for
/// people who already have an account. There is no close button: it goes
/// away once the user is signed in, when `AuthGate` rebuilds the app.
class SignUpPopup extends StatelessWidget {
  const SignUpPopup({super.key, required this.prompt, this.form});

  final String prompt;

  /// Null shows FirebaseUI's create account form. Tests pass their own,
  /// since that form needs Firebase.
  final Widget? form;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 8,
      margin: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              prompt,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            form ??
                LoginView(
                  action: AuthAction.signUp,
                  providers: authProviders(),
                  footerBuilder: (context, action) => const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Text(
                      'By signing in, you agree to our terms and conditions.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
