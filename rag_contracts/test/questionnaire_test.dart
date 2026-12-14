import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

QuestionDefinition q(
  QuestionType type, {
  String question = 'How are you?',
  List<String> answers = const [],
  String? left,
  String? right,
  List<String> options = const [],
  List<String> units = const [],
}) =>
    QuestionDefinition(
      type: type,
      question: question,
      answerArray: answers,
      leftText: left,
      rightText: right,
      options: options,
      unitTypes: units,
    );

void main() {
  group('QuestionType', () {
    test('wire names are the strings the questionnaire screen switches on', () {
      expect(QuestionType.values.map((t) => t.wireName), [
        'Radio',
        'Multiple choice',
        'Text input',
        'Slider',
        'Date',
        'Ranking',
        'Number',
      ]);
    });

    test('an unknown name parses to null rather than a fallback type', () {
      expect(QuestionType.parse('Dropdown'), isNull);
      expect(QuestionType.parse(null), isNull);
    });
  });

  group('toDocument', () {
    test('writes only the fields the type uses', () {
      // Every field filled in, as the editor holds them after a type change.
      const everything = QuestionDefinition(
        type: QuestionType.number,
        question: 'Height?',
        answerArray: ['a', 'b'],
        leftText: 'Low',
        rightText: 'High',
        options: ['x', 'y'],
        unitTypes: ['cm', 'in'],
      );

      expect(everything.toDocument(), {
        'question': 'Height?',
        'question_type': 'Number',
        'unit_types': ['cm', 'in'],
      });
    });

    test('trims text and drops blank entries', () {
      final doc = q(
        QuestionType.radio,
        question: '  Sleep well?  ',
        answers: [' Yes ', '', '   ', 'No'],
      ).toDocument();

      expect(doc['question'], 'Sleep well?');
      expect(doc['answer_array'], ['Yes', 'No']);
    });

    test('a slider omits labels and options that were not given', () {
      final doc = q(QuestionType.slider, options: ['Low', 'Mid', 'High']).toDocument();

      expect(doc.containsKey('left_text'), isFalse);
      expect(doc.containsKey('right_text'), isFalse);
      expect(doc['options'], ['Low', 'Mid', 'High']);
    });

    test('a number with no units has no unit_types field', () {
      expect(q(QuestionType.number).toDocument().containsKey('unit_types'), isFalse);
    });
  });

  group('problems', () {
    test('a text, date or number question needs only its text', () {
      for (final type in [QuestionType.textInput, QuestionType.date, QuestionType.number]) {
        expect(q(type).problems(), isEmpty, reason: type.wireName);
        expect(q(type, question: '  ').problems(), isNotEmpty, reason: type.wireName);
      }
    });

    test('choice questions need two distinct answers', () {
      for (final type in [
        QuestionType.radio,
        QuestionType.multipleChoice,
        QuestionType.ranking,
      ]) {
        expect(q(type, answers: ['Only one']).problems(), isNotEmpty);
        expect(q(type, answers: ['Same', ' Same ']).problems(), isNotEmpty);
        expect(q(type, answers: ['Yes', 'No']).problems(), isEmpty);
      }
    });

    test('a slider needs both labels or at least two options', () {
      expect(q(QuestionType.slider).problems(), isNotEmpty);
      expect(q(QuestionType.slider, left: 'Never').problems(), isNotEmpty);
      expect(q(QuestionType.slider, left: 'Never', right: 'Always').problems(), isEmpty);
      expect(q(QuestionType.slider, options: ['Low', 'High']).problems(), isEmpty);
      expect(
        q(QuestionType.slider, left: 'a', right: 'b', options: ['One']).problems(),
        isNotEmpty,
        reason: 'a one-stop slider cannot move',
      );
    });

    test('a number takes at most two different units', () {
      expect(q(QuestionType.number, units: ['cm', 'in']).problems(), isEmpty);
      expect(q(QuestionType.number, units: ['cm', 'in', 'ft']).problems(), isNotEmpty);
      expect(q(QuestionType.number, units: ['cm', 'cm']).problems(), isNotEmpty);
    });

    test('a draft numbers its question problems', () {
      final draft = QuestionnaireDraft(
        title: '',
        questions: [q(QuestionType.textInput), q(QuestionType.radio)],
      );

      expect(draft.problems(), [
        'The questionnaire needs a title.',
        'Question 2: Add at least two answers.',
      ]);
    });

    test('a draft with no questions is not saveable', () {
      expect(
        const QuestionnaireDraft(title: 'Empty', questions: []).problems(),
        ['Add at least one question.'],
      );
    });
  });

  group('JSON', () {
    test('a detail survives a round trip, paths included', () {
      final detail = QuestionnaireDetail(
        id: 'qn1',
        title: 'Sleep',
        questions: [
          q(QuestionType.slider, left: 'Never', right: 'Always').withPath('Questions/a'),
          q(QuestionType.number, units: ['kg']).withPath('Questions/b'),
        ],
      );

      final decoded = QuestionnaireDetail.fromJson(
        jsonDecode(jsonEncode(detail)) as Map<String, dynamic>,
      );

      expect(decoded.toJson(), detail.toJson());
      expect(decoded.questions.first.id, 'a');
    });

    test('an unknown question_type is rejected rather than guessed', () {
      expect(
        () => QuestionDefinition.fromJson({'question': 'x', 'question_type': 'Dropdown'}),
        throwsFormatException,
      );
    });

    test('summaries round trip', () {
      const list = QuestionnaireListResponse(questionnaires: [
        QuestionnaireSummary(id: 'a', title: 'Sleep', questionCount: 4),
      ]);

      final decoded = QuestionnaireListResponse.fromJson(
        jsonDecode(jsonEncode(list)) as Map<String, dynamic>,
      );
      expect(decoded.toJson(), list.toJson());
    });
  });
}
