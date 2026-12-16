import 'citation.dart';
import 'recommendation.dart';

/// Events streamed from a long-running agent request as Server-Sent Events,
/// one JSON object per `data:` line.
///
/// This is the backend's own vocabulary, not a proxy of Anthropic's SSE — the
/// tool loop is resolved server-side and only its start/end surface here, so
/// the model and retrieval strategy can change without a client release.
sealed class AgentEvent {
  const AgentEvent();

  factory AgentEvent.fromJson(Map<String, dynamic> json) {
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
      'recommendations' => RecommendationsEvent(
          RecommendationResult.fromJson(
            (json['result'] as Map?)?.cast<String, dynamic>() ?? const {},
          ),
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

/// A fragment of the model's visible prose. Useful as a progress line; the
/// structured result arrives separately in a [RecommendationsEvent].
final class TokenEvent extends AgentEvent {
  const TokenEvent(this.text);

  final String text;

  @override
  Map<String, dynamic> toJson() => {'type': 'token', 'text': text};
}

/// A fragment of summarised reasoning. Safe to ignore, or render collapsed.
final class ThinkingEvent extends AgentEvent {
  const ThinkingEvent(this.text);

  final String text;

  @override
  Map<String, dynamic> toJson() => {'type': 'thinking', 'text': text};
}

/// A corpus search began. Show a "searching…" affordance.
final class ToolStartEvent extends AgentEvent {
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

/// A corpus search finished. [sources] are the chunks handed to the model.
final class ToolEndEvent extends AgentEvent {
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

/// The finished, validated analysis. Arrives once, just before [DoneEvent].
final class RecommendationsEvent extends AgentEvent {
  const RecommendationsEvent(this.result);

  final RecommendationResult result;

  @override
  Map<String, dynamic> toJson() => {
        'type': 'recommendations',
        'result': result.toJson(),
      };
}

/// Terminal success event. Exactly one of [DoneEvent] or [ErrorEvent] is sent.
final class DoneEvent extends AgentEvent {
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
final class ErrorEvent extends AgentEvent {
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
