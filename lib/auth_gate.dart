import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'main_shell.dart';
import 'services/account_status.dart';

/// Shows the app to everyone. Guests get the sections that need no account;
/// the others send them to create one (see [AppSection.guestPrompt]).
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        // Wait for the first answer, so a returning user opens on Profile
        // rather than on the guest landing section.
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final user = snapshot.data;
        if (user != null) {
          // Creates the users/{uid} document for a new account straight
          // away, and warms the cache for the first subscriber check.
          AccountStatus.me().ignore();
        }
        return MainShell(signedIn: user != null);
      },
    );
  }
}
