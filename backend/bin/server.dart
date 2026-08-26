import 'dart:io';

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

  final server = await shelf_io.serve(
    createHandler(
      config: config,
      verifier: verifier,
      anthropic: anthropic,
      voyage: voyage,
      store: store,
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
