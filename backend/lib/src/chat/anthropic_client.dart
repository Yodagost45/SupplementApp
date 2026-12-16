import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:rag_contracts/rag_contracts.dart';

/// One completed assistant turn, reassembled from the event stream.
class StreamedMessage {
  const StreamedMessage({
    required this.content,
    required this.stopReason,
    required this.model,
    this.stopDetails,
    this.inputTokens,
    this.outputTokens,
  });

  /// The assistant's content blocks, exactly as the API produced them.
  ///
  /// Echoed back verbatim on the next request — thinking blocks carry a
  /// signature that must survive the round trip unchanged, so these are kept
  /// as raw maps rather than parsed into typed objects that might drop a
  /// field the API added.
  final List<Map<String, dynamic>> content;

  final String stopReason;
  final String model;

  /// Populated only when [stopReason] is `refusal`; null otherwise.
  final Map<String, dynamic>? stopDetails;

  final int? inputTokens;
  final int? outputTokens;

  /// The `tool_use` blocks in this turn. More than one means Claude asked for
  /// parallel calls, and all of their results belong in a single user message.
  List<ToolCall> get toolCalls => [
        for (final block in content)
          if (block['type'] == 'tool_use')
            ToolCall(
              id: block['id'] as String,
              name: block['name'] as String,
              // Never string-match a serialised tool input: current models vary
              // their JSON escaping.
              input: (block['input'] as Map?)?.cast<String, dynamic>() ?? const {},
            ),
      ];
}

class ToolCall {
  const ToolCall({required this.id, required this.name, required this.input});

  final String id;
  final String name;
  final Map<String, dynamic> input;
}

/// Minimal streaming client for the Anthropic Messages API.
///
/// There is no official Anthropic SDK for Dart, so this speaks the REST API
/// directly. It streams because `max_tokens` is large — a non-streaming
/// request at this size risks an HTTP timeout before the first byte.
class AnthropicClient {
  AnthropicClient({
    required this.apiKey,
    this.model = defaultModel,
    this.maxTokens = 64000,
    this.effort = 'high',
    this.enableFallbacks = true,
    http.Client? httpClient,
    this.maxAttempts = 3,
  }) : _http = httpClient ?? http.Client();

  static const defaultModel = 'claude-opus-5';
  static const apiVersion = '2023-06-01';

  /// Beta flag for the scalar `fallbacks: "default"` form. The array form uses
  /// a different, mutually incompatible flag — pairing either with the wrong
  /// shape is a 400.
  static const fallbackBeta = 'server-side-fallback-2026-07-01';

  static final Uri endpoint = Uri.parse('https://api.anthropic.com/v1/messages');

  final String apiKey;
  final String model;
  final int maxTokens;
  final String effort;

  /// Routes the turn to another model if a safety classifier declines it,
  /// inside the same call, instead of returning an unusable refusal.
  final bool enableFallbacks;

  final int maxAttempts;
  final http.Client _http;

  /// Runs one assistant turn, invoking the callbacks as content arrives, and
  /// returns the reassembled message.
  Future<StreamedMessage> streamTurn({
    required List<Map<String, dynamic>> system,
    required List<Map<String, dynamic>> messages,
    required List<Map<String, dynamic>> tools,
    Map<String, dynamic>? outputFormat,
    void Function(String text)? onText,
    void Function(String text)? onThinking,
  }) async {
    final payload = <String, dynamic>{
      'model': model,
      'max_tokens': maxTokens,
      'stream': true,
      'system': system,
      'messages': messages,
      'tools': tools,
      // Thinking is on by default for this model family; naming it explicitly
      // is what turns on the readable summary, which would otherwise be
      // omitted and look like a long silent pause in the UI.
      'thinking': {'type': 'adaptive', 'display': 'summarized'},
      // format and effort are separate fields of the same object; structured
      // outputs constrain the final response while strict tool use constrains
      // tool arguments, and the two compose.
      'output_config': {
        'effort': effort,
        'format': ?outputFormat,
      },
      if (enableFallbacks) 'fallbacks': 'default',
    };

    final headers = {
      'x-api-key': apiKey,
      'anthropic-version': apiVersion,
      'content-type': 'application/json',
      if (enableFallbacks) 'anthropic-beta': fallbackBeta,
    };

    final body = jsonEncode(payload);

    for (var attempt = 1;; attempt++) {
      final http.StreamedResponse response;
      try {
        final request = http.Request('POST', endpoint)
          ..headers.addAll(headers)
          ..body = body;
        response = await _http.send(request);
      } catch (e) {
        if (attempt >= maxAttempts) {
          throw ApiError(
            code: 'llm_unreachable',
            message: 'Could not reach the Anthropic API after $attempt attempts ($e).',
            status: 502,
          );
        }
        await Future<void>.delayed(_backoff(attempt));
        continue;
      }

      if (response.statusCode != 200) {
        final text = await response.stream.bytesToString();
        final retryable = response.statusCode == 429 || response.statusCode >= 500;
        if (retryable && attempt < maxAttempts) {
          await Future<void>.delayed(_retryAfter(response.headers) ?? _backoff(attempt));
          continue;
        }
        throw ApiError(
          code: response.statusCode == 429 ? 'llm_rate_limited' : 'llm_failed',
          message: 'Anthropic returned HTTP ${response.statusCode}: ${_detail(text)}',
          status: response.statusCode == 429 ? 503 : 502,
        );
      }

      // The status is good, so the turn is committed — a failure past this
      // point cannot be retried without replaying text the caller already saw.
      return _consume(response, onText: onText, onThinking: onThinking);
    }
  }

