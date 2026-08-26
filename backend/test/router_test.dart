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
  );

  Future<Response> get(String path, {Map<String, String>? headers}) async =>
      handler(Request('GET', Uri.parse('http://localhost$path'), headers: headers));

  test('/health reports degraded when Chroma is unreachable', () async {
    final response = await get('/health');
    final body = jsonDecode(await response.readAsString()) as Map<String, dynamic>;

    expect(response.statusCode, 503);
    expect(body['status'], 'degraded');
    expect((body['chroma'] as Map)['status'], 'unreachable');
    expect(body['firebaseProjectId'], 'my-project');
  });

  test('/health never leaks a credential', () async {
    final response = await get('/health');
    final body = await response.readAsString();

    expect(body, isNot(contains('sk-ant-123')));
    expect(body, isNot(contains('pa-123')));
  });

  test('protected routes require a token', () async {
    final response = await get('/files');
    final body = jsonDecode(await response.readAsString()) as Map<String, dynamic>;

    expect(response.statusCode, 401);
    expect(body['code'], 'missing_token');
  });

  test('preflight to a protected route succeeds without a token', () async {
    final response = await handler(
      Request(
        'OPTIONS',
        Uri.parse('http://localhost/chat'),
        headers: {'origin': 'http://localhost:3000'},
      ),
    );

    expect(response.statusCode, 204);
    expect(response.headers['access-control-allow-origin'], 'http://localhost:3000');
  });
}
