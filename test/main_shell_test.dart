import 'dart:async';

import 'package:firebase_auth_flutterfire_ui/auth_screens.dart';
import 'package:firebase_auth_flutterfire_ui/main_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real sections, except Profile, which needs Firebase.
List<AppSection> testSections() => [
      for (final section in appSections)
        section.label == 'Profile'
            ? AppSection(
                label: section.label,
                icon: section.icon,
                selectedIcon: section.selectedIcon,
                guestPrompt: section.guestPrompt,
                builder: (context) => const Scaffold(body: Text('profile page')),
              )
            : section,
    ];

void main() {
  Widget shell({
    bool signedIn = true,
    Future<bool> Function(BuildContext, String)? openSignUp,
  }) =>
      MaterialApp(
        home: MainShell(
          signedIn: signedIn,
          sections: testSections(),
          openSignUp: openSignUp ?? (_, __) async => false,
        ),
      );

  test('has the five sections in order, with Profile last', () {
    expect(
      [for (final s in appSections) s.label],
      ['News feed', 'Forum', 'Search', 'Calendar', 'Profile'],
    );
    expect(appSections[profileSectionIndex].label, 'Profile');
    expect(
      [for (final s in appSections) s.icon],
      [
        Icons.newspaper_outlined,
        Icons.forum_outlined,
        Icons.search_outlined,
        Icons.calendar_month_outlined,
        Icons.person_outline,
      ],
    );
  });

  test('only Calendar and Profile need an account, each with its own prompt', () {
    expect(
      [for (final s in appSections) if (s.needsAccount) s.label],
      ['Calendar', 'Profile'],
    );
    expect(
      appSections[3].guestPrompt,
      'Want to track your supplements, mood, and more? Create an account!',
    );
    expect(appSections[4].guestPrompt, contains('Sign up!'));
  });

  testWidgets('opens on Profile', (tester) async {
    await tester.pumpWidget(shell());
    expect(find.text('profile page'), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(5));
  });

  testWidgets('switches sections and keeps the bar', (tester) async {
    await tester.pumpWidget(shell());

    await tester.tap(find.byIcon(Icons.forum_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Coming soon'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Forum'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    expect(find.text('profile page'), findsOneWidget);
  });

  group('guest', () {
    testWidgets('opens on the News feed and can open Search', (tester) async {
      await tester.pumpWidget(shell(signedIn: false));
      expect(find.widgetWithText(AppBar, 'News feed'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.search_outlined));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Search'), findsOneWidget);
    });

    testWidgets('tapping Calendar or Profile asks them to sign up instead', (tester) async {
      final prompts = <String>[];
      await tester.pumpWidget(shell(
        signedIn: false,
        openSignUp: (_, prompt) async {
          prompts.add(prompt);
          return false;
        },
      ));

      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();

      expect(prompts, [appSections[3].guestPrompt, appSections[4].guestPrompt]);
      // Backing out leaves them where they were.
      expect(find.widgetWithText(AppBar, 'News feed'), findsOneWidget);
      expect(find.text('profile page'), findsNothing);
    });

    testWidgets('goes to the section once signed up', (tester) async {
      await tester.pumpWidget(shell(signedIn: false, openSignUp: (_, __) async => true));
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();
      expect(find.text('profile page'), findsOneWidget);
    });

    testWidgets('signing out leaves Profile for the News feed', (tester) async {
      await tester.pumpWidget(shell());
      expect(find.text('profile page'), findsOneWidget);

      await tester.pumpWidget(shell(signedIn: false));
      await tester.pumpAndSettle();
      expect(find.text('profile page'), findsNothing);
      expect(find.widgetWithText(AppBar, 'News feed'), findsOneWidget);
    });
  });

  group('SignUpPromptScreen', () {
    testWidgets('shows the prompt and pops with true once signed in', (tester) async {
      final auth = StreamController<Object?>();
      addTearDown(auth.close);
      bool? result;

      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => SignUpPromptScreen(
                  prompt: 'Create an account!',
                  authChanges: auth.stream,
                  form: const Text('Create an account!'),
                ),
              ));
            },
            child: const Text('go'),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Create an account!'), findsOneWidget);

      auth.add(null); // still a guest
      await tester.pumpAndSettle();
      expect(result, isNull);

      auth.add('a user');
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(find.text('go'), findsOneWidget);
    });
  });
}
