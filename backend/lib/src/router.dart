import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import 'auth/firebase_token_verifier.dart';
import 'chat/anthropic_client.dart';
import 'config.dart';
import 'embeddings/voyage_client.dart';
import 'middleware/auth.dart';
import 'middleware/cors.dart';
import 'middleware/error_handler.dart';
import 'responses.dart';
import 'routes/chat.dart';
import 'routes/files.dart';
import 'routes/ingest.dart';
import 'storage/vector_store.dart';

/// Builds the full request pipeline.
///
/// Middleware order matters: CORS must run before auth so preflight `OPTIONS`
/// (which carries no Authorization header) is answered rather than rejected,
/// and the error handler must wrap everything that can throw.
Handler createHandler({
  required AppConfig config,
  required FirebaseTokenVerifier verifier,
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
}) {
  final routes = Cascade()
      .add(_publicRoutes(config, store).call)
      .add(_protectedRoutes(
        config: config,
        verifier: verifier,
        anthropic: anthropic,
        voyage: voyage,
        store: store,
      ))
      .handler;

  return const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(errorHandler())
      .addMiddleware(corsMiddleware(allowedOrigins: config.allowedOrigins))
      .addHandler(routes);
}

Router _publicRoutes(AppConfig config, VectorStore store) {
  return Router()
    ..get('/health', (Request request) async {
      // Report Chroma rather than assume it: a backend that is up while its
      // vector store is not looks healthy right until the first ingest.
      String chromaStatus;
      try {
        await store.ping();
        chromaStatus = 'ok';
      } catch (e) {
        chromaStatus = 'unreachable';
      }

      return jsonResponse(chromaStatus == 'ok' ? 200 : 503, {
        'status': chromaStatus == 'ok' ? 'ok' : 'degraded',
        'service': 'rag_backend',
        'version': '0.1.0',
        'firebaseProjectId': config.firebaseProjectId,
        'chroma': {
          'url': config.chromaUrl.toString(),
          'collection': config.chromaCollection,
          'status': chromaStatus,
        },
        'embeddings': {
          'model': config.voyageModel,
          'dimension': config.embeddingDimension,
        },
        'chat': {'model': config.anthropicModel},
        'routes': {
          'POST /ingest': 'ready',
          'POST /chat': 'ready',
          'GET /files': 'ready',
          'DELETE /files/<fileId>': 'ready',
        },
      });
    });
}

Handler _protectedRoutes({
  required AppConfig config,
  required FirebaseTokenVerifier verifier,
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
}) {
  final router = Router(notFoundHandler: _notFound)
    ..post(
      '/ingest',
      ingestHandler(
        voyage: voyage,
        store: store,
        maxUploadBytes: config.maxUploadBytes,
      ),
    )
    ..post('/chat', chatHandler(anthropic: anthropic, voyage: voyage, store: store))
    ..get('/files', listFilesHandler(store: store))
    ..delete('/files/<fileId>', deleteFileHandler(store: store));

  return const Pipeline().addMiddleware(requireAuth(verifier)).addHandler(router.call);
}

Response _notFound(Request request) => errorResponse(
      404,
      'not_found',
      'No route matches ${request.method} /${request.url.path}',
    );
