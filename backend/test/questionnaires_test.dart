import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Keeps questionnaires in memory and records every write.
class MemoryQuestionnaireStore implements QuestionnaireStore {
  final Map<String, QuestionnaireDetail> saved = {};
  final List<String> writes = [];
  var _next = 0;

  @override
  Future<List<QuestionnaireSummary>> list() async => [
        for (final q in saved.values)
          QuestionnaireSummary(id: q.id, title: q.title, questionCount: q.questions.length),
      ];

  @override
  Future<QuestionnaireDetail?> get(String id) async => saved[id];

  @override
  Future<QuestionnaireDetail> create(QuestionnaireDraft draft) async {
    writes.add('create');
    final id = 'qn${_next++}';
    return saved[id] = _withPaths(id, draft);
  }

  @override
  Future<QuestionnaireDetail> update(String id, QuestionnaireDraft draft) async {
    writes.add('update $id');
    return saved[id] = _withPaths(id, draft);
  }

  @override
  Future<void> delete(String id) async {
    writes.add('delete $id');
    saved.remove(id);
  }

  QuestionnaireDetail _withPaths(String id, QuestionnaireDraft draft) => QuestionnaireDetail(
        id: id,
        title: draft.title,
        questions: [
          for (final q in draft.questions) q.path == null ? q.withPath('Questions/q${_next++}') : q,
        ],
      );
}

/// Treats the bearer token as the uid, so tests can pick who is calling.
class FakeVerifier implements FirebaseTokenVerifier {
  @override
  Future<String> verify(String token) async => token;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const adminUid = 'admin-uid';

const radio = QuestionDefinition(
  type: QuestionType.radio,
  question: 'Do you sleep well?',
  answerArray: ['Yes', 'No'],
);

Map<String, dynamic> draftJson({
  String title = 'Sleep',
  List<QuestionDefinition> questions = const [radio],
}) =>
    QuestionnaireDraft(title: title, questions: questions).toJson();

void main() {
  late MemoryQuestionnaireStore store;
  late Handler handler;

  setUp(() {
    store = MemoryQuestionnaireStore();
    final config = AppConfig.fromEnv(Env({
      'FIREBASE_PROJECT_ID': 'my-project',
      'ANTHROPIC_API_KEY': 'sk-ant-123',
      'VOYAGE_API_KEY': 'pa-123',
      'ALLOWED_ORIGINS': 'http://localhost:3000',
    }));
    handler = createHandler(
      config: config,
      verifier: FakeVerifier(),
      anthropic: AnthropicClient(apiKey: 'sk-ant-123'),
      voyage: VoyageClient(apiKey: 'pa-123'),
      store: ChromaStore(baseUrl: Uri.parse('http://127.0.0.1:9')),
      questionnaires: store,
      news: const UnconfiguredNewsStore(),
      accountTypes: InMemoryAccountTypeStore({adminUid: AccountType.admin}),
    );
  });

  Future<Response> send(
    String method,
    String path, {
    Object? body,
    String uid = adminUid,
  }) async =>
      handler(Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {'authorization': 'Bearer $uid'},
        body: body == null ? null : jsonEncode(body),
      ));

  Future<Map<String, dynamic>> bodyOf(Response response) async =>
      jsonDecode(await response.readAsString()) as Map<String, dynamic>;

  group('admin gating', () {
    for (final route in [
      ('GET', '/questionnaires'),
      ('POST', '/questionnaires'),
      ('GET', '/questionnaires/qn0'),
      ('PUT', '/questionnaires/qn0'),
      ('DELETE', '/questionnaires/qn0'),
    ]) {
      test('${route.$1} ${route.$2} is refused to a non-admin', () async {
        store.saved['qn0'] = const QuestionnaireDetail(id: 'qn0', title: 'Sleep', questions: []);

        final response = await send(
          route.$1,
          route.$2,
          body: route.$1 == 'GET' || route.$1 == 'DELETE' ? null : draftJson(),
          uid: 'someone-else',
        );

        expect(response.statusCode, 403);
        expect(store.writes, isEmpty);
        expect(store.saved.keys, ['qn0']);
      });
    }
  });

