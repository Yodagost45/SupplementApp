import 'package:firebase_auth_flutterfire_ui/home.dart';
import 'package:firebase_auth_flutterfire_ui/screens/profile_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

void main() {
  Widget profile({
    bool isAdmin = false,
    bool isSubscriber = true,
    ProfileUser? user,
    Future<MeResponse> Function()? loadMe,
  }) => MaterialApp(
    home: HomeScreen(
      loadQuestionnaires: () async => const [
        QuestionnaireSummary(
          id: 'a',
          title: 'Sleep and energy check',
          questionCount: 3,
        ),
      ],
      loadMe: loadMe ??
          () async => MeResponse(
            uid: 'u1',
            accountType: isAdmin
                ? AccountType.admin
                : (isSubscriber ? AccountType.subscriber : AccountType.basic),
          ),
      user:
          user ??
          const ProfileUser(
            displayName: 'Jo Tester',
            email: 'jo.tester@example.com',
          ),
      today: DateTime(2026, 12, 17),
    ),
  );

  test('a blank display name leaves the name line out', () {
    expect(const ProfileUser(displayName: '  ').name, isNull);
    expect(const ProfileUser(displayName: ' Sam ').name, 'Sam');
  });

  testWidgets(
    'header shows the Profile heading, name, three zero stats and both buttons',
    (tester) async {
      await tester.pumpWidget(profile());
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Profile'), findsOneWidget);
      expect(find.text('jo.tester'), findsNothing);
      expect(find.text('Jo Tester'), findsOneWidget);
      expect(find.text('answers\ngenerated'), findsOneWidget);
      expect(find.text('supplement\nstreak'), findsOneWidget);
      expect(find.text('karma'), findsOneWidget);
      expect(find.text('0'), findsAtLeastNWidgets(3));
      expect(
        find.widgetWithText(OutlinedButton, 'Edit profile'),
        findsOneWidget,
      );
      expect(find.text('Generate Results'), findsOneWidget);
      // Compact in the header: no caption.
      expect(
        find.text('Uses your latest saved answers from every quiz.'),
        findsNothing,
      );
    },
  );

  testWidgets('has the five tabs in order, opening on Quizzes', (tester) async {
    await tester.pumpWidget(profile());
    await tester.pumpAndSettle();

    expect(
      [for (final t in profileTabs) t.label],
      [
        'Quizzes',
        'Generated answers',
        'Past searches',
        'Posts and comments',
        'Calendar stats',
      ],
    );
    expect(find.byType(Tab), findsNWidgets(5));
    expect(find.text('Quizzes you can take'), findsOneWidget);
    expect(find.text('Sleep and energy check'), findsOneWidget);
  });

  testWidgets('calendar stats ask non-subscribers to subscribe', (tester) async {
    await tester.pumpWidget(profile(isSubscriber: false));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.calendar_month_outlined).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Calendar stats are for subscribers'), findsOneWidget);
    expect(find.text('December 2026'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, 'Subscribe'));
    await tester.pumpAndSettle();
    expect(find.text('Subscriptions are coming soon'), findsOneWidget);
  });

  testWidgets('each tab shows its own content', (tester) async {
    await tester.pumpWidget(profile());
    await tester.pumpAndSettle();

    Future<void> open(IconData icon) async {
      await tester.tap(find.byIcon(icon).first);
      await tester.pumpAndSettle();
    }

    await open(Icons.auto_awesome_outlined);
    expect(
      find.text('Results you generate will be listed here.'),
      findsOneWidget,
    );

    await open(Icons.history);
    expect(
      find.text('Your past searches will be listed here.'),
      findsOneWidget,
    );

    await open(Icons.chat_bubble_outline);
    expect(
      find.text('Your posts and comments will be listed here.'),
      findsOneWidget,
    );

    await open(Icons.calendar_month_outlined);
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('current streak'), findsOneWidget);
    expect(find.text('31'), findsOneWidget);
  });

  testWidgets('menu offers sign out, without admin tools for non-admins', (
    tester,
  ) async {
    await tester.pumpWidget(profile());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Manage documents'), findsNothing);
    expect(find.text('Edit questionnaires'), findsNothing);
    expect(find.text('Edit news'), findsNothing);
  });

  testWidgets('admins also get the admin tools in the menu', (tester) async {
    await tester.pumpWidget(profile(isAdmin: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Manage documents'), findsOneWidget);
    expect(find.text('Edit questionnaires'), findsOneWidget);
    expect(find.text('Edit news'), findsOneWidget);
  });

  testWidgets('an unreachable backend is announced on the profile', (
    tester,
  ) async {
    await tester.pumpWidget(
      profile(loadMe: () async => throw Exception('offline')),
    );
    await tester.pumpAndSettle();
    expect(find.text("Can't reach the recommendation server"), findsOneWidget);
  });

  testWidgets('a name changed in Edit profile shows on return', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          loadQuestionnaires: () async => const [],
          // No MeResponse needed for this test; an unreachable server is fine.
          loadMe: () async => throw Exception('offline'),
          user: const ProfileUser(displayName: 'Old Name'),
          openAccountSettings: (context) async => opened++,
          refreshUser: () async => const ProfileUser(displayName: 'New Name'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old Name'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Edit profile'));
    await tester.pumpAndSettle();

    expect(opened, 1);
    expect(find.text('New Name'), findsOneWidget);
    expect(find.text('Old Name'), findsNothing);
  });
}
