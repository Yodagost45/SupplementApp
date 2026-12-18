import 'dart:io';

import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:rag_backend/rag_backend.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// Exit code 78 is sysexits.h EX_CONFIG — process supervisors treat it as
/// "do not restart me, my configuration is wrong".
const _exConfig = 78;

Future<void> main(List<String> args) async {
  final AppConfig config;
  try {
    config = AppConfig.fromEnv(Env.load(path: _findDotEnv()));
  } on ConfigException catch (e) {
    stderr.writeln(e);
    exitCode = _exConfig;
    return;
  }

  final verifier = FirebaseTokenVerifier(projectId: config.firebaseProjectId);
  final anthropic = AnthropicClient(
    apiKey: config.anthropicApiKey,
    model: config.anthropicModel,
  );
  final voyage = VoyageClient(
    apiKey: config.voyageApiKey,
    model: config.voyageModel,
    outputDimension: config.embeddingDimension,
  );
  final store = ChromaStore(
    baseUrl: config.chromaUrl,
    token: config.chromaToken,
    collectionName: config.chromaCollection,
  );

  // Questionnaire and news writes need a service account; everything else works
  // without one, so a missing key disables those routes rather than the
  // server. The key itself was checked by AppConfig.fromEnv.
  QuestionnaireStore questionnaires = const UnconfiguredQuestionnaireStore();
  NewsStore news = const UnconfiguredNewsStore();
  http.Client? firestoreClient;
  String firestoreStatus = 'disabled (GOOGLE_APPLICATION_CREDENTIALS not set)';
  if (config.firestoreCredentialsFile case final keyFile?) {
    final credentials =
        ServiceAccountCredentials.fromJson(File(keyFile).readAsStringSync());
    // Fetches a token now, so a revoked or disabled key fails at boot rather
    // than on an admin's first save.
    try {
      firestoreClient = await clientViaServiceAccount(
        credentials,
        const [FirestoreQuestionnaireStore.scope],
      );
    } catch (e) {
      stderr.writeln('Could not authenticate with GOOGLE_APPLICATION_CREDENTIALS: $e');
      exitCode = _exConfig;
      return;
    }
    questionnaires = FirestoreQuestionnaireStore(
      client: firestoreClient,
      projectId: config.firebaseProjectId,
    );
    news = FirestoreNewsStore(
      client: firestoreClient,
      projectId: config.firebaseProjectId,
    );
    firestoreStatus = 'Firestore as ${credentials.email}';
  }

  // Reads each caller's own users/{uid} document with their own ID token, so
  // it needs no service account.
  final accountTypes = FirestoreAccountTypeStore(projectId: config.firebaseProjectId);

  final server = await shelf_io.serve(
    createHandler(
      config: config,
      verifier: verifier,
      anthropic: anthropic,
      voyage: voyage,
      store: store,
      questionnaires: questionnaires,
      news: news,
      accountTypes: accountTypes,
    ),
    InternetAddress.anyIPv4,
    config.port,
  );
  // Compression buffers chunks, which defeats SSE streaming on /chat.
  server.autoCompress = false;

  stdout
    ..writeln('rag_backend listening on http://localhost:${server.port}')
    ..writeln('  firebase project : ${config.firebaseProjectId}')
    ..writeln('  chroma           : ${config.chromaUrl} (${config.chromaCollection})')
    ..writeln('  chat model       : ${config.anthropicModel}')
    ..writeln('  embeddings       : ${config.voyageModel} @ ${config.embeddingDimension}d')
    ..writeln('  max upload       : ${config.maxUploadBytes} bytes')
    ..writeln('  questionnaires   : $firestoreStatus')
    ..writeln('  news articles    : $firestoreStatus')
    ..writeln('  allowed origins  : ${config.allowedOrigins.join(', ')}');
  if (config.allowsAnyOrigin) {
    stdout.writeln('  WARNING: ALLOWED_ORIGINS is "*" — do not ship this to production.');
  }

  Future<void> shutdown(ProcessSignal signal) async {
    stdout.writeln('\nGot $signal, shutting down.');
    await server.close(force: false);
    verifier.close();
    anthropic.close();
    voyage.close();
    firestoreClient?.close();
    accountTypes.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  // SIGTERM cannot be watched on Windows, but is how containers stop.
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(shutdown);
  }
}

/// Works whether you run from `backend/` or from the repo root.
String _findDotEnv() {
  for (final candidate in ['.env', 'backend/.env']) {
    if (File(candidate).existsSync()) return candidate;
  }
  return '.env';
}
