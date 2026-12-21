import 'package:firebase_auth_flutterfire_ui/models/question_response.dart';
import 'package:firebase_auth_flutterfire_ui/questions/question_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wraps a question widget with somewhere to render and a place to collect
/// whatever it reports.
Widget host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  restoreTests();

  group('Date', () {
    testWidgets('reports YYYY/MM/DD once a date is picked', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(host(DateQuestionWidget(
        question: 'Date of birth?',
        firstDate: DateTime(2020),
        lastDate: DateTime(2020, 1, 31),
        onAnswerChanged: (r) => reported = r,
      )));

      expect(find.text('Choose a date'), findsOneWidget);
      expect(reported, isNull, reason: 'unanswered until a date is chosen');

      await tester.tap(find.text('Choose a date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(reported?.value, '2020/01/15');
      // Zero-padded, so the stored form sorts and parses predictably.
      expect(find.text('2020/01/15'), findsOneWidget);
    });

    test('formats single-digit months and days with padding', () {
      expect(formatAnswerDate(DateTime(1990, 5, 2)), '1990/05/02');
      expect(formatAnswerDate(DateTime(2026, 12, 31)), '2026/12/31');
    });
  });

  group('Slider', () {
    Widget slider(
      void Function(QuestionResponse) onChanged, {
      List<String>? options,
      String? left = 'Very poor',
      String? right = 'Excellent',
    }) =>
        host(SliderQuestionWidget(
          question: 'Rate your sleep',
          left_text: left,
          right_text: right,
          options: options,
          onAnswerChanged: onChanged,
        ));

    testWidgets('shows no value and stays unanswered until moved', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(slider((r) => reported = r));

      // A slider sitting at its midpoint would otherwise record "neutral" for
      // anyone who merely scrolled past it.
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Drag the slider to answer'), findsOneWidget);
      expect(reported, isNull);
    });

    testWidgets('shows the current value once moved', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(slider((r) => reported = r));

      await tester.drag(find.byType(Slider), const Offset(-1000, 0));
      await tester.pumpAndSettle();

      expect(reported, isNotNull);
      expect(find.text('Drag the slider to answer'), findsNothing);
      // Whole numbers, not 37.42857142857143.
      expect(int.tryParse(reported!.value! as String), isNotNull);
      expect(find.text(reported!.value! as String), findsOneWidget);
    });

    testWidgets('the value indicator sits below the track', (tester) async {
      // It used to render above, where the floating bubble covered the scale
      // labels exactly while the handle was being dragged past them.
      QuestionResponse? reported;
      await tester.pumpWidget(slider((r) => reported = r));
      await tester.drag(find.byType(Slider), const Offset(-1000, 0));
      await tester.pumpAndSettle();

      final indicator = tester.getCenter(find.text(reported!.value! as String));
      final track = tester.getCenter(find.byType(Slider));
      final labels = tester.getCenter(find.text('Very poor'));

      expect(indicator.dy, greaterThan(track.dy));
      expect(indicator.dy, greaterThan(labels.dy));
    });

    testWidgets('keeps its scale labels visible', (tester) async {
      await tester.pumpWidget(slider((_) {}));

      expect(find.text('Very poor'), findsOneWidget);
      expect(find.text('Excellent'), findsOneWidget);
    });

    group('with an options scale', () {
      const likert = [
        'Strongly disagree',
        'Disagree',
        'Neutral',
        'Agree',
        'Strongly agree',
      ];

      testWidgets('answers with the option text, not a number', (tester) async {
        QuestionResponse? reported;
        await tester.pumpWidget(slider((r) => reported = r, options: likert));

        await tester.drag(find.byType(Slider), const Offset(1000, 0));
        await tester.pumpAndSettle();

        expect(reported!.value, 'Strongly agree');
        expect(find.text('Strongly agree'), findsWidgets);
      });

      testWidgets('stops only on the options, never between them', (tester) async {
        // Five options means five positions, not 101.
        final seen = <String>{};
        await tester.pumpWidget(slider((r) => seen.add(r.value! as String), options: likert));

        final track = tester.getRect(find.byType(Slider));
        for (var i = 0; i <= 20; i++) {
          await tester.dragFrom(
            Offset(track.left + 24, track.center.dy),
            Offset(i * (track.width - 48) / 20, 0),
          );
          await tester.pumpAndSettle();
        }

        expect(seen, isNotEmpty);
        expect(seen.every(likert.contains), isTrue, reason: 'got $seen');
      });

      testWidgets('works without any end labels', (tester) async {
        // The options describe the scale themselves, so left/right text is
        // optional once they are present.
        QuestionResponse? reported;
        await tester.pumpWidget(
          slider((r) => reported = r, options: likert, left: null, right: null),
        );

        await tester.drag(find.byType(Slider), const Offset(1000, 0));
        await tester.pumpAndSettle();

        expect(reported!.value, 'Strongly agree');
      });
    });
  });

  group('Ranking', () {
    testWidgets('reports the starting order without interaction', (tester) async {
      // The order is fully visible, so accepting how it arrived is a real
      // choice — unlike a slider's hidden midpoint.
      QuestionResponse? reported;
      await tester.pumpWidget(host(RankingQuestionWidget(
        question: 'Rank these',
        answer_array: const ['Sleep', 'Energy', 'Strength'],
        onAnswerChanged: (r) => reported = r,
      )));
      await tester.pumpAndSettle();

      expect(reported?.order, ['Sleep', 'Energy', 'Strength']);
    });

    testWidgets('shows every option with its position', (tester) async {
      await tester.pumpWidget(host(RankingQuestionWidget(
        question: 'Rank these',
        answer_array: const ['Sleep', 'Energy', 'Strength'],
        onAnswerChanged: (_) {},
      )));
      await tester.pumpAndSettle();

      for (final option in ['Sleep', 'Energy', 'Strength']) {
        expect(find.text(option), findsOneWidget);
      }
      expect(find.text('1'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));
    });

    testWidgets('reordering reports the new order', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(host(RankingQuestionWidget(
        question: 'Rank these',
        answer_array: const ['Sleep', 'Energy', 'Strength'],
        onAnswerChanged: (r) => reported = r,
      )));
      await tester.pumpAndSettle();

      // Drag the last handle up past the others.
      final handle = find.byIcon(Icons.drag_handle).last;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 12; i++) {
        await gesture.moveBy(const Offset(0, -12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(reported!.order!.first, 'Strength');
      expect(reported!.order, hasLength(3));
      expect(reported!.order!.toSet(), {'Sleep', 'Energy', 'Strength'});
    });
  });

  group('Number', () {
    Widget number(void Function(QuestionResponse) onChanged) => host(NumberQuestionWidget(
          question: 'How tall are you?',
          unit_types: const ['cm', 'inches'],
          onAnswerChanged: onChanged,
        ));

    testWidgets('reports the value with the unit on screen', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(number((r) => reported = r));

      await tester.enterText(find.byType(TextField), '180');
      await tester.pump();

      expect(reported?.value, 180);
      expect(reported?.unit, 'cm');
    });

    testWidgets('switching unit re-reports the same number', (tester) async {
      // Nothing converts — only the label changes — so the stored unit must
      // follow what is displayed at that moment.
      QuestionResponse? reported;
      await tester.pumpWidget(number((r) => reported = r));

      await tester.enterText(find.byType(TextField), '71');
      await tester.pump();
      expect(reported?.unit, 'cm');

      await tester.tap(find.text('inches'));
      await tester.pumpAndSettle();

      expect(reported?.value, 71, reason: 'the number itself is not converted');
      expect(reported?.unit, 'inches');
    });

    testWidgets('an unparseable entry leaves the question unanswered', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(number((r) => reported = r));

      await tester.enterText(find.byType(TextField), '1.2.3');
      await tester.pump();

      expect(reported!.isAnswered, isFalse);
      // Distinct from the hint text, which also lives in this field.
      expect(find.text("That isn't a number"), findsOneWidget);
    });

    testWidgets('clearing the field un-answers it', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(number((r) => reported = r));

      await tester.enterText(find.byType(TextField), '180');
      await tester.pump();
      expect(reported!.isAnswered, isTrue);

      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(reported!.isAnswered, isFalse);
    });

    testWidgets('offers exactly the two units from the question', (tester) async {
      await tester.pumpWidget(number((_) {}));

      expect(find.text('cm'), findsWidgets);
      expect(find.text('inches'), findsOneWidget);
      expect(find.byType(SegmentedButton<String>), findsOneWidget);
    });

    testWidgets('one unit is shown as a label, with no toggle', (tester) async {
      // A toggle with a single option is a control that cannot do anything.
      QuestionResponse? reported;
      await tester.pumpWidget(host(NumberQuestionWidget(
        question: 'How much do you weigh?',
        unit_types: const ['kg'],
        onAnswerChanged: (r) => reported = r,
      )));

      expect(find.byType(SegmentedButton<String>), findsNothing);
      expect(find.text('kg'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '80');
      await tester.pump();

      expect(reported?.value, 80);
      expect(reported?.unit, 'kg');
    });

    testWidgets('no units gives a plain number with nothing attached', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(host(NumberQuestionWidget(
        question: 'How many hours did you sleep?',
        onAnswerChanged: (r) => reported = r,
      )));

      expect(find.byType(SegmentedButton<String>), findsNothing);

      await tester.enterText(find.byType(TextField), '7');
      await tester.pump();

      expect(reported?.value, 7);
      // No unit stored, so nothing spurious reaches Firestore or the prompt.
      expect(reported?.unit, isNull);
      expect(reported?.display, '7');
    });

    testWidgets('accepts a decimal value', (tester) async {
      QuestionResponse? reported;
      await tester.pumpWidget(number((r) => reported = r));

      await tester.enterText(find.byType(TextField), '70.5');
      await tester.pump();

      expect(reported?.value, 70.5);
    });
  });
}

