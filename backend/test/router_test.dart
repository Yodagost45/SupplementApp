import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  final config = AppConfig.fromEnv(Env({
    'FIREBASE_PROJECT_ID': 'my-project',
    'ANTHROPIC_API_KEY': 'sk-ant-123',
    'VOYAGE_API_KEY': 'pa-123',
    'ALLOWED_ORIGINS': 'http://localhost:3000',
  }));

  final handler = createHandler(
    config: config,
    verifier: FirebaseTokenVerifier(projectId: config.firebaseProjectId),
    anthropic: AnthropicClient(apiKey: 'sk-ant-123'),
    voyage: VoyageClient(apiKey: 'pa-123'),
    // Points at a port nothing listens on: /health must report Chroma as
    // unreachable rather than hang or throw.
    store: ChromaStore(baseUrl: Uri.parse('http://127.0.0.1:9')),
    questionnaires: const UnconfiguredQuestionnaireStore(),
    news: const UnconfiguredNewsStore(),
    accountTypes: InMemoryAccountTypeStore({}),
  );

  Future<Response> send(String method, String path, {Map<String, String>? headers}) async =>
      handler(Request(method, Uri.parse('http://localhost$path'), headers: headers));

  Future<Map<String, dynamic>> bodyOf(Response response) async =>
      jsonDecode(await response.readAsString()) as Map<String, dynamic>;

  group('/health', () {
    test('is public and reports Chroma as unreachable', () async {
      final response = await send('GET', '/health');
      final body = await bodyOf(response);

      expect(response.statusCode, 503);
      expect(body['status'], 'degraded');
      expect((body['chroma'] as Map)['status'], 'unreachable');
      expect(body['firebaseProjectId'], 'my-project');
    });

    test('never leaks a credential', () async {
      final body = await (await send('GET', '/health')).readAsString();

      expect(body, isNot(contains('sk-ant-123')));
      expect(body, isNot(contains('pa-123')));
    });
  });

  group('authentication', () {
    // Every route except /health sits behind requireAuth, applied once in
    // front of the cascade so a route in the wrong tier still cannot end up
    // unauthenticated.
    for (final route in [
      ('GET', '/me'),
      ('POST', '/recommend'),
      ('POST', '/ingest'),
      ('GET', '/files'),
      ('DELETE', '/files/abc'),
      ('GET', '/questionnaires'),
      ('POST', '/questionnaires'),
      ('GET', '/questionnaires/abc'),
      ('PUT', '/questionnaires/abc'),
      ('DELETE', '/questionnaires/abc'),
      ('GET', '/news'),
      ('POST', '/news'),
      ('GET', '/news/abc'),
      ('PUT', '/news/abc'),
      ('DELETE', '/news/abc'),
    ]) {
      test('${route.$1} ${route.$2} requires a token', () async {
        final response = await send(route.$1, route.$2);

        expect(response.statusCode, 401);
        expect((await bodyOf(response))['code'], 'missing_token');
      });
    }

    test('an unknown path is also gated', () async {
      expect((await send('GET', '/nope')).statusCode, 401);
    });
  });

  group('CORS', () {
    test('preflight to a protected route succeeds without a token', () async {
      final response = await send(
        'OPTIONS',
        '/recommend',
        headers: {'origin': 'http://localhost:3000'},
      );

      expect(response.statusCode, 204);
      expect(response.headers['access-control-allow-origin'], 'http://localhost:3000');
    });

    test('preflight allows every method the routes use', () async {
      // PUT was once missing: saving an edited questionnaire failed in the
      // browser while every handler test passed, since none send a preflight.
      final response = await send(
        'OPTIONS',
        '/questionnaires/abc',
        headers: {'origin': 'http://localhost:3000'},
      );
      final allowed = response.headers['access-control-allow-methods']!
          .split(',')
          .map((m) => m.trim())
          .toSet();

      expect(allowed, containsAll(['GET', 'POST', 'PUT', 'DELETE']));
    });

    test('preflight to an admin route also succeeds without a token', () async {
      // Browsers send preflight with no Authorization header; rejecting it
      // would break the admin upload screen on web only.
      final response = await send(
        'OPTIONS',
        '/ingest',
        headers: {'origin': 'http://localhost:3000'},
      );

      expect(response.statusCode, 204);
    });
  });
}
