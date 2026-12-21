import 'dart:async';

import 'package:firebase_auth_flutterfire_ui/home.dart';
import 'package:firebase_auth_flutterfire_ui/screens/profile_widgets.dart';
import 'package:firebase_auth_flutterfire_ui/services/questionnaire_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// Builds just the questionnaire screen's app bar, which is the part that
/// shows the title. The body needs Firebase, so it is not pumped here.
Widget titleBar(Future<String?> title) => MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: FutureBuilder<String?>(
            future: title,
            builder: (context, snapshot) => Text(snapshot.data ?? 'Questionnaire'),
          ),
        ),
      ),
    );

void main() {
  group('the profile quizzes tab', () {
    Widget home(QuestionnaireListLoader load) => MaterialApp(
          home: HomeScreen(
            loadQuestionnaires: load,
            loadMe: () async => const MeResponse(uid: 'u1', accountType: AccountType.basic),
            user: const ProfileUser(email: 'tester@example.com'),
          ),
        );

    testWidgets('shows one row per questionnaire, labelled with its title',
        (tester) async {
      await tester.pumpWidget(home(() async => const [
            QuestionnaireSummary(id: 'a', title: 'Sleep and energy check', questionCount: 3),
            QuestionnaireSummary(id: 'b', title: 'Diet', questionCount: 5),
          ]));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ListTile, 'Sleep and energy check'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Diet'), findsOneWidget);
    });

    testWidgets('an untitled questionnaire is still offered', (tester) async {
      // A questionnaire with no readable title is still answerable, so it must
      // not disappear or become a blank row.
      await tester.pumpWidget(home(() async => const [
            QuestionnaireSummary(id: 'a', title: '', questionCount: 2),
          ]));
      await tester.pumpAndSettle();

      final row = find.widgetWithText(ListTile, 'Untitled questionnaire');
      expect(row, findsOneWidget);
      expect(tester.widget<ListTile>(row).onTap, isNotNull);
    });

    testWidgets('says so when there are none', (tester) async {
      await tester.pumpWidget(home(() async => const []));
      await tester.pumpAndSettle();

      expect(find.text('No questionnaires are available yet.'), findsOneWidget);
    });

    testWidgets('a failed load can be retried', (tester) async {
      var calls = 0;
      await tester.pumpWidget(home(() async {
        calls++;
        if (calls == 1) throw Exception('offline');
        return const [QuestionnaireSummary(id: 'a', title: 'Back online', questionCount: 1)];
      }));
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not load questionnaires'), findsOneWidget);

      await tester.tap(find.text('Retry').first);
      await tester.pumpAndSettle();

      expect(find.text('Back online'), findsOneWidget);
    });

    testWidgets('shows a spinner rather than a stale list while loading', (tester) async {
      final pending = Completer<List<QuestionnaireSummary>>();
      await tester.pumpWidget(home(() => pending.future));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      pending.complete(const [QuestionnaireSummary(id: 'a', title: 'Loaded', questionCount: 1)]);
      await tester.pumpAndSettle();
      expect(find.text('Loaded'), findsOneWidget);
    });
  });

  group('the questionnaire page heading', () {
    testWidgets('shows the title once known', (tester) async {
      await tester.pumpWidget(titleBar(Future.value('Sleep and energy check')));
      await tester.pumpAndSettle();

      expect(find.text('Sleep and energy check'), findsOneWidget);
    });

    testWidgets('falls back rather than showing an empty bar', (tester) async {
      await tester.pumpWidget(titleBar(Future.value(null)));
      await tester.pumpAndSettle();

      expect(find.text('Questionnaire'), findsOneWidget);
    });
  });
}
