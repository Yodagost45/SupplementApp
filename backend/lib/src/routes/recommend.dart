import 'dart:async';
import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../chat/agent_loop.dart';
import '../chat/anthropic_client.dart';
import '../chat/prompt.dart';
import '../embeddings/voyage_client.dart';
import '../storage/vector_store.dart';

const sseHeaders = {
  'content-type': 'text/event-stream; charset=utf-8',
  'cache-control': 'no-cache',
  // Tells nginx and friends not to buffer the response, which would defeat
  // streaming entirely while looking like a slow backend.
  'x-accel-buffering': 'no',
};

/// Largest questionnaire accepted, in characters across all questions and
/// answers.
const maxQuestionnaireChars = 100000;

/// `POST /recommend` — turns questionnaire answers into grounded supplement
/// recommendations.
///
/// Streams rather than returning a plain body: observed runs take 15–95
/// seconds, which risks an HTTP timeout and is far too long for a spinner with
/// no feedback. Progress events let the app show which concern is being
/// researched; the validated result arrives as one terminal event.
Handler recommendHandler({
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  int maxToolIterations = 8,
  int resultsPerSearch = 8,
  Duration keepAliveInterval = const Duration(seconds: 15),
}) {
  return (Request request) async {
    final recommendationRequest = await _parseRequest(request);

    final controller = StreamController<List<int>>();
    var cancelled = false;

    void emit(AgentEvent event) {
      if (controller.isClosed || cancelled) return;
      controller.add(utf8.encode('data: ${jsonEncode(event.toJson())}\n\n'));
    }

    // Long thinking pauses look like a dead connection to intermediaries.
    final keepAlive = Timer.periodic(keepAliveInterval, (_) {
      if (controller.isClosed || cancelled) return;
      controller.add(utf8.encode(': keepalive\n\n'));
    });

    // Fires when the client disconnects. Without this the loop keeps calling
    // the API — and billing — for an answer nobody will read.
    controller.onCancel = () {
      cancelled = true;
      keepAlive.cancel();
    };

    unawaited(
      _run(
        anthropic: anthropic,
        voyage: voyage,
        store: store,
        request: recommendationRequest,
        maxToolIterations: maxToolIterations,
        resultsPerSearch: resultsPerSearch,
        emit: emit,
        isCancelled: () => cancelled,
      ).catchError((Object error, StackTrace stack) {
        // A failure once streaming has begun cannot become an HTTP status —
        // the 200 is already sent — so it becomes a terminal event instead.
        if (error is ApiError) {
          emit(ErrorEvent(code: error.code, message: error.message));
        } else {
          emit(const ErrorEvent(
            code: 'internal_error',
            message: 'The server failed while preparing these recommendations.',
          ));
        }
      }).whenComplete(() {
        keepAlive.cancel();
        if (!controller.isClosed) controller.close();
      }),
    );

    return Response.ok(controller.stream, headers: sseHeaders);
  };
}

Future<void> _run({
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  required RecommendationRequest request,
  required int maxToolIterations,
  required int resultsPerSearch,
  required void Function(AgentEvent) emit,
  required bool Function() isCancelled,
}) async {
  final outcome = await runAgentLoop(
    anthropic: anthropic,
    voyage: voyage,
    store: store,
    system: buildSystem(),
    messages: [
      {'role': 'user', 'content': buildQuestionnairePrompt(request)},
    ],
    outputFormat: {
      'type': 'json_schema',
      'schema': recommendationSchema(),
    },
    maxToolIterations: maxToolIterations,
    resultsPerSearch: resultsPerSearch,
    emit: emit,
    isCancelled: isCancelled,
  );

  if (isCancelled()) return;

  if (outcome.isRefusal) {
    emit(ErrorEvent(
      code: 'refusal',
      message: 'These answers could not be analysed'
          '${outcome.refusalCategory == null ? '' : ' (${outcome.refusalCategory})'}.',
    ));
    return;
  }

  if (outcome.stopReason == 'max_tokens') {
    // The JSON will be truncated and unparseable; say so rather than emit a
    // "malformed result" that sounds like a model defect.
    emit(const ErrorEvent(
      code: 'result_truncated',
      message: 'The analysis was cut off before it finished. Try again.',
    ));
    return;
  }

  emit(RecommendationsEvent(parseRecommendations(outcome.finalText)));
  emit(DoneEvent(
    stopReason: outcome.stopReason,
    inputTokens: outcome.inputTokens,
    outputTokens: outcome.outputTokens,
  ));
}

Future<RecommendationRequest> _parseRequest(Request request) async {
  final raw = await request.readAsString();

  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const ApiError(
      code: 'invalid_json',
      message: 'The request body is not valid JSON.',
      status: 400,
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const ApiError(
      code: 'invalid_json',
      message: 'Expected a JSON object with an "answers" array.',
      status: 400,
    );
  }

  final parsed = RecommendationRequest.fromJson(decoded);

  if (parsed.answers.isEmpty) {
    throw const ApiError(
      code: 'no_answers',
      message: 'Send at least one answered question.',
      status: 400,
    );
  }
  if (parsed.answers.any((a) => a.question.trim().isEmpty)) {
    throw const ApiError(
      code: 'missing_question_text',
      message: 'Every answer must carry the text of the question it answers.',
      status: 400,
    );
  }
  if (parsed.answers.every((a) => a.answer.trim().isEmpty)) {
    throw const ApiError(
      code: 'no_answers',
      message: 'Every question was left blank.',
      status: 400,
    );
  }

  final total = parsed.answers.fold<int>(
    0,
    (sum, a) => sum + a.question.length + a.answer.length,
  );
  if (total > maxQuestionnaireChars) {
    throw ApiError(
      code: 'questionnaire_too_long',
      message: 'The questionnaire is $total characters, over the '
          '$maxQuestionnaireChars limit.',
      status: 413,
    );
  }

  return parsed;
}
