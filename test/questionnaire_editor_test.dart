import 'dart:convert';

import 'package:firebase_auth_flutterfire_ui/screens/admin_questionnaires_screen.dart';
import 'package:firebase_auth_flutterfire_ui/screens/questionnaire_editor_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// A fake backend: answers from [respond] and records every request.
class FakeBackend {
  FakeBackend(this.respond);

  final http.Response Function(http.Request request) respond;
  final List<http.Request> requests = [];

  late final api = RagApiClient(
    baseUrl: Uri.parse('http://backend.test'),
    httpClient: MockClient((request) async {
      requests.add(request);
      return respond(request);
    }),
    idTokenProvider: () async => 'token',
  );

  Iterable<http.Request> where(String method) => requests.where((r) => r.method == method);
}

http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

/// Opens [screen] from a launcher page, so a pop has somewhere to go and its
/// result can be checked.
Future<List<Object?>> pumpLaunched(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1000, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final results = <Object?>[];
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async =>
              results.add(await Navigator.push(context, MaterialPageRoute(builder: (_) => screen))),
          child: const Text('launch'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('launch'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> chooseType(WidgetTester tester, String type, {int card = 0}) async {
  await tester.tap(find.byType(DropdownButtonFormField<QuestionType>).at(card));
  await tester.pumpAndSettle();
  await tester.tap(find.text(type).last);
  await tester.pumpAndSettle();
}

Finder field(String label) => find.widgetWithText(TextField, label);

void main() {
  group('question type inputs', () {
    late FakeBackend backend;
    setUp(() => backend = FakeBackend((_) => json({})));

    Future<void> openNew(WidgetTester tester) =>
        pumpLaunched(tester, QuestionnaireEditorScreen(api: backend.api));

    testWidgets('a new questionnaire starts with one text question', (tester) async {
      await openNew(tester);

      expect(find.text('Question 1'), findsOneWidget);
      expect(find.text('Text input'), findsOneWidget);
      expect(field('Question'), findsOneWidget);
      expect(find.text('Add answer'), findsNothing);
    });

    for (final type in ['Radio', 'Multiple choice']) {
      testWidgets('$type starts with one answer box and can add more', (tester) async {
        await openNew(tester);
        await chooseType(tester, type);

        expect(field('Answer 1'), findsOneWidget);
        expect(field('Answer 2'), findsNothing);

        await tester.tap(find.text('Add answer'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add answer'));
        await tester.pumpAndSettle();

        expect(field('Answer 3'), findsOneWidget);
      });
    }

    testWidgets('Ranking takes a growable list of items', (tester) async {
      await openNew(tester);
      await chooseType(tester, 'Ranking');

      expect(field('Item 1'), findsOneWidget);
      await tester.tap(find.text('Add item'));
      await tester.pumpAndSettle();
      expect(field('Item 2'), findsOneWidget);
    });

    testWidgets('Slider shows only + buttons until labels or options are added',
        (tester) async {
      await openNew(tester);
      await chooseType(tester, 'Slider');

      expect(field('Left label'), findsNothing);
      expect(field('Right label'), findsNothing);
      expect(field('Option 1'), findsNothing);

      await tester.tap(find.widgetWithText(TextButton, 'Left label'));
      await tester.pumpAndSettle();
      expect(field('Left label'), findsOneWidget);
      expect(field('Right label'), findsNothing);

      for (var i = 0; i < 4; i++) {
        await tester.tap(find.text('Add scale option'));
        await tester.pumpAndSettle();
      }
      expect(field('Option 4'), findsOneWidget);

      // And a label can be taken away again.
      await tester.tap(find.byTooltip('Remove left label'));
      await tester.pumpAndSettle();
      expect(field('Left label'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Left label'), findsOneWidget);
    });

    testWidgets('Number allows at most two units', (tester) async {
      await openNew(tester);
      await chooseType(tester, 'Number');

      expect(field('Unit 1'), findsNothing);
      await tester.tap(find.text('Add unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add unit'));
      await tester.pumpAndSettle();

      expect(field('Unit 2'), findsOneWidget);
      expect(find.text('Add unit'), findsNothing);
    });

    testWidgets('Date needs only the question', (tester) async {
      await openNew(tester);
      await chooseType(tester, 'Date');

      expect(find.byType(TextField), findsNWidgets(2)); // title + question
      expect(find.byIcon(Icons.add), findsOneWidget); // only "Add question"
    });

    testWidgets('typed answers survive a change of type and back', (tester) async {
      await openNew(tester);
      await chooseType(tester, 'Radio');
      await tester.enterText(field('Answer 1'), 'Often');

      await chooseType(tester, 'Ranking');
      await chooseType(tester, 'Radio');

      expect(find.text('Often'), findsOneWidget);
    });
  });

  group('saving', () {
    testWidgets('an incomplete questionnaire is not sent, and says why', (tester) async {
      final backend = FakeBackend((_) => json({}));
      await pumpLaunched(tester, QuestionnaireEditorScreen(api: backend.api));

      await chooseType(tester, 'Radio');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(backend.requests, isEmpty);
      expect(find.text('The questionnaire needs a title.'), findsOneWidget);
      expect(find.text('Add at least two answers.'), findsOneWidget);
    });

    testWidgets('a new questionnaire is POSTed with only each type\'s fields',
        (tester) async {
      final backend = FakeBackend((request) => json(
            {'id': 'new', 'title': 'Sleep', 'questions': []},
            201,
          ));
      final results = await pumpLaunched(tester, QuestionnaireEditorScreen(api: backend.api));

      await tester.enterText(field('Questionnaire title'), 'Sleep');
      await chooseType(tester, 'Radio');
      await tester.enterText(field('Question'), 'Do you sleep well?');
      await tester.enterText(field('Answer 1'), 'Yes');
      await tester.tap(find.text('Add answer'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Answer 2'), 'No');

      await tester.tap(find.text('Add question'));
      await tester.pumpAndSettle();
      await chooseType(tester, 'Slider', card: 1);
      await tester.enterText(field('Question').last, 'Energy?');
      await tester.tap(find.text('Add scale option'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add scale option'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Option 1'), 'Low');
      await tester.enterText(field('Option 2'), 'High');

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final post = backend.where('POST').single;
      expect(post.url.path, '/questionnaires');
      expect(jsonDecode(post.body), {
        'title': 'Sleep',
        'questions': [
          {
            'question': 'Do you sleep well?',
            'question_type': 'Radio',
            'answer_array': ['Yes', 'No'],
          },
          {
            'question': 'Energy?',
            'question_type': 'Slider',
            'options': ['Low', 'High'],
          },
        ],
      });
      expect(results, [true], reason: 'pops with true so the list reloads');
    });

    testWidgets('editing keeps each question\'s path and PUTs', (tester) async {
      final backend = FakeBackend((request) => request.method == 'GET'
          ? json({
              'id': 'qn1',
              'title': 'Body',
              'questions': [
                {
                  'path': 'Questions/height',
                  'question': 'Height?',
                  'question_type': 'Number',
                  'unit_types': ['cm', 'in'],
                },
              ],
            })
          : json({'id': 'qn1', 'title': 'Body', 'questions': []}));

      await pumpLaunched(
        tester,
        QuestionnaireEditorScreen(api: backend.api, questionnaireId: 'qn1'),
      );

      expect(find.text('Body'), findsOneWidget);
      // Opens collapsed, as a one-line summary.
      expect(find.text('1. Number · Height?'), findsOneWidget);
      expect(field('Question'), findsNothing);

      await tester.tap(find.text('1. Number · Height?'));
      await tester.pumpAndSettle();
      expect(find.text('Height?'), findsOneWidget);
      expect(find.text('in'), findsOneWidget);
      expect(find.text('Add unit'), findsNothing, reason: 'already has two');

      await tester.enterText(field('Question'), 'Your height?');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final put = backend.where('PUT').single;
      expect(put.url.path, '/questionnaires/qn1');
      final question = (jsonDecode(put.body)['questions'] as List).single as Map;
      expect(question['path'], 'Questions/height');
      expect(question['question'], 'Your height?');
    });

    testWidgets('a server rejection is shown and the editor stays open', (tester) async {
      final backend = FakeBackend((_) => json(
            {'code': 'not_admin', 'message': 'This action is restricted to administrators.'},
            403,
          ));
      final results = await pumpLaunched(tester, QuestionnaireEditorScreen(api: backend.api));

      await tester.enterText(field('Questionnaire title'), 'Sleep');
      await tester.enterText(field('Question'), 'Anything else?');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('This action is restricted to administrators.'), findsOneWidget);
      expect(find.text('New questionnaire'), findsOneWidget);
      expect(results, isEmpty);
    });

    testWidgets('leaving with unsaved edits asks first', (tester) async {
      final backend = FakeBackend((_) => json({}));
      final results = await pumpLaunched(tester, QuestionnaireEditorScreen(api: backend.api));

      await tester.enterText(field('Questionnaire title'), 'Half done');
      // Lets the edit rebuild the screen, as it would between keystrokes.
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.text('launch'), findsOneWidget);
      expect(results, [null]);
    });
  });

  group('collapsing', () {
    FakeBackend loaded(int count) => FakeBackend((_) => json({
          'id': 'qn1',
          'title': 'Long one',
          'questions': [
            for (var i = 0; i < count; i++)
              {
                'path': 'Questions/q$i',
                'question': 'Question text $i',
                'question_type': 'Text input',
              },
          ],
        }));

    testWidgets('an existing questionnaire opens with every question collapsed',
        (tester) async {
      final backend = loaded(30);
      await pumpLaunched(
        tester,
        QuestionnaireEditorScreen(api: backend.api, questionnaireId: 'qn1'),
      );

      expect(find.text('30 questions'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<QuestionType>), findsNothing);
      expect(find.text('1. Text input · Question text 0'), findsOneWidget);
    });

    testWidgets('expand all and collapse all', (tester) async {
      final backend = loaded(3);
      await pumpLaunched(
        tester,
        QuestionnaireEditorScreen(api: backend.api, questionnaireId: 'qn1'),
      );

      await tester.tap(find.text('Expand all'));
      await tester.pumpAndSettle();
      expect(field('Question'), findsNWidgets(3));

      await tester.tap(find.text('Collapse all'));
      await tester.pumpAndSettle();
      expect(field('Question'), findsNothing);
    });

    testWidgets('a failed save opens the questions that need fixing', (tester) async {
      final backend = FakeBackend((_) => json({
            'id': 'qn1',
            'title': 'Long one',
            'questions': [
              {'path': 'Questions/ok', 'question': 'Fine', 'question_type': 'Date'},
              {
                'path': 'Questions/bad',
                'question': 'Pick one',
                'question_type': 'Radio',
                'answer_array': ['Only'],
              },
            ],
          }));
      await pumpLaunched(
        tester,
        QuestionnaireEditorScreen(api: backend.api, questionnaireId: 'qn1'),
      );

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(backend.where('PUT'), isEmpty);
      expect(find.text('Add at least two answers.'), findsOneWidget);
      expect(find.text('1. Date · Fine'), findsOneWidget, reason: 'stays collapsed');
    });
  });

  group('the questionnaire list', () {
    testWidgets('lists questionnaires and deletes one after confirming', (tester) async {
      var deleted = false;
      final backend = FakeBackend((request) {
        if (request.method == 'DELETE') {
          deleted = true;
          return json({'id': 'a', 'title': 'Sleep'});
        }
        return json({
          'questionnaires': [
            {'id': 'a', 'title': 'Sleep', 'questionCount': 3},
            if (!deleted) {'id': 'b', 'title': 'Diet', 'questionCount': 1},
          ],
        });
      });

      await pumpLaunched(tester, AdminQuestionnairesScreen(api: backend.api));

      expect(find.text('Sleep'), findsOneWidget);
      expect(find.text('3 questions'), findsOneWidget);
      expect(find.text('1 question'), findsOneWidget);

      await tester.tap(find.byTooltip('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('Delete "Diet"?'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(backend.where('DELETE').single.url.path, '/questionnaires/b');
      expect(find.text('Diet'), findsNothing);
    });

    testWidgets('cancelling a delete sends nothing', (tester) async {
      final backend = FakeBackend((_) => json({
            'questionnaires': [
              {'id': 'a', 'title': 'Sleep', 'questionCount': 3},
            ],
          }));
      await pumpLaunched(tester, AdminQuestionnairesScreen(api: backend.api));

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(backend.where('DELETE'), isEmpty);
    });

    testWidgets('a backend without Firestore credentials explains itself', (tester) async {
      final backend = FakeBackend((_) => json(
            UnconfiguredQuestionnaireStoreError.body,
            503,
          ));
      await pumpLaunched(tester, AdminQuestionnairesScreen(api: backend.api));

      expect(find.textContaining('GOOGLE_APPLICATION_CREDENTIALS'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}

/// The body the backend sends when it has no service-account key.
abstract final class UnconfiguredQuestionnaireStoreError {
  static const body = {
    'code': 'questionnaires_unavailable',
    'message': 'Questionnaire editing is not set up on the server. Set '
        'GOOGLE_APPLICATION_CREDENTIALS in backend/.env to a Firebase '
        'service-account key file and restart the backend.',
  };
}
