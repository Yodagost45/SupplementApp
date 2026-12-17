import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

/// Every type crosses the wire as JSON text, so round-trip through
/// encode/decode rather than passing the map straight back — that is what
/// catches a DateTime or enum that only survives in-process.
T reencode<T>(Object value, T Function(Map<String, dynamic>) parse) =>
    parse(jsonDecode(jsonEncode(value)) as Map<String, dynamic>);

const _sampleResult = RecommendationResult(
  recommendations: [
    Recommendation(
      supplement: 'Magnesium',
      priority: Priority.high,
      rationale: 'Reported poor sleep and muscle cramps.',
      evidenceTier: EvidenceTier.tier3,
      dose: '~250 mg elemental Mg/day',
      cautions: ['Reduce dose in renal impairment.'],
      citations: [
        Citation(fileId: 'f1', fileName: 'Magnesium.txt', chunkIndex: 6),
      ],
    ),
  ],
  summary: 'One suggestion, weak evidence.',
  notCovered: [NotCoveredItem(concern: 'Ashwagandha', detail: 'No document covers it.')],
);

void main() {
  group('AgentEvent', () {
    final samples = <AgentEvent>[
      const TokenEvent('hello '),
      const ThinkingEvent('considering the dose'),
      const ToolStartEvent(toolUseId: 'toolu_1', query: 'magnesium glycinate'),
      const ToolEndEvent(
        toolUseId: 'toolu_1',
        sources: [
          Citation(
            fileId: 'f1',
            fileName: 'notes.md',
            chunkIndex: 3,
            snippet: 'Magnesium glycinate is…',
            distance: 0.21,
          ),
        ],
      ),
      const RecommendationsEvent(_sampleResult),
      const DoneEvent(stopReason: 'end_turn', inputTokens: 1200, outputTokens: 340),
      const ErrorEvent(code: 'upstream_error', message: 'Anthropic returned 529.'),
    ];

    for (final sample in samples) {
      test('${sample.toJson()['type']} survives a round trip', () {
        final decoded = reencode(sample, AgentEvent.fromJson);

        expect(decoded.runtimeType, sample.runtimeType);
        expect(decoded.toJson(), sample.toJson());
      });
    }

    test('an unknown type decodes to an error rather than throwing', () {
      final decoded = AgentEvent.fromJson({'type': 'from_the_future'});

      expect(decoded, isA<ErrorEvent>());
      expect((decoded as ErrorEvent).code, 'unknown_event');
    });

    test('switching over the sealed hierarchy is exhaustive', () {
      // Compiles only while every subtype is covered — if a new event is added
      // without updating consumers, this stops building.
      String describe(AgentEvent event) => switch (event) {
            TokenEvent() => 'token',
            ThinkingEvent() => 'thinking',
            ToolStartEvent() => 'tool_start',
            ToolEndEvent() => 'tool_end',
            RecommendationsEvent() => 'recommendations',
            DoneEvent() => 'done',
            ErrorEvent() => 'error',
          };

      expect(samples.map(describe), [
        'token',
        'thinking',
        'tool_start',
        'tool_end',
        'recommendations',
        'done',
        'error',
      ]);
    });
  });

  group('QuestionAnswer', () {
    test('a slider answer carries its scale into the description', () {
      // A bare "7" is directionless: 7 for "sleep quality" and 7 for "trouble
      // sleeping" mean opposite things.
      const answer = QuestionAnswer(
        question: 'How would you rate your sleep?',
        questionType: 'Slider',
        answer: '7',
        scaleLow: 'Very poor',
        scaleHigh: 'Excellent',
      );

      expect(answer.describeAnswer(), '7 on a scale from "Very poor" to "Excellent"');
    });

    test('a slider with no labels degrades to the raw value', () {
      const answer = QuestionAnswer(
        question: 'Rate it',
        questionType: 'Slider',
        answer: '7',
      );

      expect(answer.describeAnswer(), '7');
    });

    test('other question types pass the answer through unchanged', () {
      for (final type in ['Radio', 'Multiple choice', 'Text input']) {
        final answer = QuestionAnswer(
          question: 'q',
          questionType: type,
          answer: 'Low energy, Muscle cramps',
        );
        expect(answer.describeAnswer(), 'Low energy, Muscle cramps');
      }
    });

    test('a ranking keeps its order through a round trip', () {
      // The order is the answer; a set would be a different claim.
      const answer = QuestionAnswer(
        question: 'Rank these',
        questionType: 'Ranking',
        answer: 'Sleep, Energy, Strength',
        rankedAnswers: ['Sleep', 'Energy', 'Strength'],
      );

      final decoded = reencode(answer, QuestionAnswer.fromJson);

      expect(decoded.rankedAnswers, ['Sleep', 'Energy', 'Strength']);
      expect(
        decoded.describeAnswer(),
        'ranked most preferred first — 1. Sleep; 2. Energy; 3. Strength',
      );
    });

    test('a number is meaningless without its unit, so the unit travels', () {
      const cm = QuestionAnswer(
        question: 'Height?',
        questionType: 'Number',
        answer: '180',
        unit: 'cm',
      );
      const inches = QuestionAnswer(
        question: 'Height?',
        questionType: 'Number',
        answer: '180',
        unit: 'inches',
      );

      expect(reencode(cm, QuestionAnswer.fromJson).describeAnswer(), '180 cm');
      expect(reencode(inches, QuestionAnswer.fromJson).describeAnswer(), '180 inches');
      expect(cm.describeAnswer(), isNot(inches.describeAnswer()));
    });

    test('a date describes as stored', () {
      const answer = QuestionAnswer(
        question: 'Date of birth?',
        questionType: 'Date',
        answer: '1990/05/12',
      );

      expect(answer.describeAnswer(), '1990/05/12');
    });

    test('survives a round trip with its scale intact', () {
      const answer = QuestionAnswer(
        question: 'Sleep?',
        questionType: 'Slider',
        answer: '3',
        scaleLow: 'Never',
        scaleHigh: 'Always',
      );

      final decoded = reencode(answer, QuestionAnswer.fromJson);
      expect(decoded.describeAnswer(), answer.describeAnswer());
    });
  });

  group('RecommendationResult', () {
    test('survives a round trip', () {
      final decoded = reencode(_sampleResult, RecommendationResult.fromJson);

      expect(decoded.toJson(), _sampleResult.toJson());
      expect(decoded.recommendations.single.priority, Priority.high);
      expect(decoded.recommendations.single.evidenceTier, EvidenceTier.tier3);
      expect(decoded.notCovered.single.concern, 'Ashwagandha');
      expect(decoded.notCovered.single.detail, 'No document covers it.');
    });

    test('an unrecognised enum value degrades instead of throwing', () {
      expect(Priority.parse('urgent'), Priority.low);
      expect(Priority.parse(null), Priority.low);
      expect(EvidenceTier.parse('tier_9'), EvidenceTier.unclear);
    });

    test('a bare string notCovered entry still parses', () {
      // Keeps a newer app from crashing against a backend still sending the
      // old flat list.
      final decoded = RecommendationResult.fromJson({
        'notCovered': ['ashwagandha'],
      });

      expect(decoded.notCovered.single.concern, 'ashwagandha');
      expect(decoded.notCovered.single.detail, '');
    });

    test('an empty result is still valid', () {
      final decoded = RecommendationResult.fromJson({});

      expect(decoded.recommendations, isEmpty);
      expect(decoded.notCovered, isEmpty);
      expect(decoded.summary, '');
    });
  });

  test('RecommendationRequest round-trips', () {
    const request = RecommendationRequest(
      questionnaireId: 'W7jyKf4VWHrPCwVsEB2r',
      answers: [
        QuestionAnswer(question: 'Sleep?', questionType: 'Radio', answer: 'Poorly'),
      ],
    );

    final decoded = reencode(request, RecommendationRequest.fromJson);
    expect(decoded.questionnaireId, request.questionnaireId);
    expect(decoded.answers.single.answer, 'Poorly');
  });

  test('MeResponse round-trips and defaults to non-admin', () {
    for (final type in AccountType.values) {
      expect(reencode(MeResponse(uid: 'u1', accountType: type), MeResponse.fromJson).accountType, type);
    }
    expect(MeResponse.fromJson(const {}).accountType, AccountType.basic);
    expect(MeResponse.fromJson(const {'isAdmin': true}).accountType, AccountType.admin);
    expect(AccountType.parse('Admin'), AccountType.basic);
    expect(AccountType.parse(null), AccountType.basic);
    expect(AccountType.admin.isSubscriber, isTrue);
    expect(AccountType.subscriber.isAdmin, isFalse);
    expect(AccountType.basic.isSubscriber, isFalse);
  });

  test('FileSummary keeps createdAt in UTC across a round trip', () {
    final summary = FileSummary(
      fileId: 'f1',
      fileName: 'study.md',
      bytes: 4096,
      chunkCount: 7,
      status: FileStatus.ready,
      createdAt: DateTime.utc(2026, 8, 26, 12, 30),
      uploadedBy: 'admin-uid',
    );

    final decoded = reencode(summary, FileSummary.fromJson);

    expect(decoded.createdAt, summary.createdAt);
    expect(decoded.createdAt.isUtc, isTrue);
    expect(decoded.status, FileStatus.ready);
    expect(decoded.uploadedBy, 'admin-uid');
  });

  test('an unrecognised status degrades to processing rather than throwing', () {
    expect(FileStatus.parse('quarantined'), FileStatus.processing);
    expect(FileStatus.parse(null), FileStatus.processing);
  });
}
