// Dev smoke test for the phase 5a recommendation flow.
//
// Runs one questionnaire through /recommend's handler against the real
// Anthropic, Voyage and Chroma. Skips only the auth middleware.
//
//   dart run tool/recommend_once.dart
import 'dart:convert';
import 'dart:io';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

/// A plausible questionnaire, including a slider whose meaning depends
/// entirely on its scale labels.
const _answers = [
  QuestionAnswer(
    question: 'How would you rate your sleep quality?',
    questionType: 'Slider',
    answer: '2',
    scaleLow: 'Very poor',
    scaleHigh: 'Excellent',
  ),
  QuestionAnswer(
    question: 'Which of these apply to you?',
    questionType: 'Multiple choice',
    answer: 'Low energy, Muscle cramps, Frequent headaches',
  ),
  QuestionAnswer(
    question: 'How often do you train?',
    questionType: 'Radio',
    answer: '4-5 times per week, mostly resistance training',
  ),
  QuestionAnswer(
    question: 'Do you eat oily fish?',
    questionType: 'Radio',
    answer: 'Rarely or never',
  ),
  QuestionAnswer(
    question: 'Anything else we should know?',
    questionType: 'Text input',
    answer: 'I work night shifts and get very little daylight.',
  ),
];

Future<void> main(List<String> args) async {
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
  stdout.writeln('corpus: ${(await store.listFiles()).map((f) => f.fileName).join(', ')}\n');
  for (final answer in _answers) {
    stdout.writeln('  Q: ${answer.question}');
    stdout.writeln('  A: ${answer.describeAnswer()}');
  }

  final handler = recommendHandler(anthropic: anthropic, voyage: voyage, store: store);
  final started = DateTime.now();

  final response = await handler(Request(
    'POST',
    Uri.parse('http://localhost/recommend'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode(const RecommendationRequest(
      questionnaireId: 'dev-smoke-test',
      answers: _answers,
    ).toJson()),
    context: {'uid': 'dev-smoke-test'},
  ));

  String? section;
  void enter(String next) {
    if (section == next) return;
    stdout.write('\n\n[$next]\n');
    section = next;
  }

  await for (final line
      in response.read().transform(utf8.decoder).transform(const LineSplitter())) {
    if (!line.startsWith('data:')) continue;
    final event = AgentEvent.fromJson(
      jsonDecode(line.substring(5).trim()) as Map<String, dynamic>,
    );

    switch (event) {
      case ThinkingEvent(:final text):
        enter('thinking');
        stdout.write(text);

      case TokenEvent():
        // Under a structured output format the visible text is the JSON
        // document, which is rendered from the parsed result instead.
        break;

      case ToolStartEvent(:final query):
        section = null;
        stdout.writeln('\n\n[search] "$query"');

      case ToolEndEvent(:final sources):
        section = null;
        stdout.writeln('         ${sources.length} hits: '
            '${sources.take(3).map((s) => '${s.fileName}#${s.chunkIndex}').join(', ')}');

      case RecommendationsEvent(:final result):
        section = null;
        stdout.writeln('\n\n=== ${result.summary}\n');
        for (final r in result.recommendations) {
          stdout.writeln('• ${r.supplement}  '
              '[${r.priority.name} priority, ${r.evidenceTier.name}]');
          if (r.dose != null && r.dose!.isNotEmpty) stdout.writeln('  dose: ${r.dose}');
          stdout.writeln('  why : ${r.rationale}');
          for (final caution in r.cautions) {
            stdout.writeln('  !    $caution');
          }
          stdout.writeln('  src : ${r.citations.map((c) => '${c.fileName}#${c.chunkIndex}').join(', ')}');
          stdout.writeln();
        }
        if (result.notCovered.isNotEmpty) {
          stdout.writeln('not covered by the corpus:');
          for (final item in result.notCovered) {
            stdout.writeln('  • ${item.concern}  '
                '(${item.concern.split(RegExp(r"\s+")).length} words)');
            stdout.writeln('      ${item.detail}');
          }
        }

      case DoneEvent(:final stopReason, :final inputTokens, :final outputTokens):
        stdout.writeln('\n[done] stop=$stopReason  in=$inputTokens out=$outputTokens  '
            'total ${DateTime.now().difference(started).inMilliseconds}ms');

      case ErrorEvent(:final code, :final message):
        stdout.writeln('\n\n[error] $code: $message');
        exitCode = 1;
    }
  }

  anthropic.close();
  voyage.close();
}
