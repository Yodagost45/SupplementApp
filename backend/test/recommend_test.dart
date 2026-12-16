import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'anthropic_client_test.dart' show sse, textTurn;

/// A corpus with fixed hits, recording how it was queried.
class FakeStore implements VectorStore {
  FakeStore([this.hits = const []]);

  List<RetrievedChunk> hits;
  final List<List<String>?> fileIdFilters = [];
  var searchCount = 0;

  @override
  Future<List<RetrievedChunk>> search({
    required List<double> embedding,
    int nResults = 8,
    List<String>? fileIds,
  }) async {
    searchCount++;
    fileIdFilters.add(fileIds);
    return hits;
  }

  @override
  Future<void> replaceFile({
    required String fileId,
    required String fileName,
    required int fileBytes,
    required String uploadedBy,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {}

  @override
  Future<void> deleteFile(String fileId) async {}

  @override
  Future<List<FileSummary>> listFiles() async => const [];

  @override
  Future<FileSummary?> findFile(String fileId) async => null;

  @override
  Future<void> ping() async {}
}

RetrievedChunk hit(String file, int index, String text) => RetrievedChunk(
      id: '$file#$index',
      fileId: file,
      fileName: file,
      chunkIndex: index,
      text: text,
      distance: 0.3,
    );

VoyageClient fakeVoyage() => VoyageClient(
      apiKey: 'pa-test',
      httpClient: MockClient((request) async {
        final inputs = ((jsonDecode(request.body) as Map)['input'] as List);
        return http.Response(
          jsonEncode({
            'data': [
              for (var i = 0; i < inputs.length; i++)
                {
                  'index': i,
                  'embedding': [0.1, 0.2, 0.3],
                },
            ],
          }),
          200,
        );
      }),
    );

({AnthropicClient client, List<Map<String, dynamic>> requests}) scripted(List<String> turns) {
  final requests = <Map<String, dynamic>>[];
  var call = 0;
  final client = AnthropicClient(
    apiKey: 'sk-ant-test',
    httpClient: MockClient.streaming((request, bodyStream) async {
      requests.add(jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>);
      final body = turns[call.clamp(0, turns.length - 1)];
      call++;
      return http.StreamedResponse(Stream.value(utf8.encode(body)), 200, request: request);
    }),
  );
  return (client: client, requests: requests);
}

String searchTurn(String toolUseId, String query) => sse([
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'tool_use', 'id': toolUseId, 'name': 'search_documents'},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode({'query': query}),
        },
      },
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use'},
      },
    ]);

const _resultJson = {
  'summary': 'Magnesium looks worth considering.',
  'recommendations': [
    {
      'supplement': 'Magnesium',
      'priority': 'high',
      'rationale': 'You reported poor sleep and cramps.',
      'evidenceTier': 'tier3',
      'dose': '~250 mg elemental Mg/day',
      'cautions': ['Reduce in renal impairment.'],
      'citations': [
        {'fileName': 'Magnesium.txt', 'chunkIndex': 6},
      ],
    },
  ],
  'notCovered': [
    {'concern': 'Ashwagandha', 'detail': 'Not covered by any document.'},
  ],
};

Request recommendRequest(Object body, {String uid = 'user-1'}) => Request(
      'POST',
      Uri.parse('http://localhost/recommend'),
      headers: {'content-type': 'application/json'},
      body: body is String ? body : jsonEncode(body),
      context: {'uid': uid},
    );

Object questionnaire({List<QuestionAnswer>? answers}) => RecommendationRequest(
      questionnaireId: 'q1',
      answers: answers ??
          const [
            QuestionAnswer(
              question: 'How is your sleep?',
              questionType: 'Slider',
              answer: '2',
              scaleLow: 'Very poor',
              scaleHigh: 'Excellent',
            ),
          ],
    ).toJson();

Future<List<AgentEvent>> eventsOf(Response response) async {
  final body = await response.readAsString();
  return [
    for (final line in const LineSplitter().convert(body))
      if (line.startsWith('data:'))
        AgentEvent.fromJson(jsonDecode(line.substring(5).trim()) as Map<String, dynamic>),
  ];
}

