import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

/// Every type crosses the wire as JSON text, so round-trip through
/// encode/decode rather than passing the map straight back — that is what
/// catches a DateTime or enum that only survives in-process.
T reencode<T>(Object value, T Function(Map<String, dynamic>) parse) =>
    parse(jsonDecode(jsonEncode(value)) as Map<String, dynamic>);

void main() {
  group('ChatEvent', () {
    final samples = <ChatEvent>[
      const TokenEvent('hello '),
      const ThinkingEvent('considering the dose'),
      const ToolStartEvent(toolUseId: 'toolu_1', query: 'magnesium glycinate'),
      const ToolEndEvent(
        toolUseId: 'toolu_1',
        sources: [
          Citation(
            fileId: 'f1',
            fileName: 'notes.md',
            chunkIndex: 3,
            snippet: 'Magnesium glycinate is…',
            distance: 0.21,
          ),
        ],
      ),
      const DoneEvent(stopReason: 'end_turn', inputTokens: 1200, outputTokens: 340),
      const ErrorEvent(code: 'upstream_error', message: 'Anthropic returned 529.'),
    ];

    for (final sample in samples) {
      test('${sample.toJson()['type']} survives a round trip', () {
        final decoded = reencode(sample, ChatEvent.fromJson);

        expect(decoded.runtimeType, sample.runtimeType);
        expect(decoded.toJson(), sample.toJson());
      });
    }

    test('an unknown type decodes to an error rather than throwing', () {
      final decoded = ChatEvent.fromJson({'type': 'from_the_future'});

      expect(decoded, isA<ErrorEvent>());
      expect((decoded as ErrorEvent).code, 'unknown_event');
    });

    test('switching over the sealed hierarchy is exhaustive', () {
      // Compiles only while every subtype is covered — if a new event is added
      // without updating consumers, this stops building.
      String describe(ChatEvent event) => switch (event) {
            TokenEvent() => 'token',
            ThinkingEvent() => 'thinking',
            ToolStartEvent() => 'tool_start',
            ToolEndEvent() => 'tool_end',
            DoneEvent() => 'done',
            ErrorEvent() => 'error',
          };

      expect(samples.map(describe), [
        'token',
        'thinking',
        'tool_start',
        'tool_end',
        'done',
        'error',
      ]);
    });
  });

  test('ChatRequest omits an empty fileIds instead of sending null', () {
    const request = ChatRequest(
      messages: [ChatTurn(role: ChatRole.user, content: 'What should I take?')],
      fileIds: [],
    );

    expect(request.toJson().containsKey('fileIds'), isFalse);
    expect(reencode(request, ChatRequest.fromJson).messages.single.role, ChatRole.user);
  });

  test('FileSummary keeps createdAt in UTC across a round trip', () {
    final summary = FileSummary(
      fileId: 'f1',
      fileName: 'study.md',
      bytes: 4096,
      chunkCount: 7,
      status: FileStatus.ready,
      createdAt: DateTime.utc(2026, 8, 26, 12, 30),
    );

    final decoded = reencode(summary, FileSummary.fromJson);

    expect(decoded.createdAt, summary.createdAt);
    expect(decoded.createdAt.isUtc, isTrue);
    expect(decoded.status, FileStatus.ready);
  });

  test('an unrecognised status degrades to processing rather than throwing', () {
    expect(FileStatus.parse('quarantined'), FileStatus.processing);
    expect(FileStatus.parse(null), FileStatus.processing);
  });
}