/// Restoring a saved answer: each type shows it and reports it back, and
/// drops what no longer fits the question.
void restoreTests() {
  group('restoring a saved answer', () {
    Future<QuestionResponse?> pumpRestored(
      WidgetTester tester,
      Map<String, dynamic> question,
      QuestionResponse saved,
    ) async {
      QuestionResponse? reported;
      await tester.pumpWidget(
        host(
          QuestionWidget(
            question: question,
            initialAnswer: saved,
            onAnswerChanged: (r) => reported = r,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return reported;
    }

    testWidgets('Radio', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Radio',
        'answer_array': ['A', 'B'],
      }, const QuestionResponse.text('B'));
      expect(reported?.value, 'B');
      expect(tester.widget<Radio<String>>(find.byType(Radio<String>).last).groupValue, 'B');
    });

    testWidgets('Radio ignores an option that was removed', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Radio',
        'answer_array': ['A', 'B'],
      }, const QuestionResponse.text('Gone'));
      expect(reported, isNull);
    });

    testWidgets('Multiple choice keeps only options that still exist', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Multiple choice',
        'answer_array': ['A', 'B', 'C'],
      }, const QuestionResponse.text('C; Gone; A'));
      expect(reported?.value, 'A; C');
    });

    testWidgets('Text input', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Text input',
      }, const QuestionResponse.text('hello'));
      expect(reported?.value, 'hello');
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('Slider with options', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Slider',
        'options': ['Low', 'Mid', 'High'],
      }, const QuestionResponse.text('High'));
      expect(reported?.value, 'High');
      expect(find.text('Drag the slider to answer'), findsNothing);
    });

    testWidgets('plain Slider', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Slider',
        'left_text': 'L',
        'right_text': 'R',
      }, const QuestionResponse.text('73'));
      expect(reported?.value, '73');
    });

    testWidgets('Date', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Date',
      }, const QuestionResponse.text('1990/05/02'));
      expect(reported?.value, '1990/05/02');
      expect(find.text('1990/05/02'), findsOneWidget);
    });

    testWidgets('Ranking keeps the saved order', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Ranking',
        'answer_array': ['A', 'B', 'C'],
      }, QuestionResponse.ranking(['C', 'A', 'B']));
      expect(reported?.order, ['C', 'A', 'B']);
    });

    testWidgets('Ranking falls back when the options changed', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Ranking',
        'answer_array': ['A', 'B', 'D'],
      }, QuestionResponse.ranking(['C', 'A', 'B']));
      expect(reported?.order, ['A', 'B', 'D']);
    });

    testWidgets('Number with its unit', (tester) async {
      final reported = await pumpRestored(tester, {
        'question': 'Q?',
        'question_type': 'Number',
        'unit_types': ['kg', 'lb'],
      }, const QuestionResponse.number(150, 'lb'));
      expect(reported?.value, 150);
      expect(reported?.unit, 'lb');
      expect(find.text('150'), findsOneWidget);
    });
  });

  test('parses stored dates and rejects impossible ones', () {
    expect(parseAnswerDate('1990/05/02'), DateTime(1990, 5, 2));
    expect(parseAnswerDate('2020/02/31'), isNull);
    expect(parseAnswerDate('soon'), isNull);
  });
}
