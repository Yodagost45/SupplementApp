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
                builder: (context) => const Scaffold(body: Text('profile page')),
              )
            : section,
    ];

void main() {
  Widget shell() => MaterialApp(home: MainShell(sections: testSections()));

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
}
