import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

/// Builds a Voyage-shaped success body for [count] inputs.
String embeddingsBody(int count, {int dimension = 4, bool reverseOrder = false}) {
  final data = [
    for (var i = 0; i < count; i++)
      {
        'object': 'embedding',
        'index': i,
        'embedding': List<double>.filled(dimension, i.toDouble()),
      },
  ];
  return jsonEncode({
    'object': 'list',
    'data': reverseOrder ? data.reversed.toList() : data,
    'model': 'voyage-4',
    'usage': {'total_tokens': count * 10},
  });
}

void main() {
  group('input_type', () {
    test('embedDocuments always sends "document"', () async {
      String? sentType;
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((request) async {
          sentType = (jsonDecode(request.body) as Map)['input_type'] as String;
          return http.Response(embeddingsBody(2), 200);
        }),
      );

      await client.embedDocuments(['a', 'b']);

      expect(sentType, 'document');
    });

    test('embedQuery always sends "query"', () async {
      // Mismatching these degrades retrieval quality silently, so it is worth
      // a test that would fail loudly if the two ever got swapped.
      String? sentType;
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((request) async {
          sentType = (jsonDecode(request.body) as Map)['input_type'] as String;
          return http.Response(embeddingsBody(1), 200);
        }),
      );

      await client.embedQuery('what dose?');

      expect(sentType, 'query');
    });
  });

  test('sends the configured model, dimension and credentials', () async {
    late Map<String, dynamic> body;
    late String auth;
    final client = VoyageClient(
      apiKey: 'pa-secret',
      model: 'voyage-4-lite',
      outputDimension: 512,
      httpClient: MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        auth = request.headers['authorization']!;
        return http.Response(embeddingsBody(1, dimension: 512), 200);
      }),
    );

    await client.embedQuery('hello');

    expect(body['model'], 'voyage-4-lite');
    expect(body['output_dimension'], 512);
    expect(body['truncation'], isTrue);
    expect(auth, 'Bearer pa-secret');
  });

  test('splits large inputs into batches and preserves overall order', () async {
    final batchSizes = <int>[];
    final client = VoyageClient(
      apiKey: 'pa-test',
      maxInputsPerRequest: 3,
      httpClient: MockClient((request) async {
        final inputs = (jsonDecode(request.body) as Map)['input'] as List;
        batchSizes.add(inputs.length);
        // Echo the input index so we can check reassembly order.
        return http.Response(
          jsonEncode({
            'data': [
              for (var i = 0; i < inputs.length; i++)
                {
                  'index': i,
                  'embedding': [double.parse((inputs[i] as String).substring(1))],
                },
            ],
          }),
          200,
        );
      }),
    );

    final result = await client.embedDocuments([for (var i = 0; i < 7; i++) 't$i']);

    expect(batchSizes, [3, 3, 1]);
    expect([for (final e in result) e.single], [0, 1, 2, 3, 4, 5, 6]);
  });

  test('batches by character budget as well as item count', () async {
    final batchSizes = <int>[];
    final client = VoyageClient(
      apiKey: 'pa-test',
      maxInputsPerRequest: 1000,
      maxCharsPerRequest: 250,
      httpClient: MockClient((request) async {
        final inputs = (jsonDecode(request.body) as Map)['input'] as List;
        batchSizes.add(inputs.length);
        return http.Response(embeddingsBody(inputs.length), 200);
      }),
    );

    await client.embedDocuments(List.filled(5, 'x' * 100));

    expect(batchSizes, [2, 2, 1]);
  });

  test('reorders by the index field rather than trusting arrival order', () async {
    // A misaligned embedding is silently wrong forever, so order is asserted
    // rather than assumed.
    final client = VoyageClient(
      apiKey: 'pa-test',
      httpClient: MockClient(
        (_) async => http.Response(embeddingsBody(3, reverseOrder: true), 200),
      ),
    );

    final result = await client.embedDocuments(['a', 'b', 'c']);

    expect([for (final e in result) e.first], [0, 1, 2]);
  });

  group('errors', () {
    test('retries a 429 and then succeeds', () async {
      var calls = 0;
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((_) async {
          calls++;
          if (calls == 1) {
            return http.Response('{"detail":"slow down"}', 429, headers: {'retry-after': '0'});
          }
          return http.Response(embeddingsBody(1), 200);
        }),
      );

      final result = await client.embedQuery('hello');

      expect(calls, 2);
      expect(result, hasLength(4));
    });

    test('surfaces an exhausted rate limit as 503', () async {
      final client = VoyageClient(
        apiKey: 'pa-test',
        maxAttempts: 2,
        httpClient: MockClient(
          (_) async => http.Response('{"detail":"quota"}', 429, headers: {'retry-after': '0'}),
        ),
      );

      await expectLater(
        client.embedQuery('hello'),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'embedding_rate_limited')
            .having((e) => e.status, 'status', 503)),
      );
    });

    test('does not retry a 400 and reports it as 502', () async {
      var calls = 0;
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((_) async {
          calls++;
          return http.Response('{"detail":"bad model"}', 400);
        }),
      );

      await expectLater(
        client.embedQuery('hello'),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'embedding_failed')
            .having((e) => e.message, 'message', contains('bad model'))),
      );
      expect(calls, 1);
    });

    test('rejects a response with the wrong number of embeddings', () async {
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((_) async => http.Response(embeddingsBody(2), 200)),
      );

      await expectLater(
        client.embedDocuments(['a', 'b', 'c']),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'embedding_count_mismatch')),
      );
    });

    test('embedding nothing makes no request at all', () async {
      var calls = 0;
      final client = VoyageClient(
        apiKey: 'pa-test',
        httpClient: MockClient((_) async {
          calls++;
          return http.Response(embeddingsBody(0), 200);
        }),
      );

      expect(await client.embedDocuments([]), isEmpty);
      expect(calls, 0);
    });
  });
}
