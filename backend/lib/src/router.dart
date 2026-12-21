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
import 'routes/files.dart';
import 'routes/ingest.dart';
import 'routes/me.dart';
import 'routes/news.dart';
import 'routes/questionnaires.dart';
import 'routes/recommend.dart';
import 'storage/account_type_store.dart';
import 'storage/news_store.dart';
import 'storage/questionnaire_store.dart';
import 'storage/vector_store.dart';

/// Builds the full request pipeline.
///
/// Middleware order matters: CORS must run before auth so preflight `OPTIONS`
/// (which carries no Authorization header) is answered rather than rejected,
/// and the error handler must wrap everything that can throw.
///
/// Routes fall into three tiers — public, signed-in, and admin — and the
/// corpus-writing routes are the ones that must land in the last of them.
Handler createHandler({
  required AppConfig config,
  required FirebaseTokenVerifier verifier,
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  required QuestionnaireStore questionnaires,
  required NewsStore news,
  required AccountTypeStore accountTypes,
}) {
  final routes = Cascade()
      .add(_publicRoutes(config, store).call)
      .add(_signedInRoutes(
        accountTypes: accountTypes,
        anthropic: anthropic,
        voyage: voyage,
        store: store,
      ))
      .add(_adminRoutes(
        config: config,
        voyage: voyage,
        store: store,
        questionnaires: questionnaires,
        news: news,
        accountTypes: accountTypes,
      ))
      .handler;

  return const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(errorHandler())
      .addMiddleware(corsMiddleware(allowedOrigins: config.allowedOrigins))
      .addMiddleware(requireAuthExceptPublic(verifier))
      .addHandler(routes);
}

/// Applies [requireAuth] to everything except the public routes.
///
/// A single auth pass in front of the cascade, rather than one per tier, so a
/// route added to the wrong tier still cannot end up unauthenticated.
Middleware requireAuthExceptPublic(FirebaseTokenVerifier verifier) {
  final authenticate = requireAuth(verifier);
  return (Handler inner) {
    final authenticated = authenticate(inner);
    return (Request request) {
      final path = '/${request.url.path}';
      if (_publicPaths.contains(path) || request.method == 'OPTIONS') {
        return inner(request);
      }
      return authenticated(request);
    };
  };
}

const _publicPaths = {'/health'};

Router _publicRoutes(AppConfig config, VectorStore store) {
  return Router()
    ..get('/health', (Request request) async {
      // Report Chroma rather than assume it: a backend that is up while its
      // vector store is not looks healthy right until the first request.
      String chromaStatus;
      try {
        await store.ping();
        chromaStatus = 'ok';
      } catch (_) {
        chromaStatus = 'unreachable';
      }

      return jsonResponse(chromaStatus == 'ok' ? 200 : 503, {
        'status': chromaStatus == 'ok' ? 'ok' : 'degraded',
        'service': 'rag_backend',
        'version': '0.2.0',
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
          'GET /me': 'signed-in',
          'POST /recommend': 'subscriber',
          'POST /ingest': 'admin',
          'GET /files': 'admin',
          'DELETE /files/<fileId>': 'admin',
          'GET /questionnaires': 'admin',
          'POST /questionnaires': 'admin',
          'GET /questionnaires/<id>': 'admin',
          'PUT /questionnaires/<id>': 'admin',
          'DELETE /questionnaires/<id>': 'admin',
          'GET /news': 'admin',
          'POST /news': 'admin',
          'GET /news/<id>': 'admin',
          'PUT /news/<id>': 'admin',
          'DELETE /news/<id>': 'admin',
        },
      });
    });
}

/// Routes any signed-in user may reach. `/recommend` also needs a
/// subscription.
Handler _signedInRoutes({
  required AccountTypeStore accountTypes,
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
}) {
  final recommend = const Pipeline()
      .addMiddleware(requireSubscriber(accountTypes))
      .addHandler(recommendHandler(anthropic: anthropic, voyage: voyage, store: store));
  return (Router()
        ..get('/me', meHandler(accountTypes: accountTypes))
        ..post('/recommend', recommend))
      .call;
}

/// Routes that write to the shared corpus, the questionnaires or the news.
///
/// Everything here changes what every user sees or is recommended, which is
/// why the whole tier sits behind [requireAdmin] rather than each handler
/// checking for itself.
Handler _adminRoutes({
  required AppConfig config,
  required VoyageClient voyage,
  required VectorStore store,
  required QuestionnaireStore questionnaires,
  required NewsStore news,
  required AccountTypeStore accountTypes,
}) {
  final router = Router(notFoundHandler: _notFound)
    ..post(
      '/ingest',
      ingestHandler(voyage: voyage, store: store, maxUploadBytes: config.maxUploadBytes),
    )
    ..get('/files', listFilesHandler(store: store))
    ..delete('/files/<fileId>', deleteFileHandler(store: store))
    ..get('/questionnaires', listQuestionnairesHandler(store: questionnaires))
    ..post('/questionnaires', createQuestionnaireHandler(store: questionnaires))
    ..get('/questionnaires/<id>', getQuestionnaireHandler(store: questionnaires))
    ..put('/questionnaires/<id>', updateQuestionnaireHandler(store: questionnaires))
    ..delete('/questionnaires/<id>', deleteQuestionnaireHandler(store: questionnaires))
    // Readers load published articles straight from Firestore; these are
    // the admin's editing API, so drafts are visible here.
    ..get('/news', listNewsHandler(store: news))
    ..post('/news', createNewsHandler(store: news))
    ..get('/news/<id>', getNewsHandler(store: news))
    ..put('/news/<id>', updateNewsHandler(store: news))
    ..delete('/news/<id>', deleteNewsHandler(store: news));

  return const Pipeline().addMiddleware(requireAdmin(accountTypes)).addHandler(router.call);
}

Response _notFound(Request request) => errorResponse(
      404,
      'not_found',
      'No route matches ${request.method} /${request.url.path}',
    );
