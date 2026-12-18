import 'package:firebase_auth_flutterfire_ui/auth_screens.dart';
import 'package:firebase_auth_flutterfire_ui/main_shell.dart';
import 'package:firebase_auth_flutterfire_ui/screens/news_feed_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real sections, except Profile and News feed, which need Firebase.
List<AppSection> testSections() => [
      for (final section in appSections)
        switch (section.label) {
          'Profile' => AppSection(
              label: section.label,
              icon: section.icon,
              selectedIcon: section.selectedIcon,
              guestPrompt: section.guestPrompt,
              builder: (context) => const Scaffold(body: Text('profile page')),
            ),
          'News feed' => AppSection(
              label: section.label,
              icon: section.icon,
              selectedIcon: section.selectedIcon,
              guestPrompt: section.guestPrompt,
              builder: (context) => NewsFeedScreen(load: () async => const []),
            ),
          _ => section,
        },
    ];

void main() {
  Widget shell({
    bool signedIn = true,
  }) =>
      MaterialApp(
        home: MainShell(
          signedIn: signedIn,
          sections: testSections(),
          signUpBuilder: (_, prompt) => SignUpPopup(
            prompt: prompt,
            form: const Text('sign-up form'),
          ),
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

    testWidgets('Calendar and Profile show the sign-up pop-up over the page', (tester) async {
      await tester.pumpWidget(shell(signedIn: false));

      await tester.tap(find.byIcon(Icons.calendar_month_outlined));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Calendar'), findsOneWidget);
      expect(find.text(appSections[3].guestPrompt!), findsOneWidget);
      expect(find.text('sign-up form'), findsOneWidget);
      expect(find.text('Coming soon'), findsNothing);

      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();
      expect(find.text(appSections[4].guestPrompt!), findsOneWidget);
      // The real profile is not built for a guest.
      expect(find.text('profile page'), findsNothing);
    });

    testWidgets("the pop-up can't be dismissed, but the bar still works", (tester) async {
      await tester.pumpWidget(shell(signedIn: false));
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();

      // Tapping the dimmed area around the pop-up does nothing.
      await tester.tapAt(const Offset(5, 100));
      await tester.pumpAndSettle();
      expect(find.text(appSections[4].guestPrompt!), findsOneWidget);
      final barrier = tester.widget<ModalBarrier>(
        find.descendant(of: find.byType(Stack), matching: find.byType(ModalBarrier)).last,
      );
      expect(barrier.dismissible, isFalse);

      await tester.tap(find.byIcon(Icons.search_outlined));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Search'), findsOneWidget);
      expect(find.text(appSections[4].guestPrompt!), findsNothing);
    });

    testWidgets('signing in removes the pop-up and shows the section', (tester) async {
      await tester.pumpWidget(shell(signedIn: false));
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pumpAndSettle();
      expect(find.text('sign-up form'), findsOneWidget);

      await tester.pumpWidget(shell());
      await tester.pumpAndSettle();
      expect(find.text('sign-up form'), findsNothing);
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

  testWidgets('SignUpPopup shows the prompt above the form, with no close button', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SignUpPopup(prompt: 'Create an account!', form: Text('form')),
      ),
    ));
    expect(find.text('Create an account!'), findsOneWidget);
    expect(find.text('form'), findsOneWidget);
    expect(find.byType(CloseButton), findsNothing);
    expect(find.byType(BackButton), findsNothing);
  });
}
