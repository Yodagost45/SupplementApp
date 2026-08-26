import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'anthropic_client_test.dart' show sse, textTurn;

/// A store with fixed hits, recording how it was queried.
class FakeStore implements VectorStore {
  FakeStore([this.hits = const []]);

  List<RetrievedChunk> hits;
  final List<String> searchedAs = [];
  final List<List<String>?> fileIdFilters = [];

  @override
  Future<List<RetrievedChunk>> search({
    required String userId,
    required List<double> embedding,
    int nResults = 8,
    List<String>? fileIds,
  }) async {
    searchedAs.add(userId);
    fileIdFilters.add(fileIds);
    return hits;
  }

  @override
  Future<void> replaceFile({
    required String userId,
    required String fileId,
    required String fileName,
    required int fileBytes,
    required List<Chunk> chunks,
    required List<List<double>> embeddings,
    required DateTime ingestedAt,
  }) async {}

  @override
  Future<void> deleteFile({required String userId, required String fileId}) async {}


  @override
  Future<List<FileSummary>> listFiles(String userId) async => const [];

  @override
  Future<FileSummary?> findFile({required String userId, required String fileId}) async => null;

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

/// An Anthropic client that replays [turns] in order, one per request, and
/// records the request bodies it was sent.
({AnthropicClient client, List<Map<String, dynamic>> requests}) scriptedAnthropic(
  List<String> turns,
) {
  final requests = <Map<String, dynamic>>[];
  var call = 0;
  final client = AnthropicClient(
    apiKey: 'sk-ant-test',
    httpClient: MockClient.streaming((request, bodyStream) async {
      requests.add(jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>);
      final body = turns[call.clamp(0, turns.length - 1)];
      call++;
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        request: request,
      );
    }),
  );
  return (client: client, requests: requests);
}

/// One turn that asks for a search.
String searchTurn(String toolUseId, String query) => sse([
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'tool_use', 'id': toolUseId, 'name': 'search_documents'},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'input_json_delta', 'partial_json': jsonEncode({'query': query})},
      },
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use'},
      },
    ]);

Request chatRequest(Object body, {String uid = 'user-1'}) => Request(
      'POST',
      Uri.parse('http://localhost/chat'),
      headers: {'content-type': 'application/json'},
      body: body is String ? body : jsonEncode(body),
      context: {'uid': uid},
    );

Object askJson(String question, {List<String>? fileIds}) => ChatRequest(
      messages: [ChatTurn(role: ChatRole.user, content: question)],
      fileIds: fileIds,
    ).toJson();

/// Reads the whole SSE body and decodes it back into [ChatEvent]s.
Future<List<ChatEvent>> eventsOf(Response response) async {
  final body = await response.readAsString();
  return [
    for (final line in const LineSplitter().convert(body))
      if (line.startsWith('data:'))
        ChatEvent.fromJson(jsonDecode(line.substring(5).trim()) as Map<String, dynamic>),
  ];
}

