/// Who authored a turn in the conversation.
enum ChatRole {
  user,
  assistant;

  static ChatRole parse(String? value) => ChatRole.values.firstWhere(
        (r) => r.name == value,
        orElse: () => ChatRole.user,
      );
}

/// One turn of conversation as the app knows it.
///
/// Deliberately flat text: the app never sees Anthropic content blocks, tool
/// calls or thinking. The backend owns that translation so the model or its
/// wire format can change without touching the client.
class ChatTurn {
  const ChatTurn({required this.role, required this.content});

  final ChatRole role;
  final String content;

  factory ChatTurn.fromJson(Map<String, dynamic> json) => ChatTurn(
        role: ChatRole.parse(json['role'] as String?),
        content: json['content'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {'role': role.name, 'content': content};
}

/// Request body of `POST /chat`.
class ChatRequest {
  const ChatRequest({required this.messages, this.fileIds});

  /// Full history, oldest first. The last turn must be [ChatRole.user].
  final List<ChatTurn> messages;

  /// Restrict retrieval to these files. Null or empty searches everything the
  /// caller owns.
  final List<String>? fileIds;

  factory ChatRequest.fromJson(Map<String, dynamic> json) => ChatRequest(
        messages: (json['messages'] as List<dynamic>? ?? const [])
            .map((e) => ChatTurn.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
        fileIds: (json['fileIds'] as List<dynamic>?)?.cast<String>().toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'messages': [for (final m in messages) m.toJson()],
        if (fileIds != null && fileIds!.isNotEmpty) 'fileIds': fileIds,
      };
}

/// A retrieved chunk the assistant used, for footnoting the answer.
class Citation {
  const Citation({
    required this.fileId,
    required this.fileName,
    required this.chunkIndex,
    required this.snippet,
    this.distance,
  });

  final String fileId;
  final String fileName;
  final int chunkIndex;

  /// Short excerpt for the citation chip — not the whole chunk.
  final String snippet;

  /// Chroma distance; lower is closer. Null if the store did not report one.
  final double? distance;

  factory Citation.fromJson(Map<String, dynamic> json) => Citation(
        fileId: json['fileId'] as String,
        fileName: json['fileName'] as String? ?? 'unknown',
        chunkIndex: (json['chunkIndex'] as num?)?.toInt() ?? 0,
        snippet: json['snippet'] as String? ?? '',
        distance: (json['distance'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'fileName': fileName,
        'chunkIndex': chunkIndex,
        'snippet': snippet,
        if (distance != null) 'distance': distance,
      };
}

/// Events streamed from `POST /chat` as Server-Sent Events, one JSON object
/// per `data:` line.
///
/// This is the backend's own vocabulary, not a proxy of Anthropic's SSE — the
/// tool loop is resolved server-side and only its start/end surface here.
sealed class ChatEvent {
  const ChatEvent();

  factory ChatEvent.fromJson(Map<String, dynamic> json) {
    return switch (json['type'] as String?) {
      'token' => TokenEvent(json['text'] as String? ?? ''),
      'thinking' => ThinkingEvent(json['text'] as String? ?? ''),
      'tool_start' => ToolStartEvent(
          toolUseId: json['toolUseId'] as String? ?? '',
          query: json['query'] as String? ?? '',
        ),
      'tool_end' => ToolEndEvent(
          toolUseId: json['toolUseId'] as String? ?? '',
          sources: (json['sources'] as List<dynamic>? ?? const [])
              .map((e) => Citation.fromJson(e as Map<String, dynamic>))
              .toList(growable: false),
        ),
      'done' => DoneEvent(
          stopReason: json['stopReason'] as String? ?? 'end_turn',
          inputTokens: (json['inputTokens'] as num?)?.toInt(),
          outputTokens: (json['outputTokens'] as num?)?.toInt(),
        ),
      'error' => ErrorEvent(
          code: json['code'] as String? ?? 'unknown',
          message: json['message'] as String? ?? 'Unknown error.',
        ),
      final other => ErrorEvent(
          code: 'unknown_event',
          message: 'Unrecognised event type "$other".',
        ),
    };
  }

  Map<String, dynamic> toJson();
}

/// A fragment of the assistant's visible answer. Append in arrival order.
final class TokenEvent extends ChatEvent {
  const TokenEvent(this.text);

  final String text;

  @override
  Map<String, dynamic> toJson() => {'type': 'token', 'text': text};
}

/// A fragment of summarised reasoning. Safe to ignore, or render collapsed.
final class ThinkingEvent extends ChatEvent {
  const ThinkingEvent(this.text);

  final String text;

  @override
  Map<String, dynamic> toJson() => {'type': 'thinking', 'text': text};
}

/// A document search began. Show a "searching…" affordance.
final class ToolStartEvent extends ChatEvent {
  const ToolStartEvent({required this.toolUseId, required this.query});

  final String toolUseId;
  final String query;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'tool_start',
        'toolUseId': toolUseId,
        'query': query,
      };
}

/// A document search finished. [sources] are the chunks handed to the model.
final class ToolEndEvent extends ChatEvent {
  const ToolEndEvent({required this.toolUseId, required this.sources});

  final String toolUseId;
  final List<Citation> sources;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'tool_end',
        'toolUseId': toolUseId,
        'sources': [for (final s in sources) s.toJson()],
      };
}

/// Terminal success event. Exactly one of [DoneEvent] or [ErrorEvent] is sent.
final class DoneEvent extends ChatEvent {
  const DoneEvent({required this.stopReason, this.inputTokens, this.outputTokens});

  /// Anthropic's `stop_reason`, passed through: `end_turn`, `max_tokens`,
  /// or `refusal` when the whole fallback chain declined.
  final String stopReason;
  final int? inputTokens;
  final int? outputTokens;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'done',
        'stopReason': stopReason,
        if (inputTokens != null) 'inputTokens': inputTokens,
        if (outputTokens != null) 'outputTokens': outputTokens,
      };
}

/// Terminal failure event. The stream closes immediately after.
final class ErrorEvent extends ChatEvent {
  const ErrorEvent({required this.code, required this.message});

  final String code;
  final String message;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'error',
        'code': code,
        'message': message,
      };
}
