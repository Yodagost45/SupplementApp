import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth_flutterfire_ui/home.dart';
import 'package:firebase_auth_flutterfire_ui/models/question_response.dart';
import 'package:firebase_auth_flutterfire_ui/questions/quiz_progress_bar.dart';
import 'package:firebase_auth_flutterfire_ui/screens/generate_results_button.dart';
import 'package:firebase_auth_flutterfire_ui/services/answers_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// Enough questions that the page has to scroll on the test screen.
List<Map<String, dynamic>> textQuestions(int count) => [
  for (var i = 0; i < count; i++)
    {'_question_id': 'q$i', 'question': 'Question $i?', 'question_type': 'Text input'},
];

class SaveCall {
  SaveCall(this.questionnaireId, this.answers);
  final String questionnaireId;
  final Map<String, QuestionResponse> answers;
}

void main() {
  group('quiz page buttons', () {
    late List<SaveCall> saves;
    late List<RecommendationRequest> opened;

    setUp(() {
      saves = [];
      opened = [];
    });

    Widget quiz(
      List<Map<String, dynamic>> questions, {
      bool restore = false,
      bool subscriber = true,
      void Function(BuildContext)? openSubscribe,
      QuestionResponse saved = const QuestionResponse.text('stale'),
    }) => MaterialApp(
      home: Scaffold(
        body: FutureQuestionBuilder(
          questionaire_ID: 'quiz1',
          userId: 'u1',
          loadMe: () async => MeResponse(
            uid: 'u1',
            accountType: subscriber ? AccountType.subscriber : AccountType.basic,
          ),
          openSubscribe: openSubscribe ?? (_) {},
          restoreSavedAnswers: restore,
          loadQuestions: (_) async => questions,
          saveAnswers: ({required userId, required questionnaireId, required answers}) async {
            saves.add(SaveCall(questionnaireId, answers));
          },
          combinedSources: CombinedAnswerSources(
            // An answer saved earlier from another quiz, plus a stale one
            // for this quiz that the new save must replace.
            loadSavedAnswers: (_) async => {
              'other': {'o1': const QuestionResponse.text('from another quiz')},
              'quiz1': {'q0': saved},
              'deleted': {'d1': const QuestionResponse.text('inactive')},
            },
            loadActiveIds: () async => {'quiz1', 'other'},
            loadQuestions: (id) async => [
              {'_question_id': 'o1', 'question': 'Other?', 'question_type': 'Text input'},
            ],
          ),
          openResults: (context, request) => opened.add(request),
        ),
      ),
    );

    testWidgets('stay on screen while the questions scroll', (tester) async {
      await tester.pumpWidget(quiz(textQuestions(12)));
      await tester.pumpAndSettle();

      final generate = find.widgetWithText(FilledButton, 'Generate Results');
      final save = find.widgetWithText(OutlinedButton, 'Save');
      expect(generate, findsOneWidget);
      expect(save, findsOneWidget);
      final before = tester.getTopLeft(generate);
      final firstBefore = tester.getTopLeft(find.text('Question 0?'));

      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.text('Question 0?')).dy,
        lessThan(firstBefore.dy - 300),
        reason: 'the questions scrolled',
      );
      expect(tester.getTopLeft(generate), before);
      // Generate Results on the left, Save on the right.
      expect(tester.getCenter(generate).dx, lessThan(tester.getCenter(save).dx));
    });

    testWidgets('Save stores only what was answered and does not generate', (tester) async {
      await tester.pumpWidget(quiz(textQuestions(3)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'yes');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();

      expect(saves, hasLength(1));
      expect(saves.single.questionnaireId, 'quiz1');
      expect(saves.single.answers.keys, ['q0']);
      expect(saves.single.answers['q0']!.value, 'yes');
      expect(opened, isEmpty);
      expect(find.textContaining('Saved 1 answer(s)'), findsOneWidget);
    });

    testWidgets('Save with nothing answered saves nothing', (tester) async {
      await tester.pumpWidget(quiz(textQuestions(2)));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();

      expect(saves, isEmpty);
      expect(find.text('Answer at least one question before saving.'), findsOneWidget);
    });

    testWidgets('Generate Results sends a non-subscriber to subscribe, saving nothing', (
      tester,
    ) async {
      var subscribeOpened = 0;
      await tester.pumpWidget(
        quiz(textQuestions(1), subscriber: false, openSubscribe: (_) => subscribeOpened++),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'yes');
      await tester.tap(find.widgetWithText(FilledButton, 'Generate Results'));
      await tester.pumpAndSettle();

      expect(subscribeOpened, 1);
      expect(saves, isEmpty);
      expect(opened, isEmpty);

      // Save still works for them.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(saves.single.answers.keys, ['q0']);
    });

    testWidgets('Generate Results needs every answer', (tester) async {
      await tester.pumpWidget(quiz(textQuestions(2)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'yes');
      await tester.tap(find.widgetWithText(FilledButton, 'Generate Results'));
      await tester.pumpAndSettle();

      expect(saves, isEmpty);
      expect(opened, isEmpty);
      expect(find.textContaining('1 unanswered'), findsOneWidget);
    });

    testWidgets('Generate Results saves this quiz, then combines every active quiz', (
      tester,
    ) async {
      await tester.pumpWidget(quiz(textQuestions(2)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).at(0), 'a');
      await tester.enterText(find.byType(TextField).at(1), 'b');
      await tester.tap(find.widgetWithText(FilledButton, 'Generate Results'));
      await tester.pumpAndSettle();

      expect(saves.single.answers.keys, ['q0', 'q1']);
      expect(opened.single.questionnaireId, combinedQuestionnaireId);
      expect(
        [for (final a in opened.single.answers) a.answer],
        ['from another quiz', 'a', 'b'],
        reason: 'latest answers only, and nothing from inactive questionnaires',
      );
    });
    testWidgets('reopening a quiz fills in the latest saved answers', (tester) async {
      await tester.pumpWidget(quiz(textQuestions(2), restore: true));
      await tester.pumpAndSettle();

      expect(find.text('Your last saved answers are filled in.'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'stale'), findsOneWidget);

      // A restored answer counts: saving now stores it without retyping.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(saves.single.answers.keys, ['q0']);
      expect(saves.single.answers['q0']!.value, 'stale');
    });

    group('progress bar', () {
      Map<String, dynamic> ranking(String id) => {
        '_question_id': id,
        'question': 'Rank these?',
        'question_type': 'Ranking',
        'answer_array': ['A', 'B', 'C'],
      };

      (int, int) progress(WidgetTester tester) {
        final bar = tester.widget<QuizProgressBar>(find.byType(QuizProgressBar));
        return (bar.answered, bar.total);
      }

      double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

      testWidgets('follows answers given and cleared, and stays put', (tester) async {
        await tester.pumpWidget(quiz(textQuestions(12)));
        await tester.pumpAndSettle();
        expect(progress(tester), (0, 12));

        await tester.enterText(find.byType(TextField).first, 'yes');
        await tester.pumpAndSettle();
        expect(progress(tester), (1, 12));
        final indicator = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        expect(indicator.value, closeTo(1 / 12, 0.001));

        await tester.enterText(find.byType(TextField).first, '');
        await tester.pumpAndSettle();
        expect(progress(tester), (0, 12));

        final before = tester.getTopLeft(find.byType(QuizProgressBar));
        await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.byType(QuizProgressBar)), before);
      });

      testWidgets('starts with the restored answers', (tester) async {
        await tester.pumpWidget(quiz(textQuestions(2), restore: true));
        await tester.pumpAndSettle();
        expect(progress(tester), (1, 2));
      });

      testWidgets('counts a ranking on screen straight away', (tester) async {
        await tester.pumpWidget(quiz([ranking('r')]));
        await tester.pumpAndSettle();
        expect(progress(tester), (1, 1));
      });

      testWidgets('counts and saves a ranking further down only once seen', (tester) async {
        await tester.pumpWidget(quiz([...textQuestions(12), ranking('r')]));
        await tester.pumpAndSettle();
        expect(progress(tester), (0, 13));

        await tester.enterText(find.byType(TextField).first, 'yes');
        await tester.tap(find.widgetWithText(OutlinedButton, 'Save'));
        await tester.pumpAndSettle();
        expect(saves.single.answers.keys, ['q0']);

        await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -5000));
        await tester.pumpAndSettle();
        expect(progress(tester), (2, 13));

        // Still counted after scrolling away again.
        await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 5000));
        await tester.pumpAndSettle();
        expect(progress(tester), (2, 13));
      });

      testWidgets('counts a previously saved ranking without it being seen', (tester) async {
        await tester.pumpWidget(
          quiz(
            [...textQuestions(13).skip(1), ranking('q0')],
            restore: true,
            saved: QuestionResponse.ranking(const ['C', 'A', 'B']),
          ),
        );
        await tester.pumpAndSettle();
        expect(progress(tester), (1, 13));
      });

      testWidgets('a tap goes to the next unanswered question, then wraps', (tester) async {
        await tester.pumpWidget(quiz(textQuestions(12)));
        await tester.pumpAndSettle();
        // Leaves 0, 5 and 11 unanswered.
        for (final i in [1, 2, 3, 4, 6, 7, 8, 9, 10]) {
          await tester.enterText(find.byType(TextField).at(i), 'x');
        }
        // Let the field finish scrolling its caret into view first.
        await tester.pumpAndSettle();
        tester
            .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
            .controller!
            .jumpTo(0);
        await tester.pumpAndSettle();
        final barBottom = tester.getBottomLeft(find.byType(QuizProgressBar)).dy;
        final firstTop = top(tester, 'Question 0?');

        await tester.tap(find.byType(QuizProgressBar));
        await tester.pumpAndSettle();
        expect(top(tester, 'Question 5?'), closeTo(barBottom + 8, 1));

        await tester.tap(find.byType(QuizProgressBar));
        await tester.pumpAndSettle();
        expect(find.text('Question 11?').hitTestable(), findsOneWidget);

        await tester.tap(find.byType(QuizProgressBar));
        await tester.pumpAndSettle();
        expect(top(tester, 'Question 0?'), firstTop);
      });
    });
  });

  group('saved answers', () {
    test('keeps the newest answer to each question', () {
      final latest = latestStoredAnswers([
        StoredAnswer(
          questionnaireId: 'a',
          questionId: 'q1',
          response: const QuestionResponse.text('old'),
          savedAt: DateTime(2026, 1, 1),
        ),
        StoredAnswer(
          questionnaireId: 'a',
          questionId: 'q1',
          response: const QuestionResponse.text('new'),
          savedAt: DateTime(2026, 2, 1),
        ),
        // Same question id in another questionnaire is a different question.
        StoredAnswer(
          questionnaireId: 'b',
          questionId: 'q1',
          response: const QuestionResponse.text('other'),
          savedAt: DateTime(2025, 1, 1),
        ),
      ]);

      expect(latest['a']!['q1']!.value, 'new');
      expect(latest['b']!['q1']!.value, 'other');
    });

    test('a pending server timestamp counts as newest', () {
      final latest = latestStoredAnswers([
        const StoredAnswer(
          questionnaireId: 'a',
          questionId: 'q1',
          response: QuestionResponse.text('just saved'),
        ),
        StoredAnswer(
          questionnaireId: 'a',
          questionId: 'q1',
          response: const QuestionResponse.text('older'),
          savedAt: DateTime(2026, 1, 1),
        ),
      ]);
      expect(latest['a']!['q1']!.value, 'just saved');
    });

    test('rebuilds each stored answer shape', () {
      final ranking = StoredAnswer.fromFirestore({
        'questionaire_ID': 'a',
        'questionaire_question_ID': 'q',
        'user_answer': ['x', 'y'],
        'timestamp': Timestamp.fromDate(DateTime(2026)),
      })!;
      expect(ranking.response.order, ['x', 'y']);
      expect(ranking.savedAt, DateTime(2026));

      final number = StoredAnswer.fromFirestore({
        'questionaire_ID': 'a',
        'questionaire_question_ID': 'q',
        'user_answer': 180,
        'user_answer_unit': 'cm',
      })!;
      expect(number.response.value, 180);
      expect(number.response.unit, 'cm');

      expect(
        StoredAnswer.fromFirestore({'questionaire_ID': 'a', 'questionaire_question_ID': 'q'}),
        isNull,
      );
    });

    test(
      'pairs answers with their questions, dropping removed questions and inactive quizzes',
      () async {
        final answers = await buildAnswersForRecommendation(
          activeIds: {'a'},
          {
            'retired': {'q1': const QuestionResponse.text('old quiz')},
            'a': {
              'q2': const QuestionResponse.text('second'),
              'q1': const QuestionResponse.text('first'),
              'gone': const QuestionResponse.text('orphan'),
            },
          },
          loadQuestions: (_) async => [
            {'_question_id': 'q1', 'question': 'One?', 'question_type': 'Text input'},
            {'_question_id': 'q2', 'question': 'Two?', 'question_type': 'Text input'},
          ],
        );
        expect([for (final a in answers) a.question], ['One?', 'Two?']);
        expect([for (final a in answers) a.answer], ['first', 'second']);
      },
    );
  });

  group('profile Generate Results', () {
    Widget profile({
      required Future<Map<String, Map<String, QuestionResponse>>> Function(String) load,
      required List<RecommendationRequest> opened,
      bool subscriber = true,
      void Function(BuildContext)? openSubscribe,
    }) => MaterialApp(
      home: Scaffold(
        body: GenerateResultsButton(
          currentUserId: 'u1',
          loadMe: () async => MeResponse(
            uid: 'u1',
            accountType: subscriber ? AccountType.subscriber : AccountType.basic,
          ),
          openSubscribe: openSubscribe ?? (_) {},
          sources: CombinedAnswerSources(
            loadSavedAnswers: load,
            loadActiveIds: () async => {'sleep', 'diet'},
            loadQuestions: (id) async => [
              {'_question_id': 'q1', 'question': '$id question?', 'question_type': 'Text input'},
            ],
          ),
          openResults: (context, request) => opened.add(request),
        ),
      ),
    );

    testWidgets('combines saved answers from every quiz', (tester) async {
      final opened = <RecommendationRequest>[];
      await tester.pumpWidget(
        profile(
          load: (_) async => {
            'sleep': {'q1': const QuestionResponse.text('badly')},
            'diet': {'q1': const QuestionResponse.text('vegan')},
            'retired': {'q1': const QuestionResponse.text('ignored')},
          },
          opened: opened,
        ),
      );

      await tester.tap(find.text('Generate Results'));
      await tester.pumpAndSettle();

      expect(opened.single.questionnaireId, combinedQuestionnaireId);
      expect(
        [for (final a in opened.single.answers) a.question],
        ['diet question?', 'sleep question?'],
      );
    });

    testWidgets('sends a non-subscriber to subscribe instead', (tester) async {
      final opened = <RecommendationRequest>[];
      var loads = 0;
      var subscribeOpened = 0;
      await tester.pumpWidget(profile(
        load: (_) async {
          loads++;
          return {};
        },
        opened: opened,
        subscriber: false,
        openSubscribe: (_) => subscribeOpened++,
      ));

      await tester.tap(find.text('Generate Results'));
      await tester.pumpAndSettle();

      expect(subscribeOpened, 1);
      expect(loads, 0);
      expect(opened, isEmpty);
    });

    testWidgets('says so when nothing is saved', (tester) async {
      final opened = <RecommendationRequest>[];
      await tester.pumpWidget(profile(load: (_) async => {}, opened: opened));

      await tester.tap(find.text('Generate Results'));
      await tester.pumpAndSettle();

      expect(opened, isEmpty);
      expect(find.textContaining('No saved answers yet'), findsOneWidget);
    });
  });
}