void main() {
  late FakeStore store;

  setUp(() {
    store = FakeStore([hit('Magnesium.txt', 6, 'Glycinate is well absorbed.')]);
  });

  Handler build(List<String> turns, {int maxToolIterations = 8}) => recommendHandler(
        anthropic: scripted(turns).client,
        voyage: fakeVoyage(),
        store: store,
        maxToolIterations: maxToolIterations,
      );

  test('searches, then emits a validated result', () async {
    final handler = build([
      searchTurn('toolu_1', 'sleep quality supplement'),
      sse(textTurn(jsonEncode(_resultJson))),
    ]);

    final events = await eventsOf(await handler(recommendRequest(questionnaire())));

    expect(events.whereType<ToolStartEvent>().single.query, 'sleep quality supplement');
    expect(events.whereType<ToolEndEvent>().single.sources.single.fileName, 'Magnesium.txt');

    final result = events.whereType<RecommendationsEvent>().single.result;
    expect(result.recommendations.single.supplement, 'Magnesium');
    expect(result.recommendations.single.priority, Priority.high);
    expect(result.recommendations.single.evidenceTier, EvidenceTier.tier3);
    expect(result.notCovered.single.concern, 'Ashwagandha');
    expect(result.notCovered.single.detail, 'Not covered by any document.');
    expect(events.last, isA<DoneEvent>());
  });

  test('sends the questionnaire with slider scales rendered', () async {
    // A bare "2" would be directionless; the scale has to reach the model.
    final s = scripted([sse(textTurn(jsonEncode(_resultJson)))]);
    final handler = recommendHandler(anthropic: s.client, voyage: fakeVoyage(), store: store);

    await eventsOf(await handler(recommendRequest(questionnaire())));

    final userTurn = (s.requests.single['messages'] as List).single as Map<String, dynamic>;
    expect(userTurn['content'], contains('How is your sleep?'));
    expect(userTurn['content'], contains('2 on a scale from "Very poor" to "Excellent"'));
  });

  test('requests the structured output format alongside the search tool', () async {
    final s = scripted([sse(textTurn(jsonEncode(_resultJson)))]);
    final handler = recommendHandler(anthropic: s.client, voyage: fakeVoyage(), store: store);

    await eventsOf(await handler(recommendRequest(questionnaire())));

    final outputConfig = s.requests.single['output_config'] as Map<String, dynamic>;
    expect(outputConfig['effort'], 'high');
    expect((outputConfig['format'] as Map)['type'], 'json_schema');
    // Structured output and strict tool use constrain different things and
    // must be able to travel together.
    expect((s.requests.single['tools'] as List).single['strict'], isTrue);
  });

  test('the schema enums match the Dart enums exactly', () {
    // If these drift, the model returns values the parser silently downgrades.
    final schema = recommendationSchema();
    final item = ((schema['properties'] as Map)['recommendations'] as Map)['items'] as Map;
    final properties = item['properties'] as Map;

    expect((properties['priority'] as Map)['enum'], [for (final p in Priority.values) p.name]);
    expect(
      (properties['evidenceTier'] as Map)['enum'],
      [for (final t in EvidenceTier.values) t.name],
    );
  });

  test('searches the whole corpus, unfiltered', () async {
    final handler = build([
      searchTurn('toolu_1', 'q'),
      sse(textTurn(jsonEncode(_resultJson))),
    ]);

    await eventsOf(await handler(recommendRequest(questionnaire())));

    // The corpus is shared: no caller identity narrows a read.
    expect(store.fileIdFilters.single, isNull);
  });

  group('failures become terminal events, not HTTP errors', () {
    test('a refusal', () async {
      final body = sse([
        {
          'type': 'message_delta',
          'delta': {
            'stop_reason': 'refusal',
            'stop_details': {'type': 'refusal', 'category': 'cyber'},
          },
        },
      ]);

      final response = await build([body])(recommendRequest(questionnaire()));
      final events = await eventsOf(response);

      expect(response.statusCode, 200);
      expect((events.single as ErrorEvent).code, 'refusal');
    });

    test('a truncated result is reported as truncation, not bad JSON', () async {
      final body = sse(textTurn('{"summary": "cut off mid-', stopReason: 'max_tokens'));

      final events = await eventsOf(await build([body])(recommendRequest(questionnaire())));

      expect((events.last as ErrorEvent).code, 'result_truncated');
    });

    test('unparseable output', () async {
      final events = await eventsOf(
        await build([sse(textTurn('not json at all'))])(recommendRequest(questionnaire())),
      );

      expect((events.last as ErrorEvent).code, 'malformed_result');
    });

    test('a loop that never converges', () async {
      final handler = build([searchTurn('toolu_1', 'again')], maxToolIterations: 3);

      final events = await eventsOf(await handler(recommendRequest(questionnaire())));

      expect(events.whereType<ToolStartEvent>(), hasLength(3));
      expect((events.last as ErrorEvent).code, 'tool_loop_limit');
    });
  });

  group('validation rejects before streaming starts', () {
    Future<void> expectRejected(Object body, String code) async {
      await expectLater(
        build([sse(textTurn('unused'))])(recommendRequest(body)),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', code)),
      );
    }

    test('malformed JSON', () => expectRejected('not json', 'invalid_json'));

    test('no answers', () => expectRejected({'answers': <Object>[]}, 'no_answers'));

    test('every answer blank', () {
      return expectRejected({
        'answers': [
          {'question': 'Sleep?', 'answer': '  '},
        ],
      }, 'no_answers');
    });

    test('an answer with no question text', () {
      // Without the question, an answer like "Poorly" is uninterpretable.
      return expectRejected({
        'answers': [
          {'question': '', 'answer': 'Poorly'},
        ],
      }, 'missing_question_text');
    });

    test('an oversized questionnaire', () {
      return expectRejected({
        'answers': [
          {'question': 'q', 'answer': 'x' * (maxQuestionnaireChars + 1)},
        ],
      }, 'questionnaire_too_long');
    });
  });
}