void main() {
  late FakeStore store;

  Handler build(List<String> turns, {int maxToolIterations = 6}) => chatHandler(
        anthropic: scriptedAnthropic(turns).client,
        voyage: fakeVoyage(),
        store: store,
        maxToolIterations: maxToolIterations,
      );

  setUp(() {
    store = FakeStore([hit('Magnesium.txt', 6, 'Glycinate is well absorbed.')]);
  });

  test('answers without searching when no tool is requested', () async {
    final response = await build([sse(textTurn('Hello there.'))])(chatRequest(askJson('hi')));
    final events = await eventsOf(response);

    expect(response.statusCode, 200);
    expect(response.headers['content-type'], contains('text/event-stream'));
    expect(events.whereType<TokenEvent>().map((e) => e.text).join(), 'Hello there.');
    expect(events.last, isA<DoneEvent>());
    expect(store.searchedAs, isEmpty);
  });

  test('runs the search loop and reports sources', () async {
    final handler = build([
      searchTurn('toolu_1', 'magnesium sleep'),
      sse(textTurn('Glycinate (Magnesium.txt).')),
    ]);

    final events = await eventsOf(await handler(chatRequest(askJson('magnesium for sleep?'))));

    final start = events.whereType<ToolStartEvent>().single;
    expect(start.query, 'magnesium sleep');
    expect(start.toolUseId, 'toolu_1');

    final end = events.whereType<ToolEndEvent>().single;
    expect(end.sources.single.fileName, 'Magnesium.txt');
    expect(end.sources.single.chunkIndex, 6);

    expect(events.whereType<TokenEvent>().map((e) => e.text).join(),
        'Glycinate (Magnesium.txt).');
    expect(events.last, isA<DoneEvent>());
  });

  test('searches as the authenticated user, never as anyone else', () async {
    final handler = build([searchTurn('toolu_1', 'q'), sse(textTurn('done'))]);

    await eventsOf(await handler(chatRequest(askJson('q'), uid: 'user-42')));

    expect(store.searchedAs, ['user-42']);
  });

  test('passes a fileIds filter through to the store', () async {
    final handler = build([searchTurn('toolu_1', 'q'), sse(textTurn('done'))]);

    await eventsOf(
      await handler(chatRequest(askJson('q', fileIds: ['file-a']))),
    );

    expect(store.fileIdFilters.single, ['file-a']);
  });

  test('echoes the assistant turn back and appends one tool_result message', () async {
    final scripted = scriptedAnthropic([
      searchTurn('toolu_1', 'creatine'),
      sse(textTurn('3-5 g.')),
    ]);
    final handler = chatHandler(
      anthropic: scripted.client,
      voyage: fakeVoyage(),
      store: store,
    );

    await eventsOf(await handler(chatRequest(askJson('creatine dose?'))));

    expect(scripted.requests, hasLength(2));
    final second = (scripted.requests[1]['messages'] as List).cast<Map<String, dynamic>>();

    expect(second, hasLength(3));
    expect(second[0]['role'], 'user');
    // The assistant turn must go back intact, tool_use block and all.
    expect(second[1]['role'], 'assistant');
    expect((second[1]['content'] as List).single['type'], 'tool_use');
    expect(second[2]['role'], 'user');
    final results = (second[2]['content'] as List).cast<Map<String, dynamic>>();
    expect(results.single['type'], 'tool_result');
    expect(results.single['tool_use_id'], 'toolu_1');
    expect(results.single['content'], contains('Glycinate is well absorbed.'));
  });

  test('returns parallel tool results in a single user message', () async {
    // Splitting these across messages trains the model out of parallel calls.
    final parallel = sse([
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'tool_use', 'id': 'toolu_a', 'name': 'search_documents'},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"query":"a"}'},
      },
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'tool_use', 'id': 'toolu_b', 'name': 'search_documents'},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"query":"b"}'},
      },
      {'type': 'content_block_stop', 'index': 0},
      {'type': 'content_block_stop', 'index': 1},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use'},
      },
    ]);

    final scripted = scriptedAnthropic([parallel, sse(textTurn('ok'))]);
    final handler = chatHandler(
      anthropic: scripted.client,
      voyage: fakeVoyage(),
      store: store,
    );

    final events = await eventsOf(await handler(chatRequest(askJson('two things'))));

    expect(events.whereType<ToolStartEvent>(), hasLength(2));
    final second = (scripted.requests[1]['messages'] as List).cast<Map<String, dynamic>>();
    final toolResults = (second.last['content'] as List).cast<Map<String, dynamic>>();
    expect(toolResults, hasLength(2));
    expect([for (final r in toolResults) r['tool_use_id']], ['toolu_a', 'toolu_b']);
  });

  test('tells the model when a search found nothing', () async {
    store.hits = [];
    final scripted = scriptedAnthropic([
      searchTurn('toolu_1', 'unicorn horn'),
      sse(textTurn('Your documents do not cover that.')),
    ]);
    final handler = chatHandler(
      anthropic: scripted.client,
      voyage: fakeVoyage(),
      store: store,
    );

    final events = await eventsOf(await handler(chatRequest(askJson('unicorn horn?'))));

    final results = ((scripted.requests[1]['messages'] as List).last
        as Map<String, dynamic>)['content'] as List;
    expect(results.single['content'], contains('No matching excerpts'));
    expect(events.whereType<ToolEndEvent>().single.sources, isEmpty);
  });

  test('emits thinking separately from the answer', () async {
    final body = sse([
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'thinking', 'thinking': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'Considering.'},
      },
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'text_delta', 'text': 'Answer.'},
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
      },
    ]);

    final events = await eventsOf(await build([body])(chatRequest(askJson('hi'))));

    expect(events.whereType<ThinkingEvent>().map((e) => e.text).join(), 'Considering.');
    expect(events.whereType<TokenEvent>().map((e) => e.text).join(), 'Answer.');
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

      final response = await build([body])(chatRequest(askJson('...')));
      final events = await eventsOf(response);

      // The 200 is already sent by the time this is known.
      expect(response.statusCode, 200);
      final error = events.whereType<ErrorEvent>().single;
      expect(error.code, 'refusal');
      expect(error.message, contains('cyber'));
    });

    test('an upstream error mid-conversation', () async {
      final handler = chatHandler(
        anthropic: AnthropicClient(
          apiKey: 'sk-ant-test',
          maxAttempts: 1,
          httpClient: MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              Stream.value(utf8.encode('{"error":{"type":"overloaded_error","message":"busy"}}')),
              529,
              request: request,
            ),
          ),
        ),
        voyage: fakeVoyage(),
        store: store,
      );

      final response = await handler(chatRequest(askJson('hi')));
      final events = await eventsOf(response);

      expect(response.statusCode, 200);
      expect(events.single, isA<ErrorEvent>());
      expect((events.single as ErrorEvent).code, 'llm_failed');
    });

    test('a tool loop that never converges', () async {
      final handler = build([searchTurn('toolu_1', 'again')], maxToolIterations: 3);

      final events = await eventsOf(await handler(chatRequest(askJson('loop'))));

      expect(events.whereType<ToolStartEvent>(), hasLength(3));
      expect((events.last as ErrorEvent).code, 'tool_loop_limit');
    });
  });

  group('request validation rejects before streaming starts', () {
    Future<void> expectRejected(Object body, String code) async {
      await expectLater(
        build([sse(textTurn('unused'))])(chatRequest(body)),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', code)),
      );
    }

    test('malformed JSON', () => expectRejected('not json', 'invalid_json'));

    test('no messages', () => expectRejected({'messages': <Object>[]}, 'empty_conversation'));

    test('last turn is the assistant', () {
      return expectRejected({
        'messages': [
          {'role': 'user', 'content': 'hi'},
          {'role': 'assistant', 'content': 'hello'},
        ],
      }, 'expected_user_turn');
    });

    test('an empty message', () {
      return expectRejected({
        'messages': [
          {'role': 'user', 'content': '   '},
        ],
      }, 'empty_message');
    });

    test('an oversized conversation', () {
      return expectRejected({
        'messages': [
          {'role': 'user', 'content': 'x' * (maxConversationChars + 1)},
        ],
      }, 'conversation_too_long');
    });
  });
}
