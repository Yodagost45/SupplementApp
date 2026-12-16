import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

const project = 'my-project';
const docs = 'projects/$project/databases/(default)/documents';

Map<String, dynamic> str(String s) => {'stringValue': s};
Map<String, dynamic> arr(List<Map<String, dynamic>> values) => {
      'arrayValue': {'values': values},
    };
Map<String, dynamic> ref(String path) => {'referenceValue': '$docs/$path'};

/// Records every request and answers from [respond].
class Recorder {
  Recorder(this.respond);

  final http.Response Function(http.Request request) respond;
  final List<http.Request> requests = [];

  late final client = MockClient((request) async {
    requests.add(request);
    return respond(request);
  });

  Map<String, dynamic> bodyOf(int i) =>
      jsonDecode(requests[i].body) as Map<String, dynamic>;
}

http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  FirestoreQuestionnaireStore storeFor(Recorder recorder) =>
      FirestoreQuestionnaireStore(client: recorder.client, projectId: project);

  group('create', () {
    test('writes every question and the questionnaire in one commit', () async {
      final recorder = Recorder((_) => json({'writeResults': []}));

      final created = await storeFor(recorder).create(const QuestionnaireDraft(
        title: ' Sleep ',
        questions: [
          QuestionDefinition(
            type: QuestionType.slider,
            question: 'Energy?',
            leftText: 'Low',
            rightText: 'High',
            // Left over from a type change in the editor: must not be written.
            answerArray: ['stale'],
          ),
          QuestionDefinition(type: QuestionType.number, question: 'Height?', unitTypes: ['cm']),
        ],
      ));

      expect(recorder.requests, hasLength(1));
      expect(recorder.requests.single.url.path, '/v1/$docs:commit');

      final writes = recorder.bodyOf(0)['writes'] as List;
      expect(writes, hasLength(3));

      final slider = writes[0] as Map<String, dynamic>;
      expect((slider['update'] as Map)['fields'], {
        'question': str('Energy?'),
        'question_type': str('Slider'),
        'left_text': str('Low'),
        'right_text': str('High'),
      });
      // The full field list, so the stale answer_array is deleted, not kept.
      expect(
        (slider['updateMask'] as Map)['fieldPaths'],
        FirestoreQuestionnaireStore.questionFields,
      );

      final questionnaire = writes[2] as Map<String, dynamic>;
      final update = questionnaire['update'] as Map<String, dynamic>;
      expect(update['name'], '$docs/Questionaire/${created.id}');
      expect((update['fields'] as Map)['title'], str('Sleep'));
      expect((update['fields'] as Map)['questions'], arr([
        ref(created.questions[0].path!),
        ref(created.questions[1].path!),
      ]));
      expect(questionnaire['currentDocument'], {'exists': false});
      expect((questionnaire['updateMask'] as Map)['fieldPaths'], ['title', 'questions']);

      // The collection the deployed rules let the app read.
      expect(
        created.questions.map((q) => q.path),
        everyElement(startsWith('questionaire_questions/')),
      );
      expect(created.id, matches(RegExp(r'^[A-Za-z0-9]{20}$')));
    });
  });

  group('update', () {
    test('rewrites existing questions in place and requires the questionnaire', () async {
      final recorder = Recorder((_) => json({'writeResults': []}));

      final updated = await storeFor(recorder).update(
        'qn1',
        const QuestionnaireDraft(
          title: 'Sleep',
          questions: [
            QuestionDefinition(
              path: 'Questions/keep',
              type: QuestionType.textInput,
              question: 'Anything else?',
            ),
            QuestionDefinition(type: QuestionType.date, question: 'Born?'),
          ],
        ),
      );

      final writes = recorder.bodyOf(0)['writes'] as List;
      expect((writes[0] as Map)['update']['name'], '$docs/Questions/keep');
      expect((writes[2] as Map)['currentDocument'], {'exists': true});
      expect(updated.questions.first.path, 'Questions/keep');
      expect(updated.questions.last.path, isNot('Questions/keep'));
    });

    test('a questionnaire deleted in the meantime is a 404', () async {
      final recorder = Recorder((_) => json({'error': {'message': 'no entity'}}, 404));

      await expectLater(
        storeFor(recorder).update('gone', const QuestionnaireDraft(title: 't', questions: [])),
        throwsA(isA<ApiError>().having((e) => e.status, 'status', 404)),
      );
    });
  });

  group('get', () {
    test('loads referenced questions in questionnaire order', () async {
      final recorder = Recorder((request) {
        if (request.method == 'GET') {
          return json({
            'name': '$docs/Questionaire/qn1',
            'fields': {
              'title': str('Sleep'),
              'questions': arr([
                ref('Questions/b'),
                ref('Questions/missing'),
                {
                  'mapValue': {
                    'fields': {'question': str('Inline?'), 'question_type': str('Text input')},
                  },
                },
                ref('Questions/a'),
              ]),
            },
          });
        }
        // batchGet answers in its own order, and reports the missing one.
        return json([
          {
            'found': {
              'name': '$docs/Questions/a',
              'fields': {
                'question': str('Rank these'),
                'question_type': str('Ranking'),
                'answer_array': arr([str('Sleep'), str('Energy')]),
              },
            },
          },
          {'missing': '$docs/Questions/missing'},
          {
            'found': {
              'name': '$docs/Questions/b',
              'fields': {
                'question': str('Height?'),
                'question_type': str('Number'),
                'unit_types': arr([str('cm'), str('in')]),
              },
            },
          },
        ]);
      });

      final detail = (await storeFor(recorder).get('qn1'))!;

      expect(recorder.requests[1].url.path, '/v1/$docs:batchGet');
      expect(detail.title, 'Sleep');
      expect(detail.questions.map((q) => q.path), ['Questions/b', null, 'Questions/a']);
      expect(detail.questions[0].unitTypes, ['cm', 'in']);
      expect(detail.questions[1].question, 'Inline?');
      expect(detail.questions[2].answerArray, ['Sleep', 'Energy']);
    });

    test('is null for a questionnaire that does not exist', () async {
      final recorder = Recorder((_) => json({'error': {'code': 404}}, 404));

      expect(await storeFor(recorder).get('nope'), isNull);
    });

    test('a question of an unknown type is reported, not guessed', () async {
      final recorder = Recorder((request) => request.method == 'GET'
          ? json({
              'name': '$docs/Questionaire/qn1',
              'fields': {'questions': arr([ref('Questions/odd')])},
            })
          : json([
              {
                'found': {
                  'name': '$docs/Questions/odd',
                  'fields': {'question': str('?'), 'question_type': str('Dropdown')},
                },
              },
            ]));

      await expectLater(
        storeFor(recorder).get('qn1'),
        throwsA(isA<ApiError>().having((e) => e.code, 'code', 'unreadable_question')),
      );
    });
  });

  test('list follows pages and sorts by title', () async {
    final recorder = Recorder((request) {
      if (request.url.queryParameters['pageToken'] == null) {
        return json({
          'documents': [
            {
              'name': '$docs/Questionaire/z',
              'fields': {
                'title': str('Zinc check'),
                'questions': arr([ref('Questions/1'), ref('Questions/2')]),
              },
            },
          ],
          'nextPageToken': 'page2',
        });
      }
      return json({
        'documents': [
          {'name': '$docs/Questionaire/a', 'fields': {'title': str('allergies')}},
        ],
      });
    });

    final list = await storeFor(recorder).list();

    expect(recorder.requests, hasLength(2));
    expect(list.map((q) => q.id), ['a', 'z']);
    expect(list.map((q) => q.questionCount), [0, 2]);
  });

  test('delete removes only the questionnaire document', () async {
    final recorder = Recorder((_) => json({'writeResults': []}));

    await storeFor(recorder).delete('qn1');

    expect(recorder.bodyOf(0)['writes'], [
      {'delete': '$docs/Questionaire/qn1'},
    ]);
  });

  test('other Firestore failures surface for the log, not the client', () async {
    final recorder = Recorder(
      (_) => json({'error': {'message': 'Missing or insufficient permissions.'}}, 403),
    );

    await expectLater(
      storeFor(recorder).list(),
      throwsA(isA<FirestoreException>()
          .having((e) => e.message, 'message', contains('insufficient permissions'))),
    );
  });
}
