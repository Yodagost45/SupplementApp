import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth_flutterfire_ui/models/question_response.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
import 'package:firebase_auth_flutterfire_ui/services/streaming_http_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_contracts/rag_contracts.dart';

RagApiClient clientWith(http.Client httpClient, {String? token = 'id-token-123'}) =>
    RagApiClient(
      baseUrl: Uri.parse('http://backend.test'),
      httpClient: httpClient,
      idTokenProvider: () async => token,
    );

/// Renders the SSE frames the backend sends.
String sse(List<AgentEvent> events) =>
    events.map((e) => 'data: ${jsonEncode(e.toJson())}\n\n').join();

MockClient streamingWith(String body, {int status = 200}) =>
    MockClient.streaming((request, bodyStream) async => http.StreamedResponse(
          Stream.value(utf8.encode(body)),
          status,
          request: request,
        ));

const _result = RecommendationResult(
  recommendations: [
    Recommendation(
      supplement: 'Magnesium',
      priority: Priority.high,
      rationale: 'Poor sleep and cramps.',
      evidenceTier: EvidenceTier.tier3,
      dose: '250 mg/day',
    ),
  ],
  summary: 'One suggestion.',
  notCovered: [NotCoveredItem(concern: 'Ashwagandha')],
);

void main() {
  group('authentication', () {
    test('attaches the Firebase ID token as a bearer credential', () async {
      String? auth;
      final client = clientWith(MockClient((request) async {
        auth = request.headers['authorization'];
        return http.Response(jsonEncode(const MeResponse(uid: 'u1', accountType: AccountType.basic)), 200);
      }));

      await client.me();

      expect(auth, 'Bearer id-token-123');
    });

    test('fails clearly when nobody is signed in', () async {
      // Better than sending an unauthenticated request and surfacing the 401
      // as though the backend were at fault.
      final client = clientWith(MockClient((_) async => http.Response('{}', 200)), token: null);

      await expectLater(
        client.me(),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'not_signed_in')),
      );
    });
  });

  group('me', () {
    test('reports admin status', () async {
      final client = clientWith(MockClient(
        (_) async => http.Response(
          jsonEncode(const MeResponse(uid: 'admin-1', accountType: AccountType.admin).toJson()),
          200,
        ),
      ));

      final me = await client.me();

      expect(me.uid, 'admin-1');
      expect(me.isAdmin, isTrue);
    });
  });

  group('files', () {
    test('lists the corpus', () async {
      final client = clientWith(MockClient((request) async {
        expect(request.url.path, '/files');
        return http.Response(
          jsonEncode(FileListResponse(files: [
            FileSummary(
              fileId: 'f1',
              fileName: 'Magnesium.txt',
              bytes: 11516,
              chunkCount: 11,
              status: FileStatus.ready,
              createdAt: DateTime.utc(2026, 8, 27),
            ),
          ]).toJson()),
          200,
        );
      }));

      final files = await client.listFiles();

      expect(files.files.single.fileName, 'Magnesium.txt');
      expect(files.files.single.chunkCount, 11);
    });

    test('uploads as multipart under the field the backend expects', () async {
      late String body;
      late String contentType;
      final client = clientWith(MockClient.streaming((request, bodyStream) async {
        body = await bodyStream.bytesToString();
        contentType = request.headers['content-type']!;
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(const IngestResponse(
            fileId: 'f1',
            status: FileStatus.ready,
            chunkCount: 7,
          ).toJson()))),
          200,
          request: request,
        );
      }));

      final result = await client.uploadFile(
        fileName: 'notes.md',
        bytes: Uint8List.fromList(utf8.encode('# hello')),
      );

      expect(contentType, contains('multipart/form-data'));
      expect(body, contains('name="file"'));
      expect(body, contains('filename="notes.md"'));
      expect(body, contains('# hello'));
      expect(result.chunkCount, 7);
    });

    test('deletes by id', () async {
      String? method;
      String? path;
      final client = clientWith(MockClient((request) async {
        method = request.method;
        path = request.url.path;
        return http.Response('{"deletedChunks":11}', 200);
      }));

      await client.deleteFile('f1');

      expect(method, 'DELETE');
      expect(path, '/files/f1');
    });

    test('surfaces not_admin rather than a bare status', () async {
      final client = clientWith(MockClient(
        (_) async => http.Response(
          jsonEncode(const ApiError(code: 'not_admin', message: 'Admins only.').toJson()),
          403,
        ),
      ));

      await expectLater(
        client.listFiles(),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'not_admin')
            .having((e) => e.status, 'status', 403)),
      );
    });

    test('degrades gracefully when the error body is not our shape', () async {
      // A proxy or crash can return HTML; that must not surface as a JSON
      // decode error stacked on top of the real failure.
      final client = clientWith(MockClient((_) async => http.Response('<html>502</html>', 502)));

      await expectLater(
        client.listFiles(),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'unexpected_response')
            .having((e) => e.message, 'message', contains('502'))),
      );
    });
  });

  group('recommend', () {
    const request = RecommendationRequest(
      questionnaireId: 'q1',
      answers: [
        QuestionAnswer(question: 'Sleep?', questionType: 'Radio', answer: 'Poorly'),
      ],
    );

    test('decodes the event stream in order', () async {
      final client = clientWith(streamingWith(sse([
        const ToolStartEvent(toolUseId: 't1', query: 'sleep supplements'),
        const ToolEndEvent(toolUseId: 't1', sources: []),
        const RecommendationsEvent(_result),
        const DoneEvent(stopReason: 'end_turn'),
      ])));

      final events = await client.recommend(request).toList();

      expect(events.map((e) => e.runtimeType), [
        ToolStartEvent,
        ToolEndEvent,
        RecommendationsEvent,
        DoneEvent,
      ]);
      expect((events[0] as ToolStartEvent).query, 'sleep supplements');
      expect((events[2] as RecommendationsEvent).result.recommendations.single.supplement,
          'Magnesium');
    });

    test('ignores keepalive comments', () async {
      // The backend sends these during long thinking pauses so proxies do not
      // drop the connection; they must not become events.
      final client = clientWith(streamingWith(
        ': keepalive\n\n${sse([const DoneEvent(stopReason: 'end_turn')])}',
      ));

      final events = await client.recommend(request).toList();

      expect(events, hasLength(1));
      expect(events.single, isA<DoneEvent>());
    });

    test('posts the questionnaire as JSON', () async {
      late Map<String, dynamic> sent;
      final client = clientWith(MockClient.streaming((r, bodyStream) async {
        sent = jsonDecode(await bodyStream.bytesToString()) as Map<String, dynamic>;
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse([const DoneEvent(stopReason: 'end_turn')]))),
          200,
          request: r,
        );
      }));

      await client.recommend(request).drain<void>();

      expect(sent['questionnaireId'], 'q1');
      expect((sent['answers'] as List).single['question'], 'Sleep?');
    });

    test('throws a validation failure before any event arrives', () async {
      // Rejections happen before the stream opens, so they are a normal JSON
      // body rather than an error event.
      final client = clientWith(streamingWith(
        jsonEncode(const ApiError(code: 'no_answers', message: 'Send answers.').toJson()),
        status: 400,
      ));

      await expectLater(
        client.recommend(request).toList(),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'no_answers')),
      );
    });

    test('an error event ends the stream as data, not an exception', () async {
      final client = clientWith(streamingWith(sse([
        const ErrorEvent(code: 'refusal', message: 'Declined.'),
      ])));

      final events = await client.recommend(request).toList();

      expect((events.single as ErrorEvent).code, 'refusal');
    });
  });

  test('the platform streaming client resolves and constructs', () {
    // Guards the conditional import: this test runs on the VM, so it proves
    // the IO branch. The web branch is proven by `flutter build web`, since
    // only one branch is compiled per platform.
    final client = createStreamingHttpClient();

    expect(client, isA<http.Client>());
    client.close();
  });

  group('toQuestionAnswer', () {
    test('carries slider scale labels across from Firestore', () {
      // left_text/right_text are what make a slider answer interpretable; the
      // backend renders them into the prompt.
      final answer = toQuestionAnswer(const {
        'question': 'How would you rate your sleep?',
        'question_type': 'Slider',
        'left_text': 'Very poor',
        'right_text': 'Excellent',
      }, const QuestionResponse.text('2'));

      expect(answer.questionType, 'Slider');
      expect(answer.describeAnswer(), '2 on a scale from "Very poor" to "Excellent"');
    });

    test('a ranking keeps its order, not just its members', () {
      // Flattened to a comma list this reads as an unordered selection, which
      // is a different claim from a preference order.
      final answer = toQuestionAnswer(
        const {'question': 'Rank these', 'question_type': 'Ranking'},
        QuestionResponse.ranking(const ['Sleep', 'Energy', 'Strength']),
      );

      expect(answer.rankedAnswers, ['Sleep', 'Energy', 'Strength']);
      expect(
        answer.describeAnswer(),
        'ranked most preferred first — 1. Sleep; 2. Energy; 3. Strength',
      );
    });

    test('a number carries the unit that was on screen', () {
      // Nothing is converted behind the toggle, so 180 means two very
      // different heights depending on this.
      final answer = toQuestionAnswer(
        const {'question': 'Height?', 'question_type': 'Number'},
        const QuestionResponse.number(180, 'cm'),
      );

      expect(answer.unit, 'cm');
      expect(answer.describeAnswer(), '180 cm');
    });

    test('the same number in the other unit describes differently', () {
      final inches = toQuestionAnswer(
        const {'question': 'Height?', 'question_type': 'Number'},
        const QuestionResponse.number(180, 'inches'),
      );

      expect(inches.describeAnswer(), '180 inches');
    });

    test('a date passes through in YYYY/MM/DD', () {
      final answer = toQuestionAnswer(
        const {'question': 'Date of birth?', 'question_type': 'Date'},
        const QuestionResponse.text('1990/05/12'),
      );

      expect(answer.describeAnswer(), '1990/05/12');
    });

    test('maps the other question types', () {
      final answer = toQuestionAnswer(const {
        'question': 'Which apply?',
        'question_type': 'Multiple choice',
      }, const QuestionResponse.text('Low energy, Cramps'));

      expect(answer.question, 'Which apply?');
      expect(answer.describeAnswer(), 'Low energy, Cramps');
      expect(answer.scaleLow, isNull);
    });

    test('survives a question document missing its fields', () {
      final answer = toQuestionAnswer(const {}, const QuestionResponse.text('something'));

      expect(answer.question, '');
      expect(answer.questionType, 'Text input');
      expect(answer.answer, 'something');
    });
  });

  group('QuestionResponse', () {
    test('knows when it has been answered', () {
      expect(QuestionResponse.empty.isAnswered, isFalse);
      expect(const QuestionResponse.text('').isAnswered, isFalse);
      expect(const QuestionResponse.text('   ').isAnswered, isFalse);
      expect(const QuestionResponse.text('yes').isAnswered, isTrue);
      expect(QuestionResponse.ranking(const []).isAnswered, isFalse);
      expect(QuestionResponse.ranking(const ['a']).isAnswered, isTrue);
      // Zero is a real answer, not an empty one.
      expect(const QuestionResponse.number(0, 'cm').isAnswered, isTrue);
    });

    test('stores the shape Firestore should hold', () {
      expect(const QuestionResponse.text('hi').value, 'hi');
      expect(QuestionResponse.ranking(const ['a', 'b']).value, ['a', 'b']);
      expect(const QuestionResponse.number(1.5, 'kg').value, 1.5);
      expect(const QuestionResponse.number(1.5, 'kg').unit, 'kg');
    });

    test('asText excludes the unit so it is not rendered twice', () {
      // The unit travels as its own field; including it here too produced
      // "180 cm cm" once both were rendered.
      const response = QuestionResponse.number(180, 'cm');

      expect(response.asText, '180');
      expect(response.display, '180 cm');
    });

    test('a ranking order is not modifiable through the response', () {
      final response = QuestionResponse.ranking(['a', 'b']);

      expect(() => response.order!.add('c'), throwsUnsupportedError);
    });
  });

  group('questionnaires', () {
    test('every call carries the token and addresses the right route', () async {
      final seen = <String>[];
      final client = clientWith(MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer id-token-123');
        seen.add('${request.method} ${request.url.path}');
        return switch (request.method) {
          'GET' when request.url.path == '/questionnaires' =>
            http.Response('{"questionnaires":[]}', 200),
          'DELETE' => http.Response('{"id":"a b","title":""}', 200),
          _ => http.Response('{"id":"a b","title":"T","questions":[]}', 200),
        };
      }));
      const draft = QuestionnaireDraft(title: 'T', questions: []);

      await client.listQuestionnaires();
      await client.getQuestionnaire('a b');
      await client.createQuestionnaire(draft);
      await client.updateQuestionnaire('a b', draft);
      await client.deleteQuestionnaire('a b');

      expect(seen, [
        'GET /questionnaires',
        'GET /questionnaires/a%20b',
        'POST /questionnaires',
        'PUT /questionnaires/a%20b',
        'DELETE /questionnaires/a%20b',
      ]);
    });

    test('a validation failure arrives as an ApiError with the reasons', () async {
      final client = clientWith(MockClient((_) async => http.Response(
            '{"code":"invalid_questionnaire","message":"Question 1: Add at least two answers."}',
            400,
          )));

      await expectLater(
        client.createQuestionnaire(const QuestionnaireDraft(title: 'T', questions: [])),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'invalid_questionnaire')
            .having((e) => e.message, 'message', contains('Question 1'))),
      );
    });
  });

  group('news', () {
    test('every call carries the token and addresses the right route', () async {
      final seen = <String>[];
      String? sentBody;
      final client = clientWith(MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer id-token-123');
        seen.add('${request.method} ${request.url.path}');
        if (request.method == 'POST') sentBody = request.body;
        return switch (request.method) {
          'GET' when request.url.path == '/news' => http.Response('{"articles":[]}', 200),
          'DELETE' => http.Response('{"id":"a b","title":""}', 200),
          _ => http.Response('{"id":"a b","title":"T","css":"p {}","blocks":[]}', 200),
        };
      }));
      const draft = NewsArticleDraft(
        title: 'T',
        css: 'p {}',
        blocks: [NewsBlock(tag: 'div', className: 'callout', text: 'text')],
      );

      await client.listNews();
      final article = await client.getNews('a b');
      await client.createNews(draft);
      await client.updateNews('a b', draft);
      await client.deleteNews('a b');

      expect(article.css, 'p {}');
      expect(seen, [
        'GET /news',
        'GET /news/a%20b',
        'POST /news',
        'PUT /news/a%20b',
        'DELETE /news/a%20b',
      ]);
      expect(jsonDecode(sentBody!), draft.toJson());
    });

    test('a validation failure arrives as an ApiError with the reasons', () async {
      final client = clientWith(MockClient((_) async => http.Response(
            '{"code":"invalid_article","message":"Block 1: \\"script\\" is not a tag articles can use."}',
            400,
          )));

      await expectLater(
        client.createNews(const NewsArticleDraft(title: 'T')),
        throwsA(isA<ApiError>()
            .having((e) => e.code, 'code', 'invalid_article')
            .having((e) => e.message, 'message', contains('Block 1'))),
      );
    });
  });
}
