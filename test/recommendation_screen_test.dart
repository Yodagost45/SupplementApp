import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth_flutterfire_ui/screens/recommendation_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_contracts/rag_contracts.dart';

const _request = RecommendationRequest(
  questionnaireId: 'q1',
  answers: [
    QuestionAnswer(question: 'Sleep?', questionType: 'Radio', answer: 'Poorly'),
  ],
);

/// Builds the screen over a scripted event stream. [gate], when supplied, lets
/// a test hold the stream open to inspect the in-progress state.
Widget screenFor(List<AgentEvent> events, {Completer<void>? gate}) {
  final client = RagApiClient(
    baseUrl: Uri.parse('http://backend.test'),
    idTokenProvider: () async => 'token',
    httpClient: MockClient.streaming((request, _) async {
      final controller = StreamController<List<int>>();
      () async {
        for (final event in events) {
          controller.add(utf8.encode('data: ${jsonEncode(event.toJson())}\n\n'));
          // Let the widget rebuild between events.
          await Future<void>.delayed(Duration.zero);
        }
        if (gate != null) await gate.future;
        await controller.close();
      }();
      return http.StreamedResponse(controller.stream, 200, request: request);
    }),
  );

  return MaterialApp(home: RecommendationScreen(api: client, request: _request));
}

const _result = RecommendationResult(
  recommendations: [
    Recommendation(
      supplement: 'Magnesium',
      priority: Priority.high,
      rationale: 'You reported poor sleep and cramps.',
      evidenceTier: EvidenceTier.tier3,
      dose: '250 mg elemental Mg/day',
      cautions: ['Reduce dose in renal impairment.'],
      citations: [Citation(fileId: 'f1', fileName: 'Magnesium.txt', chunkIndex: 6)],
    ),
  ],
  summary: 'One suggestion, on weak evidence.',
  notCovered: ['Frequent headaches'],
);

void main() {
  testWidgets('shows searches as progress while working', (tester) async {
    final gate = Completer<void>();
    await tester.pumpWidget(screenFor(
      [const ToolStartEvent(toolUseId: 't1', query: 'magnesium for sleep')],
      gate: gate,
    ));
    await tester.pump();
    await tester.pump();

    // A bare spinner for a minute-long request tells the user nothing; the
    // queries show it working through their answers.
    expect(find.text('magnesium for sleep'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('renders a recommendation with its evidence tier and citations', (tester) async {
    await tester.pumpWidget(screenFor(const [
      RecommendationsEvent(_result),
      DoneEvent(stopReason: 'end_turn'),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Magnesium'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
    // Spelled out, so a weak recommendation cannot read like a strong one.
    expect(find.text('Tier 3 — weak or inconsistent'), findsOneWidget);
    expect(find.text('250 mg elemental Mg/day'), findsOneWidget);
    expect(find.text('• Reduce dose in renal impairment.'), findsOneWidget);
    expect(find.text('Magnesium.txt #6'), findsOneWidget);
    expect(find.text('One suggestion, on weak evidence.'), findsOneWidget);
  });

  testWidgets('surfaces notCovered rather than hiding it', (tester) async {
    await tester.pumpWidget(screenFor(const [
      RecommendationsEvent(_result),
      DoneEvent(stopReason: 'end_turn'),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Not covered by these documents'), findsOneWidget);
    expect(find.text('• Frequent headaches'), findsOneWidget);
  });

  testWidgets('always shows the medical disclaimer alongside results', (tester) async {
    await tester.pumpWidget(screenFor(const [
      RecommendationsEvent(_result),
      DoneEvent(stopReason: 'end_turn'),
    ]));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('not personal medical advice'),
      findsOneWidget,
    );
  });

  testWidgets('an empty recommendation list says so plainly', (tester) async {
    await tester.pumpWidget(screenFor(const [
      RecommendationsEvent(RecommendationResult(
        recommendations: [],
        summary: 'Nothing indicated.',
        notCovered: [],
      )),
      DoneEvent(stopReason: 'end_turn'),
    ]));
    await tester.pumpAndSettle();

    expect(find.textContaining('do not support any specific'), findsOneWidget);
  });

  testWidgets('an error event becomes a retryable failure state', (tester) async {
    await tester.pumpWidget(screenFor(const [
      ErrorEvent(code: 'refusal', message: 'These answers could not be analysed.'),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('These answers could not be analysed.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a stream that ends with no result does not spin forever', (tester) async {
    // A dropped connection mid-analysis would otherwise leave the spinner up
    // indefinitely with no way out.
    await tester.pumpWidget(screenFor(const []));
    await tester.pumpAndSettle();

    expect(find.textContaining('connection closed'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
