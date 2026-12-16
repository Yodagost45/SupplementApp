import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

/// Renders SSE frames the way the API does.
String sse(List<Map<String, dynamic>> events) => events
    .map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n')
    .join();

/// A MockClient that answers a streamed request with [body].
MockClient streaming(String body, {int status = 200, Map<String, String>? headers}) {
  return MockClient.streaming((request, bodyStream) async {
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: headers ?? const {},
      request: request,
    );
  });
}

/// The event sequence for a plain text answer.
List<Map<String, dynamic>> textTurn(String text, {String stopReason = 'end_turn'}) => [
      {
        'type': 'message_start',
        'message': {
          'model': 'claude-opus-5',
          'usage': {'input_tokens': 120},
        },
      },
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      },
      for (final piece in _pieces(text))
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'text_delta', 'text': piece},
        },
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': 42},
      },
      {'type': 'message_stop'},
    ];

Iterable<String> _pieces(String text) sync* {
  for (var i = 0; i < text.length; i += 5) {
    yield text.substring(i, (i + 5).clamp(0, text.length));
  }
}

void main() {
  AnthropicClient clientFor(String body, {int status = 200}) => AnthropicClient(
        apiKey: 'sk-ant-test',
        httpClient: streaming(body, status: status),
        maxAttempts: 1,
      );

  Future<StreamedMessage> run(AnthropicClient client, {void Function(String)? onText}) =>
      client.streamTurn(
        system: buildSystem(),
        messages: [
          {'role': 'user', 'content': 'hello'},
        ],
        tools: const [searchToolDefinition],
        onText: onText,
      );

  group('streaming', () {
    test('reassembles text deltas and reports usage', () async {
      final chunks = <String>[];
      final message = await run(
        clientFor(sse(textTurn('Magnesium glycinate absorbs well.'))),
        onText: chunks.add,
      );

      expect(chunks.join(), 'Magnesium glycinate absorbs well.');
      expect(chunks.length, greaterThan(1), reason: 'should arrive incrementally');
      expect(message.content.single['text'], 'Magnesium glycinate absorbs well.');
      expect(message.stopReason, 'end_turn');
      expect(message.inputTokens, 120);
      expect(message.outputTokens, 42);
      expect(message.model, 'claude-opus-5');
    });

    test('preserves a thinking block and its signature for the round trip', () async {
      // The signature must survive verbatim or replaying the turn is rejected.
      final body = sse([
        {
          'type': 'message_start',
          'message': {'model': 'claude-opus-5'},
        },
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'thinking', 'thinking': ''},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'thinking_delta', 'thinking': 'Let me search.'},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'signature_delta', 'signature': 'sig-abc123'},
        },
        {'type': 'content_block_stop', 'index': 0},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
        },
      ]);

      final thinking = <String>[];
      final message = await AnthropicClient(
        apiKey: 'sk-ant-test',
        httpClient: streaming(body),
      ).streamTurn(
        system: buildSystem(),
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        tools: const [searchToolDefinition],
        onThinking: thinking.add,
      );

      expect(thinking.join(), 'Let me search.');
      expect(message.content.single, {
        'type': 'thinking',
        'thinking': 'Let me search.',
        'signature': 'sig-abc123',
      });
    });

    test('assembles a tool_use block from partial JSON', () async {
      final body = sse([
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'tool_use', 'id': 'toolu_1', 'name': 'search_documents'},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'input_json_delta', 'partial_json': '{"query": "creat'},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'input_json_delta', 'partial_json': 'ine dose"}'},
        },
        {'type': 'content_block_stop', 'index': 0},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'tool_use'},
        },
      ]);

      final message = await run(clientFor(body));

      expect(message.stopReason, 'tool_use');
      expect(message.toolCalls, hasLength(1));
      expect(message.toolCalls.single.id, 'toolu_1');
      expect(message.toolCalls.single.input['query'], 'creatine dose');
    });

    test('keeps parallel tool calls in index order', () async {
      final body = sse([
        {
          'type': 'content_block_start',
          'index': 0,
          'content_block': {'type': 'tool_use', 'id': 'toolu_a', 'name': 'search_documents'},
        },
        {
          'type': 'content_block_start',
          'index': 1,
          'content_block': {'type': 'tool_use', 'id': 'toolu_b', 'name': 'search_documents'},
        },
        // Deltas interleave across blocks, which is why index matters.
        {
          'type': 'content_block_delta',
          'index': 1,
          'delta': {'type': 'input_json_delta', 'partial_json': '{"query":"zinc"}'},
        },
        {
          'type': 'content_block_delta',
          'index': 0,
          'delta': {'type': 'input_json_delta', 'partial_json': '{"query":"iron"}'},
        },
        {'type': 'content_block_stop', 'index': 0},
        {'type': 'content_block_stop', 'index': 1},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'tool_use'},
        },
      ]);

      final message = await run(clientFor(body));

      expect([for (final c in message.toolCalls) c.id], ['toolu_a', 'toolu_b']);
      expect(message.toolCalls[0].input['query'], 'iron');
      expect(message.toolCalls[1].input['query'], 'zinc');
    });

    test('surfaces a refusal as a stop reason, not an exception', () async {
      final body = sse([
        ...textTurn('', stopReason: 'refusal'),
      ]);
      final message = await run(clientFor(body));

      expect(message.stopReason, 'refusal');
    });

    test('carries stop_details through on a refusal', () async {
      final body = sse([
        {
          'type': 'message_delta',
          'delta': {
            'stop_reason': 'refusal',
            'stop_details': {'type': 'refusal', 'category': 'cyber'},
          },
        },
      ]);
      final message = await run(clientFor(body));

      expect(message.stopDetails?['category'], 'cyber');
    });

    test('throws on a mid-stream error event', () async {
      final body = sse([
        {
          'type': 'error',
          'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
        },
      ]);

      await expectLater(
        run(clientFor(body)),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'llm_stream_error')),
      );
    });

    test('ignores keepalive comments and unknown event types', () async {
      final body = ': ping\n\n'
          'event: ping\ndata: {"type":"ping"}\n\n'
          '${sse(textTurn("ok"))}';

      final message = await run(clientFor(body));

      expect(message.content.single['text'], 'ok');
    });
  });

  group('request shape', () {
    test('sends the parameters this model family requires', () async {
      late Map<String, dynamic> sent;
      late Map<String, String> headers;

      final client = AnthropicClient(
        apiKey: 'sk-ant-secret',
        httpClient: MockClient.streaming((request, bodyStream) async {
          sent = jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>;
          headers = request.headers;
          return http.StreamedResponse(
            Stream.value(utf8.encode(sse(textTurn('ok')))),
            200,
            request: request,
          );
        }),
      );

      await run(client);

      expect(sent['model'], 'claude-opus-5');
      expect(sent['stream'], isTrue);
      expect(sent['max_tokens'], 64000);
      // budget_tokens is rejected outright on this model; adaptive is the only
      // valid on-mode, and display must be explicit to get summaries.
      expect(sent['thinking'], {'type': 'adaptive', 'display': 'summarized'});
      expect(sent.containsKey('temperature'), isFalse);
      expect(sent['output_config'], {'effort': 'high'});
      expect(sent['fallbacks'], 'default');
      expect(headers['anthropic-beta'], AnthropicClient.fallbackBeta);
      expect(headers['anthropic-version'], '2023-06-01');
      expect(headers['x-api-key'], 'sk-ant-secret');

      final tool = (sent['tools'] as List).single as Map<String, dynamic>;
      expect(tool['strict'], isTrue);
      expect((tool['input_schema'] as Map)['additionalProperties'], isFalse);
    });

    test('omits fallbacks and its beta header when disabled', () async {
      late Map<String, dynamic> sent;
      late Map<String, String> headers;

      final client = AnthropicClient(
        apiKey: 'sk-ant-test',
        enableFallbacks: false,
        httpClient: MockClient.streaming((request, bodyStream) async {
          sent = jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>;
          headers = request.headers;
          return http.StreamedResponse(
            Stream.value(utf8.encode(sse(textTurn('ok')))),
            200,
            request: request,
          );
        }),
      );

      await run(client);

      expect(sent.containsKey('fallbacks'), isFalse);
      expect(headers.containsKey('anthropic-beta'), isFalse);
    });
  });

  group('errors', () {
    test('maps a 429 to 503 with a rate-limit code', () async {
      await expectLater(
        run(clientFor('{"error":{"type":"rate_limit_error","message":"slow"}}', status: 429)),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'llm_rate_limited')
            .having((e) => e.status, 'status', 503)),
      );
    });

    test('reports a 400 with the API message', () async {
      await expectLater(
        run(clientFor('{"error":{"type":"invalid_request_error","message":"bad param"}}',
            status: 400)),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'llm_failed')
            .having((e) => e.message, 'message', contains('bad param'))),
      );
    });
  });
}
