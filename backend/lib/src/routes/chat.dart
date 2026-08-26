import 'dart:async';
import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

import '../chat/anthropic_client.dart';
import '../chat/prompt.dart';
import '../embeddings/voyage_client.dart';
import '../middleware/auth.dart';
import '../storage/vector_store.dart';

const sseHeaders = {
  'content-type': 'text/event-stream; charset=utf-8',
  'cache-control': 'no-cache',
  // Tells nginx and friends not to buffer the response, which would defeat
  // streaming entirely while looking like a slow backend.
  'x-accel-buffering': 'no',
};

/// Largest conversation accepted, in characters across all turns.
const maxConversationChars = 200000;

/// `POST /chat` — streams an answer grounded in the caller's documents.
///
/// The tool loop runs here rather than in the app: the app sends flat text and
/// receives [ChatEvent]s, so the model, the retrieval strategy and Anthropic's
/// wire format can all change without a client release.
Handler chatHandler({
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  int maxToolIterations = 6,
  int resultsPerSearch = 8,
  Duration keepAliveInterval = const Duration(seconds: 15),
}) {
  return (Request request) async {
    final userId = request.uid;
    final chatRequest = await _parseRequest(request);

    final controller = StreamController<List<int>>();
    var cancelled = false;

    void emit(ChatEvent event) {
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
      _runAgentLoop(
        anthropic: anthropic,
        voyage: voyage,
        store: store,
        userId: userId,
        chatRequest: chatRequest,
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
            message: 'The server failed while generating this answer.',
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

Future<void> _runAgentLoop({
  required AnthropicClient anthropic,
  required VoyageClient voyage,
  required VectorStore store,
  required String userId,
  required ChatRequest chatRequest,
  required int maxToolIterations,
  required int resultsPerSearch,
  required void Function(ChatEvent) emit,
  required bool Function() isCancelled,
}) async {
  final messages = <Map<String, dynamic>>[
    for (final turn in chatRequest.messages)
      {'role': turn.role.name, 'content': turn.content},
  ];

  for (var iteration = 0; iteration < maxToolIterations; iteration++) {
    if (isCancelled()) return;

    final message = await anthropic.streamTurn(
      system: buildSystem(),
      messages: messages,
      tools: const [searchToolDefinition],
      onText: (text) => emit(TokenEvent(text)),
      onThinking: (text) => emit(ThinkingEvent(text)),
    );

    if (isCancelled()) return;

    // Always check stop_reason before treating the content as an answer: a
    // refusal arrives as a normal HTTP 200.
    if (message.stopReason == 'refusal') {
      final category = message.stopDetails?['category'];
      emit(ErrorEvent(
        code: 'refusal',
        message: 'The request was declined'
            '${category == null ? '' : ' ($category)'}. Try rephrasing it.',
      ));
      return;
    }

    final calls = message.toolCalls;
    if (message.stopReason != 'tool_use' || calls.isEmpty) {
      emit(DoneEvent(
        stopReason: message.stopReason,
        inputTokens: message.inputTokens,
        outputTokens: message.outputTokens,
      ));
      return;
    }

    // Echo the assistant turn back unchanged — thinking blocks carry a
    // signature that must survive the round trip intact.
    messages.add({'role': 'assistant', 'content': message.content});

    // Parallel calls run concurrently and their results go back in a single
    // user message. Splitting them across messages teaches the model to stop
    // requesting them in parallel.
    final results = await Future.wait([
      for (final call in calls)
        _runTool(
          call: call,
          voyage: voyage,
          store: store,
          userId: userId,
          fileIds: chatRequest.fileIds,
          resultsPerSearch: resultsPerSearch,
          emit: emit,
        ),
    ]);

    messages.add({'role': 'user', 'content': results});
  }

  emit(ErrorEvent(
    code: 'tool_loop_limit',
    message: 'Gave up after $maxToolIterations rounds of searching without '
        'reaching an answer.',
  ));
}

/// Executes one `search_documents` call and formats its result block.
Future<Map<String, dynamic>> _runTool({
  required ToolCall call,
  required VoyageClient voyage,
  required VectorStore store,
  required String userId,
  required List<String>? fileIds,
  required int resultsPerSearch,
  required void Function(ChatEvent) emit,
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
      userId: userId,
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
      'content': _formatHits(hits),
    };
  } on ApiError catch (e) {
    // Hand the failure to Claude as a tool error rather than aborting the
    // turn: it can retry, or tell the user retrieval is unavailable.
    emit(ToolEndEvent(toolUseId: call.id, sources: const []));
    return {
      'type': 'tool_result',
      'tool_use_id': call.id,
      'is_error': true,
      'content': 'Search failed: ${e.message}',
    };
  }
}

String _formatHits(List<RetrievedChunk> hits) {
  if (hits.isEmpty) {
    return 'No matching excerpts found. Try different wording, or tell the user '
        'their documents do not appear to cover this.';
  }
  return [
    for (var i = 0; i < hits.length; i++)
      '[${i + 1}] ${hits[i].fileName} (chunk ${hits[i].chunkIndex})\n${hits[i].text}',
  ].join('\n\n');
}

Future<ChatRequest> _parseRequest(Request request) async {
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
      message: 'Expected a JSON object with a "messages" array.',
      status: 400,
    );
  }

  final chatRequest = ChatRequest.fromJson(decoded);

  if (chatRequest.messages.isEmpty) {
    throw const ApiError(
      code: 'empty_conversation',
      message: 'Send at least one message.',
      status: 400,
    );
  }
  if (chatRequest.messages.last.role != ChatRole.user) {
    throw const ApiError(
      code: 'expected_user_turn',
      message: 'The last message must be from the user.',
      status: 400,
    );
  }
  if (chatRequest.messages.any((m) => m.content.trim().isEmpty)) {
    throw const ApiError(
      code: 'empty_message',
      message: 'Messages cannot be empty.',
      status: 400,
    );
  }

  final total = chatRequest.messages.fold<int>(0, (sum, m) => sum + m.content.length);
  if (total > maxConversationChars) {
    throw ApiError(
      code: 'conversation_too_long',
      message: 'The conversation is $total characters, over the '
          '$maxConversationChars limit. Start a new one.',
      status: 413,
    );
  }

  return chatRequest;
}