  Future<StreamedMessage> _consume(
    http.StreamedResponse response, {
    void Function(String text)? onText,
    void Function(String text)? onThinking,
  }) async {
    final blocks = <int, _BlockBuilder>{};
    var stopReason = 'end_turn';
    var responseModel = model;
    Map<String, dynamic>? stopDetails;
    int? inputTokens;
    int? outputTokens;

    final lines = response.stream.transform(utf8.decoder).transform(const LineSplitter());

    await for (final line in lines) {
      // Comments (": ping") and the event: lines carry nothing we need — the
      // payload's own "type" field is authoritative.
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;

      final Map<String, dynamic> event;
      try {
        event = jsonDecode(payload) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }

      switch (event['type'] as String?) {
        case 'message_start':
          final message = event['message'] as Map<String, dynamic>?;
          responseModel = message?['model'] as String? ?? responseModel;
          inputTokens = _int(message?['usage'], 'input_tokens');

        case 'content_block_start':
          final index = (event['index'] as num).toInt();
          blocks[index] = _BlockBuilder(
            (event['content_block'] as Map).cast<String, dynamic>(),
          );

        case 'content_block_delta':
          final index = (event['index'] as num).toInt();
          final delta = (event['delta'] as Map).cast<String, dynamic>();
          final builder = blocks[index];
          if (builder == null) continue;

          switch (delta['type'] as String?) {
            case 'text_delta':
              final text = delta['text'] as String? ?? '';
              builder.text.write(text);
              onText?.call(text);
            case 'thinking_delta':
              final text = delta['thinking'] as String? ?? '';
              builder.thinking.write(text);
              onThinking?.call(text);
            case 'signature_delta':
              builder.signature.write(delta['signature'] as String? ?? '');
            case 'input_json_delta':
              builder.json.write(delta['partial_json'] as String? ?? '');
          }

        case 'message_delta':
          final delta = event['delta'] as Map<String, dynamic>?;
          stopReason = delta?['stop_reason'] as String? ?? stopReason;
          stopDetails = (delta?['stop_details'] as Map?)?.cast<String, dynamic>();
          outputTokens = _int(event['usage'], 'output_tokens') ?? outputTokens;

        case 'error':
          final error = event['error'] as Map<String, dynamic>?;
          throw ApiError(
            code: 'llm_stream_error',
            message: 'Anthropic stream error: '
                '${error?['type'] ?? 'unknown'} — ${error?['message'] ?? ''}',
            status: 502,
          );
      }
    }

    final indices = blocks.keys.toList()..sort();
    return StreamedMessage(
      content: [for (final index in indices) blocks[index]!.build()],
      stopReason: stopReason,
      stopDetails: stopDetails,
      model: responseModel,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
    );
  }

  static int? _int(Object? map, String key) {
    if (map is! Map) return null;
    final value = map[key];
    return value is num ? value.toInt() : null;
  }

  static Duration? _retryAfter(Map<String, String> headers) {
    final seconds = int.tryParse(headers['retry-after']?.trim() ?? '');
    return seconds == null ? null : Duration(seconds: min(seconds, 60));
  }

  static Duration _backoff(int attempt) =>
      Duration(milliseconds: 500 * pow(2, attempt - 1).toInt());

  static String _detail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        return '${decoded['error']['type']}: ${decoded['error']['message']}';
      }
    } catch (_) {
      // Fall through to the raw body.
    }
    return body.length > 300 ? '${body.substring(0, 300)}…' : body;
  }

  void close() => _http.close();
}

/// Accumulates the deltas of one content block back into a whole block.
class _BlockBuilder {
  _BlockBuilder(this.start);

  final Map<String, dynamic> start;
  final StringBuffer text = StringBuffer();
  final StringBuffer thinking = StringBuffer();
  final StringBuffer signature = StringBuffer();
  final StringBuffer json = StringBuffer();

  Map<String, dynamic> build() {
    final block = Map<String, dynamic>.from(start);
    switch (block['type'] as String?) {
      case 'text':
        block['text'] = text.toString();
      case 'thinking':
        block['thinking'] = thinking.toString();
        if (signature.isNotEmpty) block['signature'] = signature.toString();
      case 'tool_use':
        final raw = json.toString();
        block['input'] = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
    }
    // Anything else (redacted_thinking, fallback markers) passes through as
    // the API sent it, which is what echoing it back correctly requires.
    return block;
  }
}