  group('POST /questionnaires', () {
    test('creates the questionnaire and returns it with question paths', () async {
      final response = await send('POST', '/questionnaires', body: draftJson());
      final body = QuestionnaireDetail.fromJson(await bodyOf(response));

      expect(response.statusCode, 201);
      expect(body.title, 'Sleep');
      expect(body.questions.single.path, startsWith('Questions/'));
      expect(store.writes, ['create']);
    });

    test('rejects an invalid questionnaire and says why', () async {
      final response = await send(
        'POST',
        '/questionnaires',
        body: draftJson(title: ' ', questions: [
          const QuestionDefinition(type: QuestionType.slider, question: 'Energy?'),
        ]),
      );
      final body = await bodyOf(response);

      expect(response.statusCode, 400);
      expect(body['code'], 'invalid_questionnaire');
      expect(body['message'], contains('needs a title'));
      expect(body['message'], contains('Question 1:'));
      expect(store.writes, isEmpty);
    });

    test('rejects questions that already carry a path', () async {
      final response = await send(
        'POST',
        '/questionnaires',
        body: draftJson(questions: [radio.withPath('Questions/someone-elses')]),
      );

      expect(response.statusCode, 400);
      expect(store.writes, isEmpty);
    });

    test('rejects an unknown question type', () async {
      final response = await send('POST', '/questionnaires', body: {
        'title': 'Sleep',
        'questions': [
          {'question': 'Pick', 'question_type': 'Dropdown'},
        ],
      });

      expect(response.statusCode, 400);
      expect((await bodyOf(response))['code'], 'invalid_body');
    });

    test('rejects a body that is not a questionnaire', () async {
      final response = await send('POST', '/questionnaires', body: ['not', 'a', 'map']);

      expect(response.statusCode, 400);
      expect((await bodyOf(response))['code'], 'invalid_body');
    });
  });

  group('PUT /questionnaires/<id>', () {
    setUp(() {
      store.saved['qn0'] = QuestionnaireDetail(
        id: 'qn0',
        title: 'Sleep',
        questions: [radio.withPath('Questions/a'), radio.withPath('Questions/b')],
      );
    });

    test('keeps existing paths and gives new questions new ones', () async {
      final response = await send('PUT', '/questionnaires/qn0', body: draftJson(
        title: 'Sleep v2',
        questions: [
          radio.withPath('Questions/b'),
          const QuestionDefinition(type: QuestionType.date, question: 'Date of birth?'),
        ],
      ));
      final body = QuestionnaireDetail.fromJson(await bodyOf(response));

      expect(response.statusCode, 200);
      expect(body.title, 'Sleep v2');
      expect(body.questions.first.path, 'Questions/b');
      expect(body.questions.last.path, isNot('Questions/a'));
      expect(body.questions.last.path, startsWith('Questions/'));
    });

    test('refuses a path the questionnaire does not reference', () async {
      final response = await send('PUT', '/questionnaires/qn0', body: draftJson(
        questions: [radio.withPath('Questions/from-another-questionnaire')],
      ));

      expect(response.statusCode, 400);
      expect(store.writes, isEmpty);
    });

    test('refuses the same question twice', () async {
      final response = await send('PUT', '/questionnaires/qn0', body: draftJson(
        questions: [radio.withPath('Questions/a'), radio.withPath('Questions/a')],
      ));

      expect(response.statusCode, 400);
      expect(store.writes, isEmpty);
    });

    test('is a 404 for an unknown questionnaire', () async {
      final response = await send('PUT', '/questionnaires/missing', body: draftJson());

      expect(response.statusCode, 404);
      expect(store.writes, isEmpty);
    });
  });

  group('GET and DELETE', () {
    setUp(() {
      store.saved['qn0'] = QuestionnaireDetail(
        id: 'qn0',
        title: 'Sleep',
        questions: [radio.withPath('Questions/a')],
      );
    });

    test('lists questionnaires with their question counts', () async {
      final response = await send('GET', '/questionnaires');
      final body = QuestionnaireListResponse.fromJson(await bodyOf(response));

      expect(body.questionnaires.single.title, 'Sleep');
      expect(body.questionnaires.single.questionCount, 1);
    });

    test('loads one questionnaire', () async {
      final response = await send('GET', '/questionnaires/qn0');
      final body = QuestionnaireDetail.fromJson(await bodyOf(response));

      expect(body.questions.single.path, 'Questions/a');
    });

    test('deletes, and a second delete is a 404', () async {
      expect((await send('DELETE', '/questionnaires/qn0')).statusCode, 200);
      expect(store.saved, isEmpty);
      expect((await send('DELETE', '/questionnaires/qn0')).statusCode, 404);
    });

    test('an id that could address another document is rejected', () async {
      final response = await send('GET', '/questionnaires/..');

      expect(response.statusCode, anyOf(400, 404));
      expect(store.writes, isEmpty);
    });
  });

  test('without credentials the routes explain what to configure', () async {
    await expectLater(
      listQuestionnairesHandler(store: const UnconfiguredQuestionnaireStore())(
        Request('GET', Uri.parse('http://localhost/questionnaires')),
      ),
      throwsA(isA<ApiError>()
          .having((e) => e.status, 'status', 503)
          .having((e) => e.message, 'message', contains('GOOGLE_APPLICATION_CREDENTIALS'))),
    );
  });
}
