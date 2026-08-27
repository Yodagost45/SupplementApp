import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

Future<Map<String, dynamic>> bodyOf(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

void main() {
  group('corsMiddleware', () {
    final handler = corsMiddleware(allowedOrigins: ['http://allowed.test'])
        .call((_) => Response.ok('{}', headers: {'content-type': 'application/json'}));

    test('answers preflight without invoking the inner handler', () async {
      final response = await handler(
        Request(
          'OPTIONS',
          Uri.parse('http://localhost/chat'),
          headers: {'origin': 'http://allowed.test'},
        ),
      );

      expect(response.statusCode, 204);
      expect(response.headers['access-control-allow-origin'], 'http://allowed.test');
      expect(response.headers['access-control-allow-headers'], contains('authorization'));
    });

    test('stamps allow headers on a normal response', () async {
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'origin': 'http://allowed.test'},
        ),
      );

      expect(response.statusCode, 200);
      expect(response.headers['access-control-allow-origin'], 'http://allowed.test');
      expect(response.headers['vary'], contains('Origin'));
    });

    test('withholds the allow header from an unlisted origin', () async {
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'origin': 'http://evil.test'},
        ),
      );

      expect(response.headers['access-control-allow-origin'], isNull);
    });

    test('leaves non-browser requests untouched', () async {
      final response = await handler(Request('GET', Uri.parse('http://localhost/files')));

      expect(response.headers['access-control-allow-origin'], isNull);
    });

    test('a port wildcard admits a random dev-server port', () async {
      final dev = corsMiddleware(allowedOrigins: ['http://localhost:*'])
          .call((_) => Response.ok('{}'));
      final response = await dev(
        Request(
          'GET',
          Uri.parse('http://localhost/me'),
          headers: {'origin': 'http://localhost:60916'},
        ),
      );

      expect(response.headers['access-control-allow-origin'], 'http://localhost:60916');
    });

    test('"*" echoes any origin', () async {
      final any = corsMiddleware(allowedOrigins: ['*']).call((_) => Response.ok('{}'));
      final response = await any(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'origin': 'http://anything.test'},
        ),
      );

      expect(response.headers['access-control-allow-origin'], 'http://anything.test');
    });
  });

  group('originMatches', () {
    test('exact origins match', () {
      expect(originMatches('http://localhost:3000', 'http://localhost:3000'), isTrue);
      expect(originMatches('http://localhost:3000', 'http://localhost:3001'), isFalse);
    });

    test('"*" matches anything', () {
      expect(originMatches('*', 'https://anything.example'), isTrue);
    });

    test('a port wildcard matches any port on that host', () {
      // flutter run -d chrome picks a new random port every run, so no fixed
      // list can cover local development.
      for (final port in [3000, 5000, 60916, 65535]) {
        expect(originMatches('http://localhost:*', 'http://localhost:$port'), isTrue);
      }
    });

    test('a port wildcard does not match a lookalike host', () {
      // The bug a naive prefix match would introduce: "http://localhost:*"
      // must not accept a completely different origin that merely starts the
      // same way.
      for (final origin in [
        'http://localhost.attacker.example',
        'http://localhost:3000.attacker.example',
        'http://localhost:evil',
        'http://localhost:',
        'http://localhost:0',
        'http://localhost:99999',
        'https://localhost:3000',
      ]) {
        expect(
          originMatches('http://localhost:*', origin),
          isFalse,
          reason: '"$origin" must not match',
        );
      }
    });
  });

  group('requireAuth', () {
    // The verifier never gets as far as fetching keys in these cases, so no
    // network stub is needed.
    final verifier = FirebaseTokenVerifier(projectId: 'my-project');
    final handler = requireAuth(verifier).call((request) => Response.ok(request.uid));

    test('rejects a request with no Authorization header', () async {
      final response = await handler(Request('GET', Uri.parse('http://localhost/files')));

      expect(response.statusCode, 401);
      expect((await bodyOf(response))['code'], 'missing_token');
    });

    test('rejects a non-bearer scheme', () async {
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'authorization': 'Basic dXNlcjpwYXNz'},
        ),
      );

      expect(response.statusCode, 401);
      expect((await bodyOf(response))['code'], 'malformed_authorization_header');
    });

    test('rejects a bearer credential that is not a JWT', () async {
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'authorization': 'Bearer not-a-jwt'},
        ),
      );

      expect(response.statusCode, 401);
      expect((await bodyOf(response))['code'], 'malformed_token');
    });

    test('accepts a lowercase "bearer" scheme', () async {
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/files'),
          headers: {'authorization': 'bearer not-a-jwt'},
        ),
      );

      // Still rejected, but for the token, not the scheme.
      expect((await bodyOf(response))['code'], 'malformed_token');
    });
  });

  group('errorHandler', () {
    test('renders a thrown ApiError with its own status', () async {
      final handler = errorHandler(onError: (_, _) {}).call(
        (_) => throw const ApiError(code: 'unsupported_media', message: 'PDF later.', status: 415),
      );

      final response = await handler(Request('POST', Uri.parse('http://localhost/ingest')));

      expect(response.statusCode, 415);
      expect((await bodyOf(response))['code'], 'unsupported_media');
    });

    test('hides the detail of an unexpected exception', () async {
      final handler = errorHandler(onError: (_, _) {}).call(
        (_) => throw StateError('ANTHROPIC_API_KEY=sk-ant-secret leaked into a message'),
      );

      final response = await handler(Request('GET', Uri.parse('http://localhost/files')));
      final body = await bodyOf(response);

      expect(response.statusCode, 500);
      expect(body['code'], 'internal_error');
      expect(body['message'], isNot(contains('sk-ant-secret')));
    });
  });
}

