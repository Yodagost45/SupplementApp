import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'main_shell.dart';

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
        return MainShell(signedIn: snapshot.data != null);
      },
    );
  }
}
