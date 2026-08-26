// Dev smoke test for the phase 3 agent loop.
//
// Runs one real question through /chat's handler against the real Anthropic,
// Voyage and Chroma, using the corpus ingest_files.dart stored. Skips only the
// auth middleware, which needs a Firebase ID token.
//
//   dart run tool/chat_once.dart "How much creatine should I take?"
import 'dart:convert';
import 'dart:io';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

const devUserId = 'dev-smoke-test';

Future<void> main(List<String> args) async {
  final question = args.isEmpty
      ? 'How much creatine should I take daily, and is a loading phase needed?'
      : args.join(' ');

  final config = AppConfig.fromEnv(Env.load(path: '.env'));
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

  stdout.writeln('model : ${config.anthropicModel}');
  stdout.writeln('uid   : $devUserId');
  stdout.writeln('Q     : $question\n');

  final handler = chatHandler(anthropic: anthropic, voyage: voyage, store: store);
  final started = DateTime.now();
  DateTime? firstToken;

  final response = await handler(Request(
    'POST',
    Uri.parse('http://localhost/chat'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode(ChatRequest(
      messages: [ChatTurn(role: ChatRole.user, content: question)],
    ).toJson()),
    context: {'uid': devUserId},
  ));

  // Which section the console is currently in, so a second thinking block
  // after a tool round is labelled rather than running into the answer text.
  String? section;
  void enter(String next) {
    if (section == next) return;
    stdout.write('\n\n[$next]\n');
    section = next;
  }

  await for (final line in response
      .read()
      .transform(utf8.decoder)
      .transform(const LineSplitter())) {
    if (!line.startsWith('data:')) continue;
    final event = ChatEvent.fromJson(
      jsonDecode(line.substring(5).trim()) as Map<String, dynamic>,
    );

    switch (event) {
      case ThinkingEvent(:final text):
        enter('thinking');
        stdout.write(text);

      case ToolStartEvent(:final query):
        // Parallel searches interleave, so each line stands on its own rather
        // than continuing the previous one.
        section = null;
        stdout.writeln('\n\n[search] "$query"');

      case ToolEndEvent(:final sources):
        section = null;
        stdout.writeln('         ${sources.length} hits');
        for (final source in sources.take(3)) {
          stdout.writeln('         ${source.fileName}#${source.chunkIndex}  '
              '(${source.distance?.toStringAsFixed(3)})');
        }

      case TokenEvent(:final text):
        firstToken ??= DateTime.now();
        enter('answer');
        stdout.write(text);

      case DoneEvent(:final stopReason, :final inputTokens, :final outputTokens):
        final total = DateTime.now().difference(started);
        stdout.writeln('\n\n[done] stop=$stopReason  '
            'in=$inputTokens out=$outputTokens  '
            'first token ${firstToken == null ? 'n/a' : '${firstToken.difference(started).inMilliseconds}ms'}  '
            'total ${total.inMilliseconds}ms');

      case ErrorEvent(:final code, :final message):
        stdout.writeln('\n\n[error] $code: $message');
        exitCode = 1;
    }
  }

  anthropic.close();
  voyage.close();
}
