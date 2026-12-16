import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';

import '../embeddings/voyage_client.dart';
import '../storage/vector_store.dart';
import 'anthropic_client.dart';
import 'prompt.dart';

/// Outcome of a completed agent run.
class AgentOutcome {
  const AgentOutcome({
    required this.stopReason,
    this.finalText = '',
    this.inputTokens,
    this.outputTokens,
    this.refusalCategory,
  });

  final String stopReason;

  /// Concatenated text of the final assistant turn. Under a structured output
  /// format this is the JSON document.
  final String finalText;

  final int? inputTokens;
  final int? outputTokens;
  final String? refusalCategory;

  bool get isRefusal => stopReason == 'refusal';
}

/// Drives Claude and the corpus search tool until it produces a final answer.
///
/// Shared by every endpoint that needs grounded generation, so the retrieval
/// behaviour and the Anthropic conventions live in one place: echoing assistant
/// turns back verbatim, returning parallel tool results in a single user
/// message, and checking `stop_reason` before trusting content.
Future<AgentOutcome> runAgentLoop({
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  required List<Map<String, dynamic>> system,
  required List<Map<String, dynamic>> messages,
  Map<String, dynamic>? outputFormat,
  List<String>? fileIds,
  int maxToolIterations = 6,
  int resultsPerSearch = 8,
  required void Function(AgentEvent) emit,
  bool Function()? isCancelled,
}) async {
  final cancelled = isCancelled ?? () => false;
  final conversation = [...messages];

  for (var iteration = 0; iteration < maxToolIterations; iteration++) {
    if (cancelled()) return const AgentOutcome(stopReason: 'cancelled');

    final buffer = StringBuffer();
    final message = await anthropic.streamTurn(
      system: system,
      messages: conversation,
      tools: const [searchToolDefinition],
      outputFormat: outputFormat,
      onText: (text) {
        buffer.write(text);
        emit(TokenEvent(text));
      },
      onThinking: (text) => emit(ThinkingEvent(text)),
    );

    if (cancelled()) return const AgentOutcome(stopReason: 'cancelled');

    // A refusal arrives as a normal HTTP 200, so stop_reason has to be checked
    // before the content is treated as an answer.
    if (message.stopReason == 'refusal') {
      return AgentOutcome(
        stopReason: 'refusal',
        refusalCategory: message.stopDetails?['category']?.toString(),
        inputTokens: message.inputTokens,
        outputTokens: message.outputTokens,
      );
    }

    final calls = message.toolCalls;
    if (message.stopReason != 'tool_use' || calls.isEmpty) {
      return AgentOutcome(
        stopReason: message.stopReason,
        finalText: buffer.toString(),
        inputTokens: message.inputTokens,
        outputTokens: message.outputTokens,
      );
    }

    // Echo the assistant turn back unchanged — thinking blocks carry a
    // signature that must survive the round trip intact.
    conversation.add({'role': 'assistant', 'content': message.content});

    // Parallel calls run concurrently and their results go back in a single
    // user message. Splitting them across messages teaches the model to stop
    // requesting them in parallel.
    final results = await Future.wait([
      for (final call in calls)
        _runTool(
          call: call,
          voyage: voyage,
          store: store,
          fileIds: fileIds,
          resultsPerSearch: resultsPerSearch,
          emit: emit,
        ),
    ]);

    conversation.add({'role': 'user', 'content': results});
  }

  throw ApiError(
    code: 'tool_loop_limit',
    message: 'Gave up after $maxToolIterations rounds of searching without '
        'reaching an answer.',
    status: 504,
  );
}

/// Executes one `search_documents` call and formats its result block.
Future<Map<String, dynamic>> _runTool({
  required ToolCall call,
  required VoyageClient voyage,
  required VectorStore store,
  required List<String>? fileIds,
  required int resultsPerSearch,
  required void Function(AgentEvent) emit,
}) async {
  if (call.name != searchToolName) {
    return {
      'type': 'tool_result',
      'tool_use_id': call.id,
      'is_error': true,
      'content': 'Unknown tool "${call.name}". The only tool is $searchToolName.',
    };
  }

  final query = call.input['query'] as String? ?? '';
  emit(ToolStartEvent(toolUseId: call.id, query: query));

  try {
    // Query-side embedding. Mismatching this with the document-side type is
    // the classic silent retrieval-quality bug; VoyageClient makes it
    // impossible by construction.
    final embedding = await voyage.embedQuery(query);
    final hits = await store.search(
      embedding: embedding,
      nResults: resultsPerSearch,
      fileIds: fileIds,
    );

    emit(ToolEndEvent(
      toolUseId: call.id,
      sources: [for (final hit in hits) hit.toCitation()],
    ));

    return {
      'type': 'tool_result',
      'tool_use_id': call.id,
      'content': formatHits(hits),
    };
  } on ApiError catch (e) {
    // Hand the failure to Claude as a tool error rather than aborting the
    // turn: it can retry, or report that retrieval is unavailable.
    emit(ToolEndEvent(toolUseId: call.id, sources: const []));
    return {
      'type': 'tool_result',
      'tool_use_id': call.id,
      'is_error': true,
      'content': 'Search failed: ${e.message}',
    };
  }
}

String formatHits(List<RetrievedChunk> hits) {
  if (hits.isEmpty) {
    return 'No matching excerpts found. Try different wording, or conclude that '
        'the corpus does not cover this.';
  }
  return [
    for (var i = 0; i < hits.length; i++)
      '[${i + 1}] ${hits[i].fileName} (chunk ${hits[i].chunkIndex})\n${hits[i].text}',
  ].join('\n\n');
}

/// Parses the model's final JSON document against the recommendation schema.
///
/// Structured outputs constrain the shape, but the value still arrives as text
/// over the wire, so it is decoded and validated here rather than trusted.
RecommendationResult parseRecommendations(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (e) {
    throw ApiError(
      code: 'malformed_result',
      message: 'The model returned text that is not valid JSON ($e).',
      status: 502,
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const ApiError(
      code: 'malformed_result',
      message: 'The model returned JSON that is not an object.',
      status: 502,
    );
  }
  return RecommendationResult.fromJson(decoded);
}
